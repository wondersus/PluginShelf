# 开发和反馈

[开发手册](docs/handbook/README.md) · [按任务定位源码和测试](docs/handbook/maintenance.md) · [项目索引 JSON](docs/handbook/index.json)

提交问题时附上 PluginShelf 版本、构建号、macOS、芯片类型和复现步骤。安装包识别问题可附扩展名、期望格式和有权分享的最小样本。共享截图和日志前遮住账号、许可凭据和私人路径。

修改文件操作时，在独立临时目录使用合成插件和安装包，覆盖同名冲突、身份变化、部分成功、取消及重启恢复。真实废纸篓、管理员面板、外置卷和宿主注册各有单独的验证条件，详见[测试与发行](docs/handbook/testing.md)。

## 本机验证

使用支持 Swift Testing 的 Apple 工具链，从仓库根目录运行。

```sh
scripts/swift-project.sh sdk-version
scripts/swift-project.sh test -c release -Xswiftc -Osize --disable-xctest --no-parallel
```

完整 Xcode 可使用 SDK 27 的 SwiftUI 宏。仅安装 Command Line Tools 的机器如果同时有默认 SDK 27 和 SDK 26，脚本使用 SDK 26。需要指定工具链时给命令设置 `DEVELOPER_DIR`，选择 SDK 时设置 `PLUGIN_SHELF_SDK` 为本机 SDK 的绝对路径。App 的最低部署目标始终是 macOS 15.0。 [Apple 的 SwiftUI 兼容性说明](https://developer.apple.com/documentation/technotes/tn3211-resolving-swiftui-source-incompatibilities-for-state-and-contentbuilder)

在已登录桌面的 Mac 上运行原生窗口用例时，第一条命令也会运行基础回归。其余命令按改动范围选用，样本和比较方法见[性能实验](docs/handbook/performance.md)。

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

提交时说明行为变化、测试环境、结果和未覆盖场景。请把测试数据和个人日志留在本机。

## 维护者发布

1.6.1 的通用安装包由维护者在本机从源码构建。对应提交推至独立仓库的 `main` 后，维护者用 [publish-release.sh](scripts/publish-release.sh) 将安装包上传到草稿并下载回验。另一条路径是从 `main` 手动运行 [release.yml](.github/workflows/release.yml)，在 GitHub 运行器构建新包并创建草稿。两条路径都需要核对草稿后单独发布。具体的提交、摘要与标签检查见[项目指南](docs/project.md)和[测试与发行](docs/handbook/testing.md)。
