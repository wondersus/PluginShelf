# PluginShelf 开发

本仓库独立维护，分支 `codex/pluginshelf-development` 从 lzc 的上游构建 30（`024f5ce89be8f1f543aaca5a19d50bdbfff84177`）开始。在含 `Package.swift` 的目录工作。Git 的 `upstream` 用于读取上游历史。远端目标以当前仓库配置和用户授权为准。项目结构、数据位置、迁移和发布流程见 [项目指南](docs/project.md)。

- 界面和开发沟通使用简体中文。保持原生键盘、选择、搜索、明暗主题和系统减弱动态效果。
- 文件操作使用临时目录和合成插件、安装包测试。维持路径与身份核对、禁止覆盖、事务锁和已有恢复记录的兼容性。批量操作覆盖冲突、取消和中断后的恢复。
- 基础测试使用 `scripts/swift-project.sh test -c release -Xswiftc -Osize --disable-xctest --no-parallel`。原生窗口验收使用同一命令加 `PLUGIN_SHELF_NATIVE_UI=1`，并记录实际 macOS 和链接 SDK。
- 性能基准与构建 30 或上一个独立构建候选在同机比较，记录样本规模、分布及结果校验值。使用 `scripts/benchmark.py`、`scripts/navigation-benchmark.py` 和 `scripts/native-soak.py`。验收前检查功能以及性能和内存回归。
- 更新版本时核对 `Resources/Info.plist`、`CHANGELOG.md` 和版本验收记录。用 `scripts/build-app.sh`、`scripts/build-installer-pkg.py`、`scripts/verify-build.py` 验证包体。
