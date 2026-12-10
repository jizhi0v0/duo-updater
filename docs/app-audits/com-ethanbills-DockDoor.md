# DockDoor

> 2026-12-10 · S+B+C · 官网直装

## 分发与副本

- Awesome Mac 收录的免费版由官网链接至 GitHub Releases。Homebrew 的 `dockdoor` cask 下载同一 DMG，并声明 `auto_updates true`。本次实测官网直装。[Awesome Mac](https://github.com/jaywcjlove/awesome-mac) · [DockDoor 官网](https://dockdoor.net) · [GitHub Releases](https://github.com/ejbills/DockDoor/releases)
- 正式版 1.42.4、1.42.5、早期 1.0.1 和 Beta 1.41.1b1、1.42.3b1 实包使用 `com.ethanbills.DockDoor` 和 Team `2Q775S63Q3`。可同时运行 ARM64、x86_64。样本的营销版本和 build 相同。
- DockDoor Pro 是厂商单独销售的 App。1.9.4 实包的 ID 为 `com.ejbills.DockDoorPro`，使用独立 appcast。免费版接入按自己的 bundle ID 与包内 feed 匹配。[DockDoor Pro 官网](https://pro.dockdoor.net) · [Pro appcast](https://pro.dockdoor.net/appcast.xml)
- 免费版实包声明的 appcast 重定向至官网。1.42.4、1.42.5、1.42.3b1 和 1.0.1 读取到相同 EdDSA 公钥。正式版和 Beta 使用完整 DMG。[包内 appcast](https://dockdoor.kepler.cafe/appcast.xml) · [官网 appcast](https://dockdoor.net/appcast.xml)

## 更新与日志

- 厂商从 `UserDefaults` 读取字符串 `updateChannel`，默认 Stable，选择 Beta 时允许 `beta` 标签。Duo 读取同一设置。两档均允许无标签的正式发布。Homebrew 安装的免费版也跟随显式选中的 Beta，用户可按副本切回仅用 Homebrew。[DockDoor 更新器实现](https://github.com/ejbills/DockDoor/blob/1.42.5/DockDoor/Utilities/UpdaterState.swift)
- 1.18.4 的厂商更新器只接受无标签的正式版。首个带渠道设置的实包为 1.18.4.6-pre1_19，随后 1.18.5 正式版也包含该设置。三组实包的版本字段均与发布标签一致。Duo 根据包内版本应用设置，避免旧副本沿用较新版保存的 Beta 偏好。[1.18.4 更新器](https://github.com/ejbills/DockDoor/blob/1.18.4/DockDoor/Utilities/UpdaterState.swift) · [首个支持偏好的发布](https://github.com/ejbills/DockDoor/releases/tag/1.18.4.6-pre1_19)
- 厂商历史 appcast 同时包含 Beta 1.42.3b1 和正式版 1.42.2。回归用例将其交给生产 Sparkle 选择逻辑，验证只有 Beta 偏好会选中 1.42.3b1。[厂商历史 appcast](https://github.com/ejbills/DockDoor/blob/c58cf6c0ca0d0e35388ac8aa4790c80c5fbccfb8/appcast.xml)
- 正式版 appcast 指向滚动网页。原生日志读取 GitHub 发布正文，保留厂商分类标题及条目。正式档只显示正式版，Beta 档同时可见两档的历史记录。
- 抽查的安装包仅包含主 App 与 Sparkle 更新组件。1.42.5 appcast 只有完整 DMG，未提供 delta。

## 夜扫覆盖

- 正式版使用 `install:sparkle:com.ethanbills.DockDoor:stable`，Beta 偏好使用 `install:sparkle:com.ethanbills.DockDoor:beta`。两档使用同一 feed 和公钥，并由夜扫按偏好过滤。`duo verify-install` 以 `sparkle:com.ethanbills.DockDoor:stable` 和 `sparkle:com.ethanbills.DockDoor:beta` 标识这两个目标。
- `changelog:com.ethanbills.DockDoor:stable`、`changelog:com.ethanbills.DockDoor:beta` 分别检查两档结构化日志。
- 现行 appcast 只有无标签的 1.42.5。以实包公钥校验了 1.42.5 和历史 Beta 1.42.3b1 下载的 EdDSA 签名。2026-12-10 定向的两档日志和完整包检查全部通过。Beta 夜扫此时选中同一正式包，带标签的历史 Beta 选择另做了回放。

## 历史与实测

- 更新接入前，在 Apple Silicon macOS 27.3 使用 `channel-verify` 检测官方 1.42.4、1.42.5 与 1.0.1 实包。旧版报告 `UPDATE → 1.42.5`，新版报告 `up to date`。日志窗显示厂商网页。
- 同一检测也在 1.41.1b1、1.42.3b1 的官方实包上返回 1.42.5。
- 接入后在相同实包上，生产来源链仍由 Sparkle 回答。1.42.4、1.0.1 和旧 Beta 1.42.3b1 在默认设置下检测到 1.42.5。1.42.5 为最新版本。正式档的原生面板返回 25 个版本，1.42.5 的 6 条说明保留了两个分节。
- 以厂商历史 appcast 复验 Beta 选包，Stable 只允许 1.42.2，Beta 同时允许 1.42.3b1 和 1.42.2。Beta 的在线日志返回 40 个版本，历史 1.42.3b1 的两个分节保留。历史 appcast 回放和在线日志读取均未执行安装。

- 2026-12-10 在 Apple Silicon macOS 27.2 VM，官网正式版 1.42.4、历史 Beta 1.42.3b1 和旧版 1.0.1 均原地升级到 1.42.5。正式版 1.42.4 运行中升级后经 Duo 重启，PID 改变，十秒后包版本仍为 1.42.5。更新后报告已是最新，严格签名、公证和 Team ID 复验通过。
