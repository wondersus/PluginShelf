import Foundation
import Darwin

public struct Preview: Sendable {
    public var ready: [Candidate] = []
    public var retained: [String] = []
    public var bytes: Int64 = 0
    public var partialSize = false
    public init() {}
}

public func preview(_ items: [Candidate], owners: (String) throws -> Set<String> = { try Receipts().ownership(of: $0) }) throws -> Preview {
    var result = Preview()
    for item in items {
        try Task.checkCancellation()
        do {
            let root = URL(fileURLWithPath: item.path)
            try plainAncestors(root)
            let status = try Identity.status(at: item.path)
            guard Identity(status) == item.identity else { throw ShelfError("项目已变化，请刷新") }
            if item.receipt != nil, try !item.accepts(owners(item.path)) {
                throw ShelfError("收据归属不唯一或未登记")
            }
            result.ready.append(item)
            func count(_ url: URL) {
                var s = stat()
                guard lstat(url.path, &s) == 0 else { result.partialSize = true; return }
                if s.st_mode & S_IFMT != S_IFDIR { result.bytes += s.st_size }
            }
            if item.identity.isDirectory {
                guard let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, errorHandler: { _, _ in
                    result.partialSize = true; return true
                }) else { result.partialSize = true; continue }
                for case let url as URL in walk { try Task.checkCancellation(); count(url) }
            } else {
                result.bytes += status.st_size
            }
        } catch is CancellationError { throw CancellationError() }
        catch { result.retained.append(item.path + " · " + error.localizedDescription) }
    }
    return result
}
