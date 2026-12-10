import CArchive
import Darwin
import Foundation

/// Reads the small metadata members of a flat XAR package in one pass.
struct PackageArchiveMetadata {
    static let plistLimit = 512 * 1_024
    static let bomLimit = 2 * 1_024 * 1_024

    let paths: [String]
    let members: [String: Data]

    static func read(_ file: FileHandle, deadline: ContinuousClock.Instant,
                     normalize: (String) -> String) -> Self? {
        let deadline = min(deadline, .now + .milliseconds(200))
        guard !Task.isCancelled, ContinuousClock.now < deadline, let toc = boundedTOC(file),
              let reader = archive_read_new() else { return nil }
        let input = ArchiveInput(file: file, size: toc.fileSize, prefix: toc.bytes, deadline: deadline)
        defer { withExtendedLifetime(input) { _ = archive_read_free(reader) } }
        guard archive_read_support_filter_none(reader) == ARCHIVE_OK,
              archive_read_support_format_xar(reader) == ARCHIVE_OK,
              input.open(reader) else { return nil }

        var paths: [String] = []
        var members: [String: Data] = [:]
        var names = Set<String>()
        var listingBytes = 256 * 1_024
        var remainingBytes = 16 * 1_024 * 1_024
        while !Task.isCancelled, ContinuousClock.now < deadline, paths.count < 20_000 {
            var entry: OpaquePointer?
            let status = archive_read_next_header(reader, &entry)
            if status == ARCHIVE_EOF { return Self(paths: paths, members: members) }
            guard status == ARCHIVE_OK, let entry,
                  let bytes = archive_entry_pathname_utf8(entry) ?? archive_entry_pathname(entry),
                  let path = String(validatingUTF8: bytes), !path.isEmpty,
                  path.utf8.allSatisfy({ $0 >= 32 && $0 != 92 && $0 != 127 }),
                  path.utf8.count + 1 <= listingBytes else { return nil }
            listingBytes -= path.utf8.count + 1
            paths.append(path)

            let logical = normalize(path)
            let name = (logical as NSString).lastPathComponent
            guard name == "PackageInfo" || name == "Bom" else { continue }
            let limit = name == "PackageInfo" ? plistLimit : bomLimit
            let size = archive_entry_size(entry)
            guard names.insert(logical).inserted, archive_entry_filetype(entry) == S_IFREG,
                  archive_entry_hardlink(entry) == nil, archive_entry_is_encrypted(entry) != 1,
                  size > 0, size <= limit, size <= remainingBytes,
                  let data = input.readMember(reader, count: Int(size)) else { return nil }
            remainingBytes -= data.count
            members[path] = data
        }
        return nil
    }

    private static func boundedTOC(_ file: FileHandle) -> (bytes: Data, fileSize: Int64)? {
        var volume = statfs()
        var status = stat()
        guard fstatfs(file.fileDescriptor, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0,
              fstat(file.fileDescriptor, &status) == 0, status.st_size >= 28,
              let header = try? file.read(upToCount: 28), header.count == 28,
              header.starts(with: [0x78, 0x61, 0x72, 0x21]),
              header[4] == 0, header[5] == 28, header[6] == 0, header[7] == 1 else { return nil }
        // The XAR header stores the compressed and decoded table sizes as big-endian integers.
        let compressed = header[8..<16].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        let decoded = header[16..<24].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        guard (1...1_048_576).contains(compressed), (1...4_194_304).contains(decoded),
              compressed <= status.st_size - 28,
              let contents = try? file.read(upToCount: Int(compressed)), contents.count == compressed,
              !Task.isCancelled else { return nil }
        // Bound the actual decoded bytes before passing the same TOC bytes to libarchive.
        var decodedBytes = Data(count: Int(decoded))
        var outputLength = uLong(decoded)
        var inputLength = uLong(compressed)
        let verified = decodedBytes.withUnsafeMutableBytes { output in
            contents.withUnsafeBytes { input in
                uncompress2(output.bindMemory(to: UInt8.self).baseAddress, &outputLength,
                            input.bindMemory(to: UInt8.self).baseAddress, &inputLength)
            }
        }
        guard verified == Z_OK, outputLength == decoded, inputLength == compressed else { return nil }
        return (header + contents, status.st_size)
    }
}
