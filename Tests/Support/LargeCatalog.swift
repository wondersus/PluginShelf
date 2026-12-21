import Darwin
import Foundation
@testable import RackCore
@testable import PluginShelf
@main @MainActor enum LargeCatalog {
    static func footprint() -> UInt64 {
        var stats = task_vm_info_data_t()
        var size = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &size)
            }
        }
        precondition(status == KERN_SUCCESS)
        return stats.phys_footprint
    }

    static func main() {
        let suite = "test.PluginShelf.large." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = Model(defaults: defaults)
        let count = 30_000
        var fixtures: [Plugin] = []
        fixtures.reserveCapacity(count)
        for i in 0..<count {
            let format = Format.allCases[i % 6]
            let product = ["Echo", "混响", "Résumé", "Åudio", "TAPE", "Filter"][i / 6 % 6] + " \(i / 6)"
            let maker = ["Studio", "Acustica Audio", "FabFilter", "三体科技", "Soundtoys"][i / 6 % 5]
            var metadata = CatalogMetadata(name: product, format: format, info: ["CFBundleVendor":maker], module: [:], fileCreated: .distantPast)
            metadata.kind = .effect
            fixtures.append(Plugin(path: "/Fixture/\(maker)/\(product).\(format.suffix)", name: product, format: format,
                scope: "全机", version: "1.\(i % 100)", bundleID: "com.example.audio.\(i)", modified: .distantPast, link: false, metadata: metadata))
        }
        model.inventory.plugins = fixtures
        var checksum: UInt64 = 1
        print("fixtures",footprint())
        let initial = autoreleasepool { model.visibleCatalog }
        precondition(initial.count == count)
        print("initial",footprint())
        withExtendedLifetime(initial) {
            for sort in [CatalogOrder.name,.vendor,.format,.version,.family,.newest] {
                model.catalogOrder = sort
                autoreleasepool {
                    let rows = model.visibleCatalog
                    precondition(rows.count == count)
                    for row in rows {
                        for b in row.id.utf8 { checksum = (checksum ^ UInt64(b)) &* 1099511628211 }
                    }
                }
            }
            print("sorted", footprint())
            for query in ["Echo", "混响", "resume", "type:fx", "vendor:FabFilter", "ＶＳＴ３", "org", ""] {
                autoreleasepool {
                    model.query = query
                    let rows = model.visibleCatalog
                    checksum = (checksum &* 1099511628211) ^ UInt64(rows.count)
                }
            }
            print("searched",footprint())
        }
        print("checksum", checksum)
    }
}
