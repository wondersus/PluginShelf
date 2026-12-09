# 开发和反馈

提交问题时附上 PluginShelf 版本、构建号、macOS、芯片类型和复现步骤。安装包识别问题可附扩展名、期望格式和有权分享的最小样本。共享截图和日志前遮住账号、许可凭据和私人路径。

## 本机验证

使用支持 Swift Testing 的 Apple 工具链，从仓库根目录运行。

```sh
scripts/swift-project.sh sdk-version
scripts/swift-project.sh test -c release -Xswiftc -Osize --disable-xctest --no-parallel
```

完整 Xcode 可使用 SDK 27 的 SwiftUI 宏。仅安装 Command Line Tools 的机器如果同时有默认 SDK 27 和 SDK 26，脚本使用 SDK 26。需要指定工具链时给命令设置 `DEVELOPER_DIR`，选择 SDK 时设置 `PLUGIN_SHELF_SDK` 为本机 SDK 的绝对路径。App 的最低部署目标始终是 macOS 15.0。 [Apple 的 SwiftUI 兼容性说明](https://developer.apple.com/documentation/technotes/tn3211-resolving-swiftui-source-incompatibilities-for-state-and-contentbuilder)

在已登录桌面的 Mac 上运行原生窗口用例。基准和持续操作输出放在 `dist/verification`。

```sh
PLUGIN_SHELF_NATIVE_UI=1 scripts/swift-project.sh test -c release -Xswiftc -Osize --disable-xctest --no-parallel
python3 scripts/benchmark.py run dist/verification/current --ui
python3 scripts/navigation-benchmark.py --sidebar-reveal --rounds 8 --require-matched-edges
python3 scripts/native-soak.py --seconds 60
```

## 包体验证

```sh
scripts/build-app.sh
python3 scripts/build-installer-pkg.py
python3 scripts/verify-build.py dist
```

Apple 芯片上的 Intel 切片试运行使用 Rosetta。若当前机器只能运行一种架构，可用 `--skip-smoke` 复核两个切片及包体内容，再单独运行当前架构的 `--check`。

提交时说明行为变化、验证方法和结果。独立项目的数据隔离、验证记录和远端流程见项目指南。 [项目指南](docs/project.md)
