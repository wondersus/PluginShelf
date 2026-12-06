import CryptoKit
import Darwin
import Foundation

/// Only permission-denied moves that passed the vault's normal checks enter this batch.
struct AssistedMove: Encodable, Sendable {
    struct Directory: Encodable, Sendable {
        let path: String
        let identity: String

        init(_ url: URL) throws {
            path = url.path
            identity = try BatchFileAttributes.signature(at: path, fields: BatchFileAttributes.directory)
        }
    }

    let index: Int
    let name: String
    let targetName: String
    let source: Directory
    let destination: Directory
    let revision: String
    let requiresEmptyDirectory: Bool

    init(index: Int, from src: URL, to dest: URL, expected: Identity, requiresEmptyDirectory: Bool) throws {
        func holdingName(_ url: URL) -> Bool {
            let name = url.lastPathComponent
            return name.hasPrefix(".PluginShelf-") && name.hasSuffix(".disabled") &&
                UUID(uuidString: String(name.dropFirst(13).dropLast(9))) != nil
        }
        let localRename = src.deletingLastPathComponent().path == dest.deletingLastPathComponent().path &&
            ((holdingName(src) && Format.allCases.contains { $0.suffix == dest.pathExtension.lowercased() })
             || (holdingName(dest) && Format.allCases.contains { $0.suffix == src.pathExtension.lowercased() }))
        guard !expected.isLink, expected.isDirectory || expected.isFile,
              src.lastPathComponent == dest.lastPathComponent || localRename,
              expected.device == (try Identity.read(dest.deletingLastPathComponent().path)).device else {
            throw ShelfError("授权移动仅支持同卷插件暂存或同名文件移动")
        }
        self.index = index
        name = src.lastPathComponent
        targetName = dest.lastPathComponent
        source = try Directory(src.deletingLastPathComponent())
        destination = try Directory(dest.deletingLastPathComponent())
        revision = try BatchFileAttributes.signature(at: src.path, fields: BatchFileAttributes.file)
        self.requiresEmptyDirectory = requiresEmptyDirectory
        guard try Identity.read(src.path) == expected else { throw ShelfError("文件已变化，请重新预览") }
    }
}

/// Darwin returns these fixed-width attribute values packed in a buffer. Both sides compare its
/// bytes so a 64-bit file ID or a nanosecond modification time never passes through a JS number.
enum BatchFileAttributes {
    static let directory = attrgroup_t(ATTR_CMN_DEVID | ATTR_CMN_FILEID | ATTR_CMN_OBJTYPE)
    static let file = directory | attrgroup_t(ATTR_CMN_MODTIME | ATTR_CMN_ACCESSMASK)
    static let bufferSize = 64

    static func fields(_ mask: attrgroup_t) -> attrlist {
        var list = attrlist()
        list.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        list.commonattr = mask
        return list
    }

    static func encodedFields(_ mask: attrgroup_t) -> String {
        var list = fields(mask)
        return withUnsafeBytes(of: &list) { Data($0).base64EncodedString() }
    }

    static func signature(at path: String, fields mask: attrgroup_t) throws -> String {
        var list = fields(mask)
        var data = Data(count: bufferSize)
        try data.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
            guard getattrlist(path, &list, buffer.baseAddress, buffer.count, .init(FSOPT_NOFOLLOW_ANY)) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
        return data.base64EncodedString()
    }
}

enum BatchMoveAuthorization {
    typealias Results = [String: String]
    typealias Runner = @Sendable ([AssistedMove]) throws -> Results

    struct Command {
        let executable: URL
        let arguments: [String]
    }

    private static let osascript = "/usr/bin/osascript"

    // Only the fixed program and the authenticated request file are passed to the shell.
    // File names within the request are JSON data and are never part of a shell command.
    static let authorizationScript = """
    on run argv
        set cmd to "/usr/bin/osascript -l JavaScript -e " & quoted form of (item 1 of argv) & " -- " & quoted form of (item 2 of argv) & " " & quoted form of (item 3 of argv) & " " & quoted form of (item 4 of argv)
        try
            return do shell script cmd with administrator privileges with prompt (item 5 of argv) without altering line endings
        on error errText number errNumber
            if errNumber is -128 or errNumber is -60006 then return "cancelled"
            error errText number errNumber
        end try
    end run
    """

    static func move(_ items: [AssistedMove]) throws -> Results {
        try run(items) { arguments in
            Command(executable: URL(fileURLWithPath: osascript),
                    arguments: ["-e", authorizationScript, "--"] + arguments
                        + ["PluginShelf 需要移动本批 \(items.count) 项。请批准本次批量移动。"])
        }
    }

    /// Shared by the system authorization path and the noninteractive fixture runner.
    static func run(_ items: [AssistedMove], command: ([String]) -> Command) throws -> Results {
        guard !items.isEmpty else { return [:] }
        try Task.checkCancellation()
        let fm = FileManager.default
        // Foundation can spell the physical /private/var directory as /var. The worker
        // deliberately opens the entire request path without following a symlink.
        guard let physical = realpath(fm.temporaryDirectory.path, nil) else { throw POSIXError(.ENOENT) }
        defer { free(physical) }
        let temp = URL(fileURLWithPath: String(cString: physical)).appendingPathComponent("PluginShelf-moves-" + UUID().uuidString)
        try fm.createDirectory(at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: temp) }
        let request = temp.appendingPathComponent("moves.json")
        let data = try JSONEncoder().encode(items)
        try data.write(to: request, options: .withoutOverwriting)
        let digest = Data(SHA256.hash(data: data)).base64EncodedString()
        let invocation = command([worker, request.path, digest, String(data.count)])
        let output = temp.appendingPathComponent("reply")
        let diagnostics = temp.appendingPathComponent("errors")
        for url in [output, diagnostics] {
            guard fm.createFile(atPath: url.path, contents: nil) else { throw ShelfError("无法创建批量移动结果文件") }
        }
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close() }
        let errors = try FileHandle(forWritingTo: diagnostics)
        defer { try? errors.close() }
        let process = Process()
        process.executableURL = invocation.executable
        process.arguments = invocation.arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = handle
        process.standardError = errors
        try Task.checkCancellation()
        try process.run()
        var stopRequested = false
        while process.isRunning {
            if Task.isCancelled && !stopRequested {
                // The one-shot worker checks this file before every rename, including after the prompt.
                try? fm.removeItem(at: request)
                stopRequested = true
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        process.waitUntilExit()
        let reply = try Data(contentsOf: output)
        let message = String(decoding: reply.prefix(1200), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if message == "cancelled" || stopRequested { throw ShelfError("本次批量移动已取消") }
        guard process.terminationStatus == 0 else {
            let reason = try Data(contentsOf: diagnostics)
            throw ShelfError("批量授权移动未完成。" + String(decoding: reason.prefix(1200), as: UTF8.self))
        }
        return try JSONDecoder().decode(Results.self, from: reply)
    }
}
