# Kuvo Code

> 审计 2026-11-15。独立于 Docker 应用 Kuvo Box（`run.kuvo.app`）；两者不是 Bundle ID 迁移关系。

## 基本信息

- Bundle ID / 签名 ID：`run.kuvo.code`
- Team ID：`C8Y523R7T5`（Developer ID Application: Serhat Andiç）
- 官方仓库：[serhatandic/kuvo](https://github.com/serhatandic/kuvo)；已发布包仍声明 `serhatandic/kuvo-code` 的更新地址。
- 产品：原生 macOS AI 编程工具，使用 opencode 引擎。
- 正式版 `0.7.2` / 上一正式版 `0.7.1`；测试版 `0.8.0-beta.1`，构建号 `0.8.0b1`。
- 支持 Apple Silicon、macOS 26 或更新版本。最早正式版 `0.1.0` 为 arm64；检查的 `0.7.1`、`0.7.2`、`0.8.0-beta.1` 为 universal。
- 更新机制：Sparkle 2，包内 `SUFeedURL` 与 `SUPublicEDKey`；无需额外版本或安装 recipe。

## 覆盖矩阵

| 轨道 | Bundle ID | 更新源 | 选择依据 |
|---|---|---|---|
| stable | `run.kuvo.code` | generic Sparkle | `updates.betas=false`，或未设值的正式版 |
| beta | `run.kuvo.code` | 同一 Sparkle feed 的 `beta` items | `updates.betas=true`，或未设值且短版本包含 `-beta` |

直接下载的正式版与测试版共用 ID；没有将 Kuvo Box 的 ID 映射到这里。当前官方 README 提供 DMG 与源码构建，本轮没有新增其他发布渠道的规则。

## 覆盖清单

- **正式版早期拷贝**：最早发布的 Code `0.1.0` 已有正确产品 ID、macOS 26 floor、Sparkle feed 和更新密钥；不借用 Box 的版本序列。
- **正式版当前拷贝**：`0.7.1` → `0.7.2` 由同一 feed 的未标记 item 提供。
- **同 ID 测试版**：`0.8.0-beta.1` 的短版本保留 `-beta.1`，构建号为 `0.8.0b1`。首次选择前默认跟随 beta；明确关闭开关后，等待比已安装 beta 更新的正式版。
- **相同团队的另一产品**：Box 与 Code 的团队和 Sparkle key 相同，但产品 ID 不同。保留安装身份检查，不登记跨产品迁移。

## Channel 详情

`KuvoCodeChannel` 读取 `run.kuvo.code` 的 UserDefaults `updates.betas` Bool。正式版 `v0.7.2` 和测试版 `v0.8.0-beta.1` 的发布源码一致：

- `Updates.wantsBetas`：保存的 Bool 优先，未设值时使用 `AppInfo.isBeta`。
- `AppInfo.isBeta`：`CFBundleShortVersionString.contains("-beta")`。
- `allowedChannels`：开启时 `["beta"]`，关闭时 `[]`。

绑定只决定允许的标签，保留包自己的 feed。明确 false 返回 authoritative stable，避免 feed 根据已安装 beta 推断后重新打开 beta。偏好监测没有包版本上下文时，缺少 key 返回 nil；首次明确关闭与缺省状态因此有不同指纹，会触发重新扫描。

发布源码：[`Updates.swift`，v0.7.2](https://github.com/serhatandic/kuvo/blob/v0.7.2/KuvoCode/Stores/Updates.swift)、[`AppInfo.swift`，v0.7.2](https://github.com/serhatandic/kuvo/blob/v0.7.2/KuvoCode/App/AppInfo.swift)。`0.1.0` 的更新器尚无渠道 delegate；其缺省选择仍为稳定版。

## 更新检测

- 包内地址：`https://github.com/serhatandic/kuvo-code/releases/latest/download/appcast.xml`
- 当前可读地址：`https://github.com/serhatandic/kuvo/releases/latest/download/appcast.xml`
- feed 同时包含 stable `0.7.2` 与 `<sparkle:channel>beta</sparkle:channel>` 的 `0.8.0b1`，两个 item 都声明最低 macOS `26.0`。
- 不添加 GitHubReleaseRule：generic Sparkle 已提供版本、构建、OS floor、归属正确产品的安装地址和签名。

## Changelog

feed 使用 `<description sparkle:format="markdown">` 内联更新说明，生产 Sparkle 解析器可生成原生条目。正式版 `0.7.2` 与测试版 `0.8.0-beta.1` 的现有说明均为 bullet 列表，没有需要保留的分节标题；无需额外抓取网页或 recipe。

本轮 VM 的 `channel-verify`：stable 为 `source structured: 1 entries; newest 0.7.2: 8 items, headings []`；beta 为 `source structured: 2 entries; newest 0.8.0-beta.1: 25 items, headings []`。当前厂商说明本来没有分节标题。工作台实窗确认原生条目，见[截图与回执](../../verify/kuvo-identities/README.md)。

## 一键安装

安装包为 `KuvoCode.dmg`，解出 `Kuvo Code.app`。检查的最早正式版、前一正式版、当前正式版与测试版同为 `C8Y523R7T5`，严格深度资源签名校验均通过，使用同一 Sparkle key。包内无 `Contents/Library/LoginItems`、`Contents/Helpers`、LaunchAgent 或 LaunchDaemon 条目；应用未开启 App Sandbox。

本轮独立 macOS VM 实测：

- 静止 0.7.1 → 0.7.2：`applied:true / outcome:installed / route:sparkle`，下载 29,022,193 bytes；安装后 strict deep 验签、Notarized Developer ID、ID / Team 检查通过，与官方包文件比较无差异。
- 运行中让 Sparkle 下载完 0.7.2、显示 Ready to Install：`duo install` 返回 `skipped`（已暂存），`duo restart` 等待厂商安装完成，输出 `quit — its own updater applied 0.7.2`；10 秒内磁盘始终为 0.7.2。
- 从原生设置打开 Get beta updates：偏好变为 true，Duo 检测 0.8.0-beta.1；运行中 `duo install` 下载 31,862,955 bytes 并完成替换，`duo restart` 成功，10 秒内版本保持 0.8.0-beta.1，strict deep 验签通过。
- 在 beta 内从原生设置关闭开关：偏好变为 false，Duo 只读取正式版 0.7.2，`hasUpdate:false`；安装命令没有计划项，保留已安装 beta，等待后续正式版。

VM 原有 `KeepBackups=0`，没有新增 Kuvo Code 备份。原始回执见[验证记录](../../verify/kuvo-identities/README.md)。

## 已停放整包（自更新器下完、还没装的那份）

本轮真实下载在 `~/Library/Caches/run.kuvo.code/org.sparkle-project.Sparkle/Installation/<random>/<UUID>.dmg` 留下 29,022,193-byte 的 0.7.2 整包，并有 Sparkle 安装器等待退出；不是按文件存在就猜测已可用，UI 已显示 Ready to Install，Duo 也识别为 staged 0.7.2。`duo restart` 交接后该目录无文件，磁盘稳定为 0.7.2。

本轮验证的是同目标暂存包交接；未构造“已暂存旧版、Duo 安装更高版本”的碰撞。opencode 的业务会话、账户与远端连接不属于升级验证。

## 历史与实测

### 2026-11-15：独立产品与渠道信号

只读挂载以下官方 DMG，逐个读取 Info.plist、签名、主程序架构和组件目录；没有在宿主机安装或启动应用。

| 包版本 | 短版本 / 构建 | 签名 ID | Team | 最低系统 | 架构 | strict deep 验签 |
|---|---|---|---|---|---|---|
| `0.1.0` | `0.1.0` / `0.1.0` | `run.kuvo.code` | `C8Y523R7T5` | `26.0` | arm64 | exit 0 |
| `0.7.1` | `0.7.1` / `0.7.1` | `run.kuvo.code` | `C8Y523R7T5` | `26.0` | x86_64 + arm64 | exit 0 |
| `0.7.2` | `0.7.2` / `0.7.2` | `run.kuvo.code` | `C8Y523R7T5` | `26.0` | x86_64 + arm64 | exit 0 |
| `0.8.0-beta.1` | `0.8.0-beta.1` / `0.8.0b1` | `run.kuvo.code` | `C8Y523R7T5` | `26.0` | x86_64 + arm64 | exit 0 |

四包 `SUPublicEDKey` 均为 `uG/YbzL4kf+DAYCiTTfK8ztEOBo96hkEAuKk9rw9BE4=`。源码与包共同确认 Code 自最早发布起就与 Box 使用不同 ID，不能据仓库旧名字把两个产品串成升级链。

## 如何复验

```sh
swift test --package-path DuoUpdaterCore --filter KuvoCodeChannelTests
swift run --package-path application-test channel-verify <KuvoCode-0.7.1.dmg> --expect stable
swift run --package-path application-test channel-verify <KuvoCode-0.7.2.dmg> --expect stable
swift run --package-path application-test channel-verify <KuvoCode-0.8.0-beta.1.dmg> --expect beta
```

实际开关切换、`duo install` 与 `duo restart` 在独立 VM 执行；宿主机的偏好和安装不用于这些有副作用的验证。

## 夜扫覆盖（2026-12-28）

`install:sparkle:run.kuvo.code:beta` 从原有混合 feed 取得 0.8.0-beta.105。VM 中验证该包只有 arm64，严格验签、Gatekeeper 和旧公钥的归档验证通过，Team 仍为 `C8Y523R7T5`，应用标识仍为 `run.kuvo.code`。新包声明独立的 `https://github.com/serhatandic/kuvo/releases/download/beta/appcast.xml`，公钥仍为 `uG/YbzL4kf+DAYCiTTfK8ztEOBo96hkEAuKk9rw9BE4=`。增加 `install:sparkle:run.kuvo.code:beta:beta-feed`，保留原有 stable 和 beta 目标。两种 beta 来源均允许 beta 标签。

同日 VM 用 `verify-install --full` 复核两条 beta 的 0.8.0-beta.105 及 `install:sparkle:run.kuvo.code:stable` 的 0.7.2，三项整包签名均通过。
