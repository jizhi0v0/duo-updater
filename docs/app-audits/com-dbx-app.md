# DBX

## 基本信息与覆盖清单

[DBX](https://dbxio.com/) 的 macOS 客户端使用 `com.dbx.app`。正式版和每日 Beta 共用身份。对 Apple Silicon 选择官网 ARM64 应用包。[Homebrew cask](https://formulae.brew.sh/cask/dbx) 使用相同的应用，保留用户选择的 Homebrew 管理方式。没有发现独立的 Mac App Store、Sparkle 或 Electron 发布线。

| 观测版本 | 版本和签名证据 | 更新方式 |
|---|---|---|
| 0.1.0、0.3.0 | 同 ID，无 Team | 可检测，拒绝自动替换 |
| 0.5.0、0.6.60 | Team `TVDM965TDL`，数字版本 | 稳定版 |
| 0.6.63-beta.20261101.1、0.6.70、0.6.76 的样本 | 相同 Team，包内保留每日构建后缀 | 读取所选渠道，用完整版本比较 |
| 0.6.84、0.6.85-beta.20261223.1、0.6.85 | 相同 Team，plist 为三段数字 | 同上，完整版本取自主程序内的 Tauri 配置 |

## 更新检测与渠道

[GitHub Releases](https://github.com/t8y2/dbx/releases) 混有代理、插件和其他平台的发布。分别读取官网[稳定版](https://dl.dbxio.com/releases/stable/latest.json)或 [Beta](https://dl.dbxio.com/releases/beta/latest.json) 清单，只取当前渠道和对应标签的 `platforms.darwin-aarch64.url`。路径、文件名、晋升前后的版本必须一致。拒绝错误目录、架构、跨渠道的标签与归属不明的包。

[应用设置](https://github.com/t8y2/dbx/blob/main/apps/desktop/src/stores/settingsStore.ts)默认稳定版。可选每日版后，从[应用的 SQLite 存储](https://github.com/t8y2/dbx/blob/main/crates/dbx-core/src/persistence/storage.rs)只读查询 `app_state` 中 `editor_settings` 的 `updateChannel` 字段。数据库或键不存在时沿用默认值，读取失败、未知值、损坏或超时则暂不报价。运行时读取已提交的 WAL。扫描、启动和退出时重新读取，安装前复核。未监听业务数据库的每一次写入。[数据目录](https://github.com/t8y2/dbx/blob/main/src-tauri/src/data_dir.rs)默认为 `~/Library/Application Support/com.dbx.app`，也支持 Duo 进程可见的绝对路径 `DBX_DATA_DIR`。更新及回滚会在替换前复查数据目录和数据库路径。路径指向应用包内部或无法确认安全时拒绝替换。管理员授权期间无法继续复核这些条件，需要提权的副本仅提供检测和手动下载，Duo 不提权覆盖现有应用。仅传给其他进程的环境变量不可见。厂商的 `portable.dbx` 仅用于 Windows。

[正式版直接晋升已经测试的每日包](https://github.com/t8y2/dbx/blob/main/crates/dbx-core/src/host/update.rs)。[打包脚本](https://github.com/t8y2/dbx/blob/main/.github/scripts/prepare-macos-plist-config.mjs)会去掉两个 plist 字段的后缀。Duo 从主程序 `__TEXT,__const` 中与产品和 ID 相邻的版本字段识别构建，对比 `promoted_from`，展示清单的 `version`。新格式的完整版本缺失、矛盾或与 plist 不一致时，停止比较。选择 Beta 取决于用户设置，不能从包内的 Beta 后缀推断。用户主动选择 Beta 后，允许从原生稳定版切换到同一基础版本的每日构建。已晋升的安装包仍按实际每日构建比较，避免重复安装或回退。安装后按本次选定的目标和磁盘上的实际构建判定结果。即使渠道设置已更改或暂时无法读取，未更换的同版稳定包也不能算作每日版安装成功。

## Changelog

将当前清单的 `notes` 解析为带日期的小节和列表。正式版有中文说明，当前 Beta 清单的说明为空，不借用其他渠道的日志。没有把混合发布列表当作历史日志。

```text
    changelog pane  source structured: 1 entries; newest 0.6.85: 199 items, headings ["赞助信息", "新功能", "改进", "修复", "安装"]; first items ["ModelGo 通过一个 API Key 接入 Claude、GPT、Gemin", "从侧栏直接打开当前选中的对象分组 (@ThugKd) (PR [#17528](", "创建 Kafka 主题时可设置副本因子 (@ThugKd) (PR [#1690"]
    changelog pane  none — the pane says there are no release notes
```

## 一键安装、增量与已停放整包

稳定渠道读取人人可手动下载的公开正式版，Beta 渠道读取最新的公开每日版。清单不带设备标识或分批参数。使用完整的 `.app.tar.gz`，无需增量合并。清单的 Tauri 签名不是 SHA-256，Duo 走 Developer ID 路径，校验签名、公证、原 Team、Bundle ID、架构与完整构建。对比两个 plist 字段后再核对签名包内的构建，防止相同数字版本的另一份每日包通过。同一数字版本的两个构建在进程未退出时按完整构建保留重启提示。备份结算在两个 plist 版本都相同时会比较签名代码。

[厂商缓存](https://github.com/t8y2/dbx/blob/main/src-tauri/src/commands/update_cache.rs)在应用缓存目录的 `signed-update-v1/ready` 保留 `package` 和 `metadata.json`，记录长度、SHA-256、版本、渠道及标签。在 0.6.84 稳定版启用自动下载后，实测缓存包内为 0.6.85，记录的 `package_length` 为 49,250,405 字节，`package_sha256` 与整包实算结果一致。清单标明从 0.6.85-beta.20261224.1 晋升。Duo 仍从官网获取整包，未接管该缓存。

## 夜扫覆盖

`vendor:com.dbx.app:stable` 和 `vendor:com.dbx.app:beta` 各检查一个清单和一个 ARM64 安装包。日志随清单返回。`duo verify-install --full` 的两条安装检查均通过。

## 历史与实测

2026-12-27，两份清单的 ARM64 tar.gz 均为 49,250,405 字节，SHA-256 均为 `445eb169efd793579794612f13e40575d533da90bf3de2d384d68b5e5b383256`。解包的 0.6.85 通过严格签名和 Gatekeeper 检查，最低系统 10.13。稳定版 0.6.85 指向 0.6.85-beta.20261224.1。分别用两种独立的设置样本运行 `channel-verify`，0.6.84 和 0.6.85-beta.20261223.1 均能检测到更新，0.6.85 正式包在两条线上均为最新。

在 macOS 27.2 虚拟机使用已签名的 Release 版从工作台升级。0.6.84 稳定版关闭时更新到 0.6.85 后保持关闭。运行中测试先关闭 DBX 自动下载并确认没有已停放整包，开启 Duo 自动重启后主进程与备份进程均换新，关闭后旧进程保留到点击 Relaunch。另在 DBX 已停放 0.6.85 时完成更新并重启。每日版 0.6.85-beta.20261223.1 到 0.6.85-beta.20261224.1 的两个 plist 版本都没变，仍保留旧版备份及重启提示，手动重启后提示消失。各次复查均为最新，严格验签与 Gatekeeper 检查通过。退出与运行中升级、重启和备份按提交记录在关联 [#2741](https://github.com/jizhi0v0/duo-updater/issues/2741) 的 PR 中。

## 如何复验

下载前后版本，用 `check-bundle.sh --diff` 比较。用隔离的 `DBX_DATA_DIR` 和两种渠道设置分别执行 `channel-verify <DBX.app> --expect stable` 或 `--expect beta`。执行 `duo verify --only com.dbx.app`、`duo verify-install --full --only com.dbx.app`，并在隔离环境中复验退出与运行态安装。
