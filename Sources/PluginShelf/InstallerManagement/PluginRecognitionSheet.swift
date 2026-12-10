import InstallerShelfCore
import InstallerShelfWorkflow
import SwiftUI

struct PluginRecognitionSheet: View {
    let report: PluginRecognitionReport
    @EnvironmentObject private var model: ShelfModel
    @Environment(\.shelfColors) private var colors
    @State private var chosenGroup: AudioPluginVerdict?
    @State private var phase: PluginRecognitionReport.Phase
    @State private var groups: [AudioPluginVerdict: [PluginRecognitionReport.Entry]]

    init(report: PluginRecognitionReport) {
        self.report = report
        _phase = State(initialValue: report.phase)
        _groups = State(initialValue: report.groups)
    }

    private var isRunning: Bool { phase == .preparing || phase == .scanning || phase == .stopping }

    private var group: AudioPluginVerdict {
        if let chosenGroup { return chosenGroup }
        if !isRunning, groups[.confirmed] == nil, groups[.possible] != nil { return .possible }
        return .confirmed
    }

    private var choices: [(String, AudioPluginVerdict)] {
        let labels: [(String, AudioPluginVerdict)] = [("已确认", .confirmed), ("疑似", .possible), ("待判断", .unknown), ("未发现", .notFound)]
        return labels.map { ("\($0.0) \(groups[$0.1]?.count ?? 0)", $0.1) }
    }

    var body: some View {
        ShelfSheet(title: "插件安装包识别",
                   subtitle: "检查「\(model.folderName)」和「\(model.locations.archive.lastPathComponent)」。磁盘映像会以只读方式打开。",
                   onClose: close) {
            RecognitionProgress(report: report)
            ShelfChoices(selection: Binding(get: { group }, set: { chosenGroup = $0 }),
                         label: "识别结果分类", choices: choices)
            let entries = groups[group] ?? []
            if entries.isEmpty {
                ShelfEmptyState(title: emptyTitle, symbol: "doc.text.magnifyingglass", description: emptyDescription)
                    .modifier(ShelfCard())
            } else {
                List(entries) { entry in
                    let checked = entry.canSelect && model.isPluginSelected(entry.item)
                    HStack(spacing: 12) {
                        if entry.canSelect {
                            Toggle("选择 \(entry.item.name)", isOn: Binding(
                                get: { model.isPluginSelected(entry.item) },
                                set: { model.setPluginSelected($0, for: entry.item) }))
                                .toggleStyle(.checkbox).labelsHidden()
                                .accessibilityLabel("选择 \(entry.item.name)")
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.item.name).shelfType(.control).lineLimit(1).truncationMode(.middle).help(entry.url.path)
                            let location = entry.page == .archive ? "已归档" : entry.item.isRetained ? model.folderName + " · 已保留" : model.folderName
                            Text(([location] + entry.inspection.formats).joined(separator: " · "))
                                .shelfType(.label).foregroundStyle(checked ? colors.onRowSelection : colors.primary)
                            ForEach(entry.inspection.evidence, id: \.self) { reason in
                                Text(reason).shelfType(.supporting)
                                    .foregroundStyle(colors.rowInk(selected: checked, secondary: true))
                                    .lineLimit(2).truncationMode(.middle).help(reason).textSelection(.enabled)
                            }
                        }
                        Spacer(minLength: 4)
                        Button {
                            model.reveal(entry.item, on: entry.page)
                        } label: {
                            Image(systemName: "folder")
                        }
                        .buttonStyle(ShelfButtonStyle(.quiet, compact: true, iconOnly: true))
                        .accessibilityLabel("在 Finder 中显示 \(entry.item.name)").help("在 Finder 中显示")
                    }
                    .padding(.vertical, 5)
                    .foregroundStyle(colors.rowInk(selected: checked))
                    .shelfCheckBackground(checked, colors: colors)
                }
                .shelfList()
            }
            HStack(spacing: 8) {
                let selected = model.selectedPlugins(in: report).count
                let eligible = entries.filter(\.canSelect)
                if group == .confirmed && !eligible.isEmpty {
                    let all = eligible.allSatisfy { model.isPluginSelected($0.item) }
                    Button(all ? "取消全选已确认" : "全选已确认") {
                        model.togglePluginSelection(eligible.map(\.item))
                    }.buttonStyle(ShelfButtonStyle(.outlined, compact: true))
                }
                Text("已选 \(selected) 项").shelfType(.label).foregroundStyle(colors.muted)
                Spacer()
                if isRunning {
                    Button("停止识别") { model.stopPluginRecognition() }
                        .buttonStyle(ShelfButtonStyle(.outlined)).disabled(phase == .stopping)
                } else {
                    Button("完成") { model.dismissPluginRecognition(report, keepReport: false) }
                        .buttonStyle(ShelfButtonStyle(.quiet))
                    Button(selected == 0 ? "归档所选" : "归档所选 \(selected) 项", systemImage: "archivebox") {
                        model.archivePlugins(in: report)
                    }
                    .buttonStyle(ShelfButtonStyle(.filled)).disabled(selected == 0 || !model.canArchive)
                }
            }
        }
        .frame(width: 650, height: 465)
        .interactiveDismissDisabled(isRunning)
        // Keep per-item name changes in the progress view while rows update by batch.
        .onReceive(report.$phase) { phase = $0 }
        .onReceive(report.$groups) { groups = $0 }
    }

    private func close() { model.dismissPluginRecognition(report) }

    private var emptyTitle: String {
        if case .failed = phase { return "无法读取「\(model.folderName)」" }
        if isRunning { return "正在查找此类安装包…" }
        if phase == .stopped && report.completed == 0 { return "已停止识别" }
        if report.total == 0 { return "没有可检查的安装包" }
        switch group {
        case .confirmed: return "没有已确认的插件安装包"
        case .possible: return "没有仅凭名称判断的项目"
        case .unknown: return "没有待判断的项目"
        case .notFound: return "没有归入「未发现」的项目"
        }
    }

    private var emptyDescription: String? {
        if case let .failed(message) = phase { return message }
        if group == .confirmed, report.completed > 0 {
            return "找到插件文件或音频扩展清单时，安装包会列在这里。"
        }
        return nil
    }
}

private struct RecognitionProgress: View {
    @ObservedObject var report: PluginRecognitionReport
    @Environment(\.shelfColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(status).shelfType(.control).lineLimit(1).truncationMode(.middle).help(status)
                Spacer()
                Text("\(report.completed) / \(report.total)").monospacedDigit().shelfType(.label).fixedSize()
                    .accessibilityLabel("已检查 \(report.completed) 项，共 \(report.total) 项")
            }
            if report.isRunning {
                if report.phase == .preparing {
                    ProgressView().progressViewStyle(.linear)
                } else {
                    ProgressView(value: Double(report.completed), total: Double(max(1, report.total)))
                }
            }
            if report.pendingDownloads > 0 {
                Text("已跳过 \(report.pendingDownloads) 项尚未完成的下载").shelfType(.supporting).foregroundStyle(colors.muted)
            }
            if let warning = report.archiveWarning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(colors.error)
            }
        }
    }

    private var status: String {
        switch report.phase {
        case .preparing: return "正在查找安装包…"
        case .scanning: return "正在检查 " + report.currentName
        case .stopping: return "正在停止并清理临时文件…"
        case .stopped: return "已停止，已检查的结果可在下方查看"
        case .complete: return report.archiveWarning == nil ? "识别完成" : "已检查可读取的项目"
        case .failed: return "扫描未完成"
        }
    }
}
