import Foundation

struct ZipInstaller {
    private struct Directory {
        let offset: UInt64
        let size: UInt64
        let count: UInt64
        let endRecordOffset: UInt64
    }

    private static let endSize = 22
    private static let entrySize = 46
    private static let maxDirectorySize: UInt64 = 4 * 1_024 * 1_024

    static func find(in directory: DiskDirectory, name: String, info: DiskInfo) -> ArchiveInstallerMatch? {
        var best: ArchiveInstallerMatch?
        let complete = visit(in: directory, name: name, info: info) { path, _, _ in
            if best?.depth != 0, let match = ArchiveInstallerMatch.find(in: path),
               best.map({ match.depth < $0.depth }) ?? true { best = match }
        }
        return complete ? best : nil
    }

    static func visit(in directory: DiskDirectory, name: String, info: DiskInfo,
                      member: (String, Int64, Bool) -> Void) -> Bool {
        guard info.size >= endSize, let file = try? directory.openRegularFile(name, matching: info) else { return false }
        return (try? ZipInstaller(file: file, size: UInt64(info.size)).visitMembers(member)) == true
    }

    static func readSmallMembers(in directory: DiskDirectory, name: String, info: DiskInfo,
                                 requested: [String: Int64], deadline: ContinuousClock.Instant) -> [String: Data] {
        let smallMembers = requested.filter { (1...Int64(512 * 1_024)).contains($0.value) }
        guard !smallMembers.isEmpty, smallMembers.count <= 12, !Task.isCancelled,
              let file = try? directory.openRegularFile(name, matching: info) else { return [:] }
        return NativeArchiveInstaller.readSmallZIPMembers(file, size: info.size, requested: smallMembers, deadline: deadline)
    }

    private let file: FileHandle
    private let size: UInt64

    private func visitMembers(_ member: (String, Int64, Bool) -> Void) throws -> Bool {
        // APPNOTE 4.3.12–4.3.16. Read a bounded central directory without opening its members.
        guard let (directory, tail) = try centralDirectory(),
              directory.offset <= directory.endRecordOffset,
              directory.size <= directory.endRecordOffset - directory.offset,
              directory.size <= Self.maxDirectorySize,
              directory.count > 0, directory.count <= directory.size / UInt64(Self.entrySize) else { return false }
        let tailStart = size - UInt64(tail.count)
        let entries: Data
        if directory.offset >= tailStart {
            let start = Int(directory.offset - tailStart)
            entries = tail.subdata(in: start..<(start + Int(directory.size)))
        } else {
            guard let data = try read(at: directory.offset, count: Int(directory.size)) else { return false }
            entries = data
        }
        var offset = 0
        for _ in 0..<directory.count {
            guard !Task.isCancelled, offset + Self.entrySize <= entries.count,
                  entries.u32(offset) == 0x02014b50 else { return false }

            let nameLength = Int(entries.u16(offset + 28))
            let nameStart = offset + Self.entrySize
            let nameEnd = nameStart + nameLength
            let extraEnd = nameEnd + Int(entries.u16(offset + 30))
            let next = extraEnd + Int(entries.u16(offset + 32))
            guard next <= entries.count else { return false }

            let flags = entries.u16(offset + 8)
            let attributes = entries.u32(offset + 38)
            let fileType = (attributes >> 16) & 0xf000
            if entries.u16(offset + 34) == 0,
               flags & (1 << 13) == 0, attributes & 0x10 == 0,
               fileType == 0 || fileType == 0x8000 {
                guard let size = Self.memberSize(entries.u32(offset + 24), in: entries, extra: nameEnd..<extraEnd) else {
                    return false
                }
                if size > 0 {
                    let name = String(decoding: entries[nameStart..<nameEnd], as: UTF8.self)
                    member(name, size, flags & 1 != 0)
                }
            }
            offset = next
        }
        return true
    }

    private static func memberSize(_ size: UInt32, in entries: Data, extra: Range<Int>) -> Int64? {
        if size != .max { return Int64(size) }
        // A saturated central member size is the first value in its ZIP64 extra field.
        var offset = extra.lowerBound
        while offset + 4 <= extra.upperBound {
            let field = entries.u16(offset)
            let length = Int(entries.u16(offset + 2))
            let start = offset + 4
            guard start + length <= extra.upperBound else { return nil }
            if field == 1 {
                guard length >= 8 else { return nil }
                return Int64(exactly: entries.u64(start))
            }
            offset = start + length
        }
        return nil
    }

    private func centralDirectory() throws -> (Directory, Data)? {
        // Ordinary archives usually fit the end record and central directory in the final block.
        // Use the ZIP comment limit when the record lies farther back.
        let probeSize = Int(min(size, 4_096))
        guard let probe = try read(at: size - UInt64(probeSize), count: probeSize) else { return nil }
        let tail: Data
        let end: Int
        if let record = Self.endRecord(in: probe) {
            (tail, end) = (probe, record)
        } else {
            let tailSize = Int(min(size, UInt64(Self.endSize) + UInt64(UInt16.max)))
            guard tailSize > probeSize,
                  let expanded = try read(at: size - UInt64(tailSize), count: tailSize),
                  let record = Self.endRecord(in: expanded) else { return nil }
            (tail, end) = (expanded, record)
        }
        guard tail.u16(end + 4) == 0, tail.u16(end + 6) == 0 else { return nil }

        let count = tail.u16(end + 10)
        let length = tail.u32(end + 12)
        let offset = tail.u32(end + 16)
        let endRecordOffset = size - UInt64(tail.count) + UInt64(end)
        if count == .max || length == .max || offset == .max {
            guard let directory = try zip64Directory(before: endRecordOffset) else { return nil }
            return (directory, tail)
        }
        guard count == tail.u16(end + 8) else { return nil }
        return (Directory(offset: UInt64(offset), size: UInt64(length), count: UInt64(count),
                          endRecordOffset: endRecordOffset), tail)
    }

    private static func endRecord(in tail: Data) -> Int? {
        stride(from: tail.count - endSize, through: 0, by: -1).first {
            tail.u32($0) == 0x06054b50 && $0 + endSize + Int(tail.u16($0 + 20)) == tail.count
        }
    }

    private func zip64Directory(before endRecord: UInt64) throws -> Directory? {
        guard endRecord >= 20 else { return nil }
        let locatorOffset = endRecord - 20
        guard let locator = try read(at: locatorOffset, count: 20),
              locator.u32(0) == 0x07064b50, locator.u32(4) == 0, locator.u32(16) == 1 else { return nil }
        let recordOffset = locator.u64(8)
        guard recordOffset <= locatorOffset, locatorOffset - recordOffset >= 56,
              let record = try read(at: recordOffset, count: 56),
              record.u32(0) == 0x06064b50,
              record.u64(4) == locatorOffset - recordOffset - 12,
              record.u32(16) == 0, record.u32(20) == 0, record.u64(24) == record.u64(32) else { return nil }
        return Directory(offset: record.u64(48), size: record.u64(40), count: record.u64(32), endRecordOffset: recordOffset)
    }

    private func read(at offset: UInt64, count: Int) throws -> Data? {
        guard offset <= size, UInt64(count) <= size - offset else { return nil }
        try file.seek(toOffset: offset)
        guard let data = try file.read(upToCount: count), data.count == count else { return nil }
        return data
    }
}

private extension Data {
    func u16(_ offset: Int) -> UInt16 { littleEndian(at: offset) }
    func u32(_ offset: Int) -> UInt32 { littleEndian(at: offset) }
    func u64(_ offset: Int) -> UInt64 { littleEndian(at: offset) }

    func littleEndian<T: FixedWidthInteger>(at offset: Int) -> T {
        T(littleEndian: withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: T.self) })
    }
}
