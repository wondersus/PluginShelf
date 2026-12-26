import AppKit
import RackCore
import SwiftUI

struct HostVisibilityResult {
    let title: String
    let summary: String
    let details: [String]
}

extension Model {
    var hostBatch: Batch? { history.first { $0.hostRecoveryCount > 0 } }

    func previewHostVisibility() {
        guard busy == nil else { return }
        hostPlan = nil
        hostResult = nil
        hostPanel = true
        let roots = hostRoots, protected = filters
        run("正在检查宿主扫描目录") { [layout] in
            self.hostPlan = try await Task.detached { try Vault(layout).hostPreview(customRoots: roots, protected: protected) }.value
        }
    }

    func configureHostRoots(_ paths: [String]) {
        do {
            for path in paths { try layout.validateHostFolder(path) }
            hostRoots = Array(Set(paths)).sorted()
            defaults.set(hostRoots, forKey: "hostScanFolders")
            previewHostVisibility()
        } catch { hostResult = HostVisibilityResult(title: "扫描目录未更改", summary: error.localizedDescription, details: []) }
    }

    func chooseHostFolders() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "添加扫描目录"
        if panel.runModal() == .OK {
            configureHostRoots(hostRoots + panel.urls.map { url in
                guard let resolved = realpath(url.path, nil) else { return url.path }
                defer { free(resolved) }
                return String(cString: resolved)
            })
        }
    }

    func changeHostVisibility(restoring: Bool) {
        guard busy == nil else { return }
        let previous = hostBatch, plan = hostPlan, roots = hostRoots, protected = filters
        guard restoring ? previous != nil : (plan?.count ?? 0) > 0 else { return }
        hostPlan = nil
        hostResult = nil
        hostPanel = true
        run(restoring ? "正在恢复宿主可见" : "正在对宿主隐藏插件") { [layout] in
            let progress = self.batchAuthorizationProgress()
            let vault = Vault(layout)
            let worker = Task.detached {
                if restoring, let previous { return try vault.restoreHostVisibility(previous.id, authorizationProgress: progress) }
                guard let plan else { throw ShelfError("请重新预览") }
                return try vault.hideFromHosts(plan, expectedSession: previous?.id, protected: protected, authorizationProgress: progress)
            }
            let result: Result<Batch, Error>
            do { result = .success(try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }) }
            catch { result = .failure(error) }
            await self.reloadInventory()
            (self.history, self.historyWarnings) = try await Task.detached { try vault.readHistory() }.value
            guard case let .success(batch) = result else {
                if case let .failure(error) = result {
                    self.hostResult = HostVisibilityResult(title: "操作未完成", summary: error.localizedDescription, details: [])
                }
                return
            }
            let entries = batch.entries, units = batch.hostSession?.extensions ?? []
            let storedPaths = Set(entries.filter { $0.state == .stored }.map(\.original))
            var details = entries.filter { !$0.note.isEmpty && ($0.state != .failed || (!restoring && !storedPaths.contains($0.original))) }
                .map { $0.original + " · " + $0.note }
            details += units.filter { !$0.note.isEmpty }.map { $0.unit.path + " · " + $0.note }
            let title: String, summary: String
            if restoring {
                let remaining = batch.hostRecoveryCount
                title = remaining == 0 ? "已恢复宿主可见" : "还有 \(remaining) 项待恢复"
                summary = "此批次已恢复 \(entries.filter { $0.state == .restored }.count) 个插件文件、\(units.filter { $0.state == .restored }.count) 个 AUv3 设置。重新打开宿主并扫描插件。"
            } else {
                let check = try await Task.detached { try vault.hostPreview(customRoots: roots, protected: protected) }.value
                details += check.notices + check.files.map { "仍在扫描目录 · " + $0.path }
                    + check.extensions.map { "AUv3 仍启用 · " + $0.path }
                details += await Task.detached { vault.hostRegistrationNotices(in: batch) }.value
                title = details.isEmpty ? "已完成宿主隐藏" : "宿主隐藏结果"
                summary = "此批次已暂存 \(entries.filter { $0.state == .stored }.count) 个插件文件、停用 \(units.filter { $0.state == .hidden }.count) 个 AUv3 扩展。重新打开宿主并扫描插件。"
            }
            self.hostResult = HostVisibilityResult(title: title, summary: summary, details: Array(Set(details)).sorted())
        }
    }
}

struct HostVisibilityControls: View {
    @Environment(Model.self) private var m

    var body: some View {
        if let batch = m.hostBatch {
            Button("恢复宿主可见", systemImage: "eye") { m.changeHostVisibility(restoring: true) }
                .buttonStyle(ShelfButtonStyle(.filled, compact: true))
                .help("恢复此次隐藏的 \(batch.hostRecoveryCount) 项")
            ShelfMenu(title: "更多宿主隐藏操作", symbol: "ellipsis.circle", iconOnly: true) {
                [.action("隐藏新增插件…", run: { m.previewHostVisibility() })]
            }
            .fixedSize().accessibilityLabel("更多宿主隐藏操作")
        } else {
            Button("对宿主隐藏全部插件…", systemImage: "eye.slash") { m.previewHostVisibility() }
                .buttonStyle(ShelfButtonStyle(.outlined, compact: true))
        }
    }
}

struct HostVisibilitySheet: View {
    @Environment(Model.self) private var m
    @Environment(\.shelfColors) private var colors
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ShelfSheet(title: m.hostResult?.title ?? "对宿主隐藏全部插件",
                   subtitle: m.hostResult?.summary ?? "请先保存工程并退出音频宿主。全机目录的改动会影响这台 Mac 上的其他用户。") {
            if let result = m.hostResult {
                if result.details.isEmpty {
                    Spacer()
                } else {
                    List {
                        Section("需要核对 · \(result.details.count)") {
                            ForEach(result.details, id: \.self) { Text($0).textSelection(.enabled) }
                        }
                    }.shelfList()
                }
                HStack {
                    Spacer()
                    Button("完成") { dismiss() }
                        .keyboardShortcut(.defaultAction).shelfDialogButton(prominent: true)
                }
                .shelfSheetActions()
            } else if let plan = m.hostPlan {
                List {
                    Section("宿主扫描目录") {
                        Text("当前用户和全机的 AU、VST2、VST3、AAX、CLAP、RTAS 目录，以及已注册的 AUv3。")
                        ForEach(plan.roots, id: \.self) { path in
                            HStack {
                                Text(m.displayPath(path)).textSelection(.enabled)
                                Spacer()
                                if m.hostRoots.contains(path) {
                                    Button("移除") { m.configureHostRoots(m.hostRoots.filter { $0 != path }) }
                                        .buttonStyle(.borderless)
                                }
                            }
                        }
                        Button("添加宿主的自定义扫描目录…", systemImage: "folder.badge.plus") { m.chooseHostFolders() }
                            .buttonStyle(.borderless)
                    }
                    Section("将隐藏 · \(plan.count)") {
                        if plan.count == 0 { Text("扫描范围内没有可隐藏的插件。").foregroundStyle(colors.muted) }
                        ForEach(plan.files) { file in
                            let url = URL(fileURLWithPath: file.path)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(url.lastPathComponent).shelfType(.label)
                                Text(m.displayPath(url.deletingLastPathComponent().path)).shelfType(.supporting)
                                    .foregroundStyle(colors.muted).lineLimit(1).truncationMode(.middle)
                            }.help(file.path).textSelection(.enabled)
                        }
                        ForEach(plan.extensions) { unit in Text("AUv3 · " + unit.path).textSelection(.enabled) }
                    }
                    if !plan.notices.isEmpty {
                        Section("保留或需核对 · \(plan.notices.count)") {
                            ForEach(plan.notices, id: \.self) { Text($0).textSelection(.enabled) }
                        }
                    }
                }.shelfList()
                Text("插件可恢复原位。宿主内置效果和私有格式由宿主管理。重开后若仍显示旧条目，请在宿主中重新扫描。")
                    .shelfType(.supporting).foregroundStyle(colors.muted)
                HStack {
                    Spacer()
                    Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("隐藏 \(plan.count) 项", systemImage: "eye.slash") { m.changeHostVisibility(restoring: false) }
                        .shelfDialogButton(prominent: true).disabled(plan.count == 0)
                }
                .shelfSheetActions()
            } else {
                Spacer()
                ProgressView(m.busy ?? "正在检查插件").frame(maxWidth: .infinity)
                Spacer()
                HStack {
                    Spacer()
                    if m.busy == nil {
                        Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                    } else if m.busy != "正在检查宿主扫描目录" {
                        Button("停止后续项目") { m.cancelWork() }
                    }
                }
                .shelfSheetActions()
            }
        }
        .frame(width: 660, height: 500)
        .interactiveDismissDisabled(m.busy != nil)
    }
}
