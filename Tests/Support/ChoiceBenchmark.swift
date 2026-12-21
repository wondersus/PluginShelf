import AppKit
import Darwin
import SwiftUI
@testable import PluginShelf

@Observable final class PickerState { var choice = 0 }
struct ChoiceStrip: View {
    @Bindable var selection: PickerState
    var body: some View {
        ShelfAdaptiveChoices(selection: $selection.choice, label: "插件格式",
            choices: ["全部格式", "AU", "VST2", "VST3", "AAX", "CLAP", "RTAS"].enumerated().map { ($0.element, $0.offset) })
            .padding(24)
            .background(Color.black)
            .environment(\.shelfMotionOverride, false)
    }
}

@main @MainActor struct Probe {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let state = PickerState()
        let host = NSHostingView(rootView: ChoiceStrip(selection: state))
        let window = NSWindow(contentRect: .init(x: 90, y: 110, width: 540, height: 92), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "PluginShelf 分段切换测试"
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.appearance = NSAppearance(named: .darkAqua)
        window.makeKeyAndOrderFront(nil)
        _ = Task { @MainActor in
            try await Task.sleep(for: .milliseconds(500))
            let sequence = [1,2,3,4,5,6,0,4,1,5,2,6,1,0,1,0]
            for choice in sequence {
                state.choice = choice
                try await Task.sleep(for: .milliseconds(40))
            }
            try await Task.sleep(for: .milliseconds(300))
            for delay in [60, 200] {
                var elapsed: [Double] = []
                var checksum = 0
                let startCPU = clock()
                let begin = CACurrentMediaTime()
                for _ in 0..<(delay == 60 ? 4 : 2) {
                    for choice in sequence {
                        let start = CACurrentMediaTime()
                        state.choice = choice
                        host.layoutSubtreeIfNeeded()
                        CATransaction.flush()
                        elapsed.append((CACurrentMediaTime() - start) * 1_000)
                        try await Task.sleep(for: .milliseconds(delay))
                        checksum += state.choice
                    }
                }
                try await Task.sleep(for: .milliseconds(300))
                let cpu = Double(clock() - startCPU) * 1000 / Double(CLOCKS_PER_SEC)
                elapsed.sort()
                print("interval=\(delay) samples=\(elapsed.count) checksum=\(checksum) cpuMs=\(cpu) elapsed=\(CACurrentMediaTime()-begin) p50=\(elapsed[elapsed.count/2]) p95=\(elapsed[elapsed.count*95/100])")
            }
            window.close()
            app.terminate(nil)
        }
        app.run()
    }
}
