import AppKit
import InstallerShelfWorkflow
import SwiftUI

struct InstallerManagementView: View {
    @EnvironmentObject private var model: ShelfModel
    @Environment(\.shelfColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: ShelfMetrics.gap) {
            HStack {
                ShelfChoices(selection: $model.page, label: "安装包页面",
                             choices: ShelfPage.allCases.map { ($0.rawValue, $0) })
                Spacer(minLength: 8)
                if model.page != .history {
                    Button("排除音频插件", systemImage: model.excludesAudioPlugins ? "checkmark" : "line.3.horizontal.decrease",
                           action: model.toggleAudioPluginExclusion)
                        .buttonStyle(ShelfButtonStyle(model.excludesAudioPlugins ? .activeMenu : .outlined))
                        .fixedSize()
                        .accessibilityAddTraits(model.excludesAudioPlugins ? .isSelected : [])
                        .accessibilityValue(model.excludesAudioPlugins ? "已开启" : "已关闭")
                        .disabled(model.busy != nil && model.activeRecognition == nil)
                        .help("从当前列表隐藏已确认的音频插件安装包")
                }
                Button(recognitionActionTitle, systemImage: "waveform") {
                    model.showPluginRecognition()
                }
                .buttonStyle(ShelfButtonStyle(.tonal))
                .fixedSize()
                .disabled(model.busy != nil && model.activeRecognition == nil)
                .help(model.activeRecognition != nil || model.hiddenRecognitionReport != nil
                      ? "重新打开识别窗口" : "检查管理目录与归档中的所有安装包，包含磁盘映像")
            }
            HStack(spacing: 8) {
                Label("管理目录", systemImage: "folder")
                    .shelfType(.label)
                    .foregroundStyle(colors.ink)
                    .fixedSize(horizontal: true, vertical: false)
                Text((model.locations.downloads.path as NSString).abbreviatingWithTildeInPath)
                    .shelfType(.supporting)
                    .foregroundStyle(colors.muted)
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(model.locations.downloads.path).textSelection(.enabled)
                if !model.isDefaultFolder {
                    Button("恢复默认") { model.restoreDefaultFolder() }
                        .buttonStyle(ShelfButtonStyle(.quiet, compact: true))
                        .fixedSize(horizontal: true, vertical: false)
                        .help("恢复使用系统下载文件夹")
                }
                Button("选择文件夹…") { chooseFolder() }
                    .buttonStyle(ShelfButtonStyle(.outlined, compact: true))
                    .fixedSize(horizontal: true, vertical: false)
            }
            .disabled(model.busy != nil)
            if let message = model.loadError {
                VStack(spacing: 0) {
                    ShelfEmptyState(title: "无法读取「\(model.folderName)」", symbol: "folder.badge.questionmark", description: message)
                        .frame(maxHeight: 155)
                    Button("重新扫描", systemImage: "arrow.clockwise") { model.refresh() }
                        .buttonStyle(ShelfButtonStyle(.filled))
                        .disabled(model.busy != nil)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .modifier(ShelfCard())
            } else {
                ZStack(alignment: .topLeading) {
                    if model.page == .history {
                        InstallerHistoryView()
                    } else {
                        InstallerFilesView(page: model.page)
                            .id(model.page)
                    }
                }
                .shelfArrival(on: model.page)
            }
        }
        .task { model.start() }
        .sheet(item: $model.recognitionReport) { report in
            PluginRecognitionSheet(report: report)
                .environmentObject(model)
        }
        .sheet(item: $model.presentedIssues) { notice in
            InstallerIssueSheet(notice: notice)
        }
        .sheet(item: $model.trashRequest) { request in
            InstallerTrashConfirmationSheet(request: request)
                .environmentObject(model)
        }
    }

    private var recognitionActionTitle: String {
        if model.activeRecognition != nil { return "查看识别进度" }
        if model.hiddenRecognitionReport != nil { return "查看识别结果" }
        return "一键识别插件安装包"
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择安装包管理目录"
        panel.prompt = "管理此文件夹"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if model.loadError == nil { panel.directoryURL = model.locations.downloads }
        if panel.runModal() == .OK, let url = panel.url { model.chooseFolder(url) }
    }
}

struct InstallerFolderButtons: View {
    @EnvironmentObject private var model: ShelfModel

    var body: some View {
        Group {
            Button(model.isDefaultFolder ? "打开下载" : "打开管理目录", systemImage: "folder") { NSWorkspace.shared.open(model.locations.downloads) }
                .help("在 Finder 中打开 " + model.locations.downloads.path)
            Button("打开归档", systemImage: "archivebox") { NSWorkspace.shared.open(model.archiveDirectory) }
                .help(model.archiveExists ? "在 Finder 中打开安装包归档" : "首次归档时创建文件夹")
                .disabled(!model.archiveExists)
        }
        .buttonStyle(ShelfButtonStyle(.quiet, compact: true))
    }
}
