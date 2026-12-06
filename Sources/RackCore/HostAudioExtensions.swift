import AudioToolbox
import Foundation

public enum HostElection: String, Codable, Sendable { case use, ignore, automatic = "default" }

public struct HostAudioExtension: Codable, Identifiable, Sendable {
    public let id: String
    public let path: String
    let point: String
    let election: HostElection

    func matches(_ unit: Self) -> Bool { id == unit.id && path == unit.path && point == unit.point }
}

public struct HostExtensionRecord: Codable, Sendable {
    public let unit: HostAudioExtension
    public enum State: String, Codable, Sendable { case pending, hidden, unchanged, restored }
    public internal(set) var state: State = .pending
    public internal(set) var note = ""
    public var needsRestore: Bool { state == .pending || state == .hidden }
}

struct HostExtensionRegistry: Sendable {
    typealias Listing = (units: [HostAudioExtension], notices: [String])
    let list: @Sendable () throws -> Listing
    let set: @Sendable (HostAudioExtension, HostElection) throws -> Void
    let stillEnumerated: @Sendable (HostAudioExtension) -> Bool

    static let empty = Self(list: { ([], []) }, set: { _, _ in throw ShelfError("此目录没有系统扩展注册表") },
                            stillEnumerated: { _ in false })
    static let points = ["com.apple.AudioUnit", "com.apple.AudioUnit-UI"]
    static let system = Self(list: {
        var rows: [HostAudioExtension] = [], notices: [String] = []
        var pathsByID: [String: Set<String>] = [:]
        for point in points {
            let reply = try command(["-m", "-A", "-D", "-v", "-p", point])
            for raw in reply.components(separatedBy: .newlines) {
                let fields = raw.split(separator: "\t", maxSplits: 3)
                guard fields.count == 4, let bracket = fields[0].lastIndex(of: "(") else { continue }
                let identifier = fields[0][..<bracket].trimmingCharacters(in: CharacterSet(charactersIn: " +-=!?"))
                pathsByID[identifier, default: []].insert(point + " " + fields[3])
            }
            let parsed = parse(reply, point: point)
            rows += parsed.units
            notices += parsed.notices
        }
        // Elections apply to a bundle identifier, not one copy of an extension.
        let groups = Dictionary(grouping: rows, by: \.id)
        let units = groups.values.compactMap { group -> HostAudioExtension? in
            guard let first = group.first else { return nil }
            if pathsByID[first.id]?.count == 1 && group.allSatisfy({ first.matches($0) && first.election == $0.election }) { return first }
            notices.append("有多份 AUv3 注册记录，请在宿主中核对 · " + first.id)
            return nil
        }
        return (units.sorted { $0.path < $1.path }, notices)
    }, set: { unit, election in
        _ = try command(["-e", election.rawValue, "-p", unit.point, "-i", unit.id])
    }, stillEnumerated: { unit in
        let url = URL(fileURLWithPath: unit.path).appendingPathComponent("Contents/Info.plist")
        let ext = plist(url)?["NSExtension"] as? [String: Any]
        let attributes = ext?["NSExtensionAttributes"] as? [String: Any]
        let components = attributes?["AudioComponents"] as? [[String: Any]] ?? []
        func code(_ value: Any?) -> UInt32? {
            guard let bytes = (value as? String)?.utf8, bytes.count == 4 else { return nil }
            return bytes.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        }
        for item in components {
            guard let type = code(item["type"]), let sub = code(item["subtype"]), let maker = code(item["manufacturer"]) else { continue }
            let flag = AudioComponentFlags.isV3AudioUnit.rawValue
            var description = AudioComponentDescription(componentType: type, componentSubType: sub,
                componentManufacturer: maker, componentFlags: flag, componentFlagsMask: flag)
            if AudioComponentFindNext(nil, &description) != nil { return true }
        }
        return false
    })

    private static func command(_ arguments: [String], executable: String = "/usr/bin/pluginkit") throws -> String {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(decoding: bytes, as: UTF8.self)
        guard process.terminationStatus == 0 else { throw ShelfError(URL(fileURLWithPath: executable).lastPathComponent + " 查询或设置失败。" + String(output.prefix(500))) }
        return output
    }

    static func registeredAUFiles() throws -> Set<String> {
        let listing = try command(["-l"], executable: "/usr/bin/auval")
        return registeredAUFiles(in: listing)
    }

    static func registeredAUFiles(in listing: String) -> Set<String> {
        Set(listing.components(separatedBy: .newlines).compactMap { line in
            guard let start = line.range(of: "(file://", options: .backwards),
                  let end = line.range(of: ")", options: .backwards), start.lowerBound < end.lowerBound,
                  let url = URL(string: String(line[line.index(after: start.lowerBound)..<end.lowerBound])),
                  url.isFileURL, url.pathExtension.lowercased() == "component" else { return nil }
            return url.path
        })
    }

    static func parse(_ output: String, point: String) -> Listing {
        var units: [HostAudioExtension] = [], notices: [String] = []
        for raw in output.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("(") else { continue }
            let fields = raw.split(separator: "\t", maxSplits: 3)
            guard fields.count == 4 else { notices.append("无法读取 AUv3 注册项 · " + line); continue }
            let path = String(fields[3])
            if below(path, "/System") { continue }
            var head = fields[0].trimmingCharacters(in: .whitespaces)
            let election: HostElection
            switch head.first {
            case "+": election = .use; head.removeFirst()
            case "-": election = .ignore; head.removeFirst()
            case "=", "!", "?": notices.append("AUv3 注册状态需手动核对 · " + path); continue
            default: election = .automatic
            }
            guard let version = head.lastIndex(of: "(") else { notices.append("无法读取 AUv3 标识 · " + path); continue }
            let id = head[..<version].trimmingCharacters(in: .whitespaces)
            let url = URL(fileURLWithPath: path)
            guard points.contains(point), path.hasPrefix("/"), url.pathExtension.lowercased() == "appex",
                  id.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil,
                  let info = plist(url.appendingPathComponent("Contents/Info.plist")),
                  info["CFBundleIdentifier"] as? String == id, let ext = info["NSExtension"] as? [String: Any],
                  ext["NSExtensionPointIdentifier"] as? String == point else {
                notices.append("未能核实 AUv3 来源 · " + path); continue
            }
            units.append(HostAudioExtension(id: id, path: path, point: point, election: election))
        }
        return (units, notices)
    }

    func current(_ unit: HostAudioExtension) throws -> HostAudioExtension {
        guard let match = try list().units.first(where: { $0.matches(unit) }) else {
            throw ShelfError("AUv3 注册位置或标识已改变 · " + unit.path)
        }
        return match
    }
}
