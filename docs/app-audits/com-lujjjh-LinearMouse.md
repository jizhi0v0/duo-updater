# LinearMouse

## 分发与更新轨道

[官网](https://linearmouse.app/)提供 [GitHub Releases](https://github.com/linearmouse/linearmouse/releases) 对应的 DMG，也指向 [Homebrew cask](https://formulae.brew.sh/cask/linearmouse)。cask 的 0.13.0 DMG 与官网正式更新源指向同一个下载地址，安装包的 SHA-256 与 cask 记录一致。当前官网包为通用二进制，最低系统版本 macOS 10.15，bundle ID 为 `com.lujjjh.LinearMouse`，Team ID 为 `C5686NKYJ7`。

| 副本 | 版本或区分方式 | 跟随的源 |
|---|---|---|
| 官网与 cask 正式版 | 默认关闭 Beta | 包内 [Sparkle feed](https://linearmouse.app/appcast.xml) 的无标签条目 |
| Homebrew Beta cask | 安装凭据属于 [`linearmouse@beta`](https://formulae.brew.sh/cask/linearmouse@beta) | Homebrew Beta 轨道，cask 来源的结果显示为 Beta |
| 官网 Beta 或已启用 Beta 的正式版 | `betaChannelOn=true` | 同一个 feed，接受无标签与 `beta` 条目 |
| 旧域名官网副本 | 0.4.0、0.6.0、0.7.0 与 0.7.3 样本声明旧域名 | [历史 feed](https://app.linearmouse.org/appcast.xml) 返回 HTTP 308，最终读取现行 feed |
| Sparkle 之前的旧版 | 0.2 的 bundle ID 为 `plus.programming.LinearMouse`，0.2.8、0.3.0 和 0.3.4 为现用 ID。四份样本均无 feed，build 均为 1 | 首次引入自动更新的版本为 [0.4.0](https://github.com/linearmouse/linearmouse/releases/tag/v0.4.0)。通过官方 GitHub 正式发布比较营销版本。检测到新版后提供厂商下载页 |

`betaChannelOn` 为 app 偏好中的布尔值，默认关闭，Sparkle 通过渠道标签据此筛选。0.5.3-beta.2 开始读取这个开关，0.5.3-beta.1 与更早的更新器只读取无标签条目。当前 Beta 包仍使用同一 bundle ID 与选项。关掉开关后，仍可在正式版真正更新时回到正式版轨道。 [厂商渠道逻辑](https://github.com/linearmouse/linearmouse/blob/v0.14.0-beta.1/LinearMouse/AutoUpdateManager.swift) [开关引入记录](https://github.com/linearmouse/linearmouse/pull/98)

## 更新检测与更新日志

feed 的 `sparkle:version` 与样本的 `CFBundleVersion`、`CFBundleShortVersionString` 一致，Beta 带完整的 `-beta.N` 后缀。正常分发的 0.12.0 与 0.13.0，以及 0.13.0-beta.7 与 0.14.0-beta.1 均已用 `channel-verify` 检查。正式轨旧包发现 0.13.0，测试轨旧包发现 0.14.0-beta.1，两轨当前包分别显示最新。以上基础路径在新增偏好绑定前验证。新增绑定令 DuoUpdater 读取用户显式选择的轨道。偏好不可读时暂停选包，偏好缺省时跟随正式轨。通过正式 cask 装入的同份官网包也跟随显式启用的 Beta，除非该副本被明确设定只用 Homebrew。独立的 Beta cask 按安装凭据留在 Homebrew Beta 轨道。

通用 Sparkle 路径解析 feed 自带的分版本 HTML。2026-12-10 实测正式轨 4 个版本条目、Beta 轨 30 个版本条目，首条均保留 New features、Bug fixes、Other changes 等标题。feed 提供整包 DMG，未声明 Sparkle 增量包。

## 一键安装

两条轨道的旧版与新版样本均通过严格代码签名、公证检查，Team ID 与 bundle ID 一致。实包没有 `SUPublicEDKey`，feed 没有 EdDSA 或 DSA 签名。通用 Sparkle 安装路径用包的代码签名、Team ID 与 bundle ID 校验。包内后台登录 helper 的 `LSBackgroundOnly` 为真。2026-12-10 在 Apple Silicon macOS 27.2 VM，正式版 0.12.0 和旧 feed 副本 0.7.3 原地升级到 0.13.0，测试版 0.13.0-beta.7 原地升级到 0.14.0-beta.1。0.12.0 运行中升级后经 Duo 重启，PID 改变，十秒后包版本仍为 0.13.0。更新后均报告已是最新，严格签名、公证和 Team ID 复验通过。

0.4.0 与 0.6.0 的历史样本已通过严格代码签名，但 Gatekeeper 拒绝了旧 Apple Development 签名。0.7.0 与 0.7.3 的旧域名样本带 Developer ID 且公证通过。0.2、0.2.8、0.3.0 和 0.3.1 样本无 Team ID。0.3.2 至 0.3.4 由 Apple Development 签名，包内 Team ID 与当前版一致。VM 中试装 0.3.4 → 0.13.0 时签名要求拒绝证书转换，原版本、签名和 inode 均保留。最终构建在 VM 对 0.2、0.2.8、0.3.0 和 0.3.4 均检测到 0.13.0 并提供手动下载，执行更新命令时四份旧包均原样保留。

## 夜扫覆盖

- 现行 URL 对应 `install:sparkle:com.lujjjh.LinearMouse:stable` 与 `install:sparkle:com.lujjjh.LinearMouse:beta`。
- 旧域名保留独立的 `:stable:legacy-feed` 与 `:beta:legacy-feed` 记录，验证旧入口仍可使用。
- 当前与历史 Sparkle 入口均缺少 EdDSA 公钥，夜扫检查完整包身份。
- Sparkle 之前的旧版由 `github:linearmouse/linearmouse:stable` 和 `github:linearmouse/linearmouse:stable:original-id` 提供版本检测。这些规则只监控正式发布版本，完整安装包由现行与历史 Sparkle 路径核验。

2026-12-10 定向实跑，两条 GitHub 版本检查和四条 Sparkle 完整安装包检查全部通过。
