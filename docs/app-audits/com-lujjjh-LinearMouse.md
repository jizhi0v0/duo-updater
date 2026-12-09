# LinearMouse

## 分发与更新轨道

[官网](https://linearmouse.app/)提供 [GitHub Releases](https://github.com/linearmouse/linearmouse/releases) 对应的 DMG，也指向 [Homebrew cask](https://formulae.brew.sh/cask/linearmouse)。cask 的 0.13.0 DMG 与官网正式更新源指向同一个下载地址，安装包的 SHA-256 与 cask 记录一致。当前官网包为通用二进制，最低系统版本 macOS 10.15，bundle ID 为 `com.lujjjh.LinearMouse`，Team ID 为 `C5686NKYJ7`。

| 副本 | 版本或区分方式 | 跟随的源 |
|---|---|---|
| 官网与 cask 正式版 | 默认关闭 Beta | 包内 [Sparkle feed](https://linearmouse.app/appcast.xml) 的无标签条目 |
| 官网 Beta 或已启用 Beta 的正式版 | `betaChannelOn=true` | 同一个 feed，接受无标签与 `beta` 条目 |
| 旧域名官网副本 | 0.4.0、0.6.0、0.7.0 与 0.7.3 样本声明旧域名 | [历史 feed](https://app.linearmouse.org/appcast.xml) 返回 HTTP 308，最终读取现行 feed |
| Sparkle 之前的旧版 | 0.2 的 bundle ID 为 `plus.programming.LinearMouse`，0.3.0 和 0.3.4 为现用 ID。三份样本均无 feed，build 均为 1 | 首次引入自动更新的版本为 [0.4.0](https://github.com/linearmouse/linearmouse/releases/tag/v0.4.0)。这些副本需要手动替换 |

`betaChannelOn` 为 app 偏好中的布尔值，默认关闭，Sparkle 通过渠道标签据此筛选。0.5.3-beta.2 开始读取这个开关，0.5.3-beta.1 与更早的更新器只读取无标签条目。当前 Beta 包仍使用同一 bundle ID 与选项。关掉开关后，仍可在正式版真正更新时回到正式版轨道。 [厂商渠道逻辑](https://github.com/linearmouse/linearmouse/blob/v0.14.0-beta.1/LinearMouse/AutoUpdateManager.swift) [开关引入记录](https://github.com/linearmouse/linearmouse/pull/98)

## 更新检测与更新日志

feed 的 `sparkle:version` 与样本的 `CFBundleVersion`、`CFBundleShortVersionString` 一致，Beta 带完整的 `-beta.N` 后缀。正常分发的 0.12.0 与 0.13.0，以及 0.13.0-beta.7 与 0.14.0-beta.1 均已用 `channel-verify` 检查。正式轨旧包发现 0.13.0，测试轨旧包发现 0.14.0-beta.1，两轨当前包分别显示最新。以上基础路径在新增偏好绑定前验证。新增绑定令 DuoUpdater 读取用户显式选择的轨道。 通过 Homebrew 装入的同份官网包也跟随显式启用的 Beta，除非该副本被明确设定只用 Homebrew。

通用 Sparkle 路径解析 feed 自带的分版本 HTML。2026-12-10 实测正式轨 4 个版本条目、Beta 轨 30 个版本条目，首条均保留 New features、Bug fixes、Other changes 等标题。feed 提供整包 DMG，未声明 Sparkle 增量包。

## 一键安装

两条轨道的旧版与新版样本均通过严格代码签名、公证检查，Team ID 与 bundle ID 一致。实包没有 `SUPublicEDKey`，feed 没有 EdDSA 或 DSA 签名。通用 Sparkle 安装路径用包的代码签名、Team ID 与 bundle ID 校验。包内后台登录 helper 的 `LSBackgroundOnly` 为真。原地安装实测待集成验证。

0.4.0 与 0.6.0 的历史样本已通过严格代码签名，但 Gatekeeper 拒绝了旧 Apple Development 签名。0.7.0 与 0.7.3 的旧域名样本带 Developer ID 且公证通过。0.2 和 0.3.0 样本无 Team ID。0.3.4 有当前 Team ID，但沿用独立的历史 build 编号 1，超出当代 feed 使用的版本编号范围，无法按同一 Sparkle build 规则更新。

## 夜扫覆盖

- 现行 URL 对应 `install:sparkle:com.lujjjh.LinearMouse:stable` 与 `install:sparkle:com.lujjjh.LinearMouse:beta`。
- 旧域名保留独立的 `:stable:legacy-feed` 与 `:beta:legacy-feed` 记录，验证旧入口仍可使用。
- 当前与历史入口均缺少 EdDSA 公钥。Sparkle 之前的旧版缺少对应的公开 Sparkle 入口。两者在清单分别记录。
- `duo verify-install --full --only linearmouse` 负责检查四条记录的更新源与包身份。安装包验证结果待集成验证。
