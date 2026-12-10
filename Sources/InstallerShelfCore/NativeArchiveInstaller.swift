import CArchive
import Darwin
import Foundation

enum NativeArchiveInstaller {
    static func find(in directory: DiskDirectory, name: String, info: DiskInfo,
                     format: CompressedInstallerFormat) -> ArchiveInstallerMatch? {
        var match: ArchiveInstallerMatch?
        _ = visit(in: directory, name: name, info: info, format: format) { path, _, _ in
            match = ArchiveInstallerMatch.find(in: path)
            return match == nil
        }
        return match
    }

    static func visit(in directory: DiskDirectory, name: String, info: DiskInfo, format: CompressedInstallerFormat,
                      member: (String, Int64, Bool) -> Bool) -> Bool {
        guard let file = try? directory.openRegularFile(name, matching: info),
              format != .rar || RARArchiveHeader.canRead(file),
              let reader = archive_read_new() else { return false }

        let locale = newlocale(LC_CTYPE_MASK, "en_US.UTF-8", nil)
        let previousLocale = locale.flatMap { uselocale($0) }
        let input = ArchiveInput(file: file, size: info.size)
        defer {
            withExtendedLifetime(input) { _ = archive_read_free(reader) }
            if let previousLocale { uselocale(previousLocale) }
            if let locale { freelocale(locale) }
        }

        guard archive_read_support_filter_none(reader) == ARCHIVE_OK,
              register(format, with: reader), input.open(reader) else { return false }

        for _ in 0..<20_000 {
            guard input.hasTime else { return false }
            var entry: OpaquePointer?
            let status = archive_read_next_header(reader, &entry)
            if status == ARCHIVE_EOF { return true }
            guard (status == ARCHIVE_OK || status == ARCHIVE_WARN), let entry else { return false }
            if archive_entry_filetype(entry) == S_IFREG, archive_entry_size(entry) > 0,
               archive_entry_hardlink(entry) == nil,
               let pathname = archive_entry_pathname_utf8(entry) ?? archive_entry_pathname(entry),
               let name = String(validatingUTF8: pathname),
               !member(name, archive_entry_size(entry), archive_entry_is_encrypted(entry) == 1) {
                return false
            }
        }
        return false
    }

    static func readSmallZIPMembers(_ file: FileHandle, size: Int64, requested: [String: Int64],
                                    deadline: ContinuousClock.Instant) -> [String: Data] {
        let deadline = min(deadline, .now + .milliseconds(300))
        guard !requested.isEmpty, !Task.isCancelled, ContinuousClock.now < deadline,
              let reader = archive_read_new() else { return [:] }
        let locale = newlocale(LC_CTYPE_MASK, "en_US.UTF-8", nil)
        let previousLocale = locale.flatMap { uselocale($0) }
        let input = ArchiveInput(file: file, size: size, deadline: deadline)
        defer {
            withExtendedLifetime(input) { _ = archive_read_free(reader) }
            if let previousLocale { uselocale(previousLocale) }
            if let locale { freelocale(locale) }
        }

        guard archive_read_support_filter_none(reader) == ARCHIVE_OK,
              archive_read_support_format_zip_seekable(reader) == ARCHIVE_OK, input.open(reader) else { return [:] }
        var members: [String: Data] = [:]
        var visited = Set<String>()
        for _ in 0..<20_000 {
            guard input.hasTime else { return [:] }
            var entry: OpaquePointer?
            let status = archive_read_next_header(reader, &entry)
            if status == ARCHIVE_EOF { return members }
            guard status == ARCHIVE_OK, let entry else { return [:] }
            guard let pathname = archive_entry_pathname_utf8(entry) ?? archive_entry_pathname(entry),
                  let name = String(validatingUTF8: pathname), let bytes = requested[name] else { continue }
            guard visited.insert(name).inserted else {
                members[name] = nil
                continue
            }
            guard archive_entry_filetype(entry) == S_IFREG, archive_entry_hardlink(entry) == nil,
                  archive_entry_is_encrypted(entry) == 0, archive_entry_size(entry) == bytes,
                  let data = input.readMember(reader, count: Int(bytes)) else { continue }
            members[name] = data
        }
        return [:]
    }

    private static func register(_ format: CompressedInstallerFormat, with reader: OpaquePointer) -> Bool {
        switch format {
        case .rar:
            return archive_read_support_format_rar(reader) == ARCHIVE_OK
                && archive_read_support_format_rar5(reader) == ARCHIVE_OK
        case .sevenZip:
            return archive_read_support_format_7zip(reader) == ARCHIVE_OK
        case .zip:
            return false
        }
    }
}

final class ArchiveInput {
    private static let chunkSize = 32 * 1_024
    private let file: FileHandle
    private let size: Int64
    private let prefix: Data
    private let buffer = UnsafeMutableRawPointer.allocate(byteCount: chunkSize, alignment: 16)
    private let deadline: ContinuousClock.Instant
    private var remaining = 16 * 1_024 * 1_024
    private var position: Int64 = 0

    init(file: FileHandle, size: Int64, prefix: Data = Data(), deadline: ContinuousClock.Instant = .now + .milliseconds(500)) {
        self.file = file
        self.size = size
        self.prefix = prefix
        self.deadline = deadline
    }

    deinit { buffer.deallocate() }

    var hasTime: Bool { !Task.isCancelled && ContinuousClock.now < deadline }

    func readMember(_ reader: OpaquePointer, count: Int) -> Data? {
        var data = Data(count: count)
        let complete = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let start = buffer.baseAddress else { return false }
            var offset = 0
            while offset < count {
                guard hasTime else { return false }
                let received = archive_read_data(reader, start.advanced(by: offset), min(count - offset, Self.chunkSize))
                guard received > 0 else { return false }
                offset += received
            }
            return true
        }
        var sentinel: UInt8 = 0
        guard complete, hasTime, archive_read_data(reader, &sentinel, 1) == 0 else { return nil }
        return data
    }

    func open(_ reader: OpaquePointer) -> Bool {
        guard archive_read_set_seek_callback(reader, { _, context, displacement, whence in
            guard let context else { return Int64(ARCHIVE_FATAL) }
            return Unmanaged<ArchiveInput>.fromOpaque(context).takeUnretainedValue().seek(displacement, whence: whence)
        }) == ARCHIVE_OK else { return false }
        let context = Unmanaged.passUnretained(self).toOpaque()
        return archive_read_open2(reader, context, nil, { _, context, destination in
            guard let context, let destination else { return -1 }
            return Unmanaged<ArchiveInput>.fromOpaque(context).takeUnretainedValue().read(into: destination)
        }, { _, context, count in
            guard let context else { return 0 }
            return Unmanaged<ArchiveInput>.fromOpaque(context).takeUnretainedValue().skip(count)
        }, nil) == ARCHIVE_OK
    }

    private func read(into returnedBuffer: UnsafeMutablePointer<UnsafeRawPointer?>) -> Int {
        guard hasTime, remaining > 0 else { return -1 }
        let count = min(Self.chunkSize, remaining, Int(size - position))
        let received: Int
        if position < prefix.count {
            let start = Int(position)
            received = min(count, prefix.count - start)
            prefix.copyBytes(to: buffer.assumingMemoryBound(to: UInt8.self), from: start..<(start + received))
        } else {
            received = pread(file.fileDescriptor, buffer, count, position)
        }
        if received > 0 {
            returnedBuffer.pointee = UnsafeRawPointer(buffer)
            position += Int64(received)
            remaining -= received
        }
        return received
    }

    private func skip(_ count: Int64) -> Int64 {
        guard count > 0, hasTime else { return 0 }
        let skipped = min(count, size - position)
        position += skipped
        return skipped
    }

    private func seek(_ displacement: Int64, whence: Int32) -> Int64 {
        guard hasTime else { return Int64(ARCHIVE_FATAL) }
        let start: Int64
        switch whence {
        case SEEK_SET: start = 0
        case SEEK_CUR: start = position
        case SEEK_END: start = size
        default: return Int64(ARCHIVE_FATAL)
        }
        let (next, overflow) = start.addingReportingOverflow(displacement)
        guard !overflow, (0...size).contains(next) else { return Int64(ARCHIVE_FATAL) }
        position = next
        return next
    }
}

private enum RARArchiveHeader {
    static func canRead(_ file: FileHandle) -> Bool {
        guard let bytes = try? file.read(upToCount: 64) else { return false }
        let signature: [UInt8] = [0x52, 0x61, 0x72, 0x21, 0x1a, 0x07]
        guard bytes.count >= 11, bytes.starts(with: signature) else { return false }
        // A volume is not an independent archive. Leave it unchecked even if it lists an installer.
        if bytes[6] == 0 { return bytes[9] == 0x73 && bytes[10] & 0x81 == 0 }
        guard bytes[6] == 1, bytes[7] == 0 else { return false }
        var offset = 12
        func field() -> UInt64? {
            var value: UInt64 = 0
            for shift in stride(from: 0, through: 63, by: 7) {
                guard offset < bytes.count else { return nil }
                let byte = bytes[offset]
                offset += 1
                if shift == 63 && byte > 1 { return nil }
                value |= UInt64(byte & 0x7f) << shift
                if byte < 0x80 { return value }
            }
            return nil
        }
        guard field() != nil, field() == 1, let headerFlags = field(),
              headerFlags & 1 == 0 || field() != nil,
              headerFlags & 2 == 0 || field() != nil,
              let archiveFlags = field() else { return false }
        return archiveFlags & 1 == 0
    }
}
