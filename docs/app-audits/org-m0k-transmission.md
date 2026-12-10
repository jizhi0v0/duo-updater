# Transmission

> 2026-12-10 · S+C · 官网直装

## 分发与渠道

- Awesome Mac 收录的原生 macOS 客户端由官网链接到 GitHub Releases。Homebrew 的 `transmission` cask 使用同一官方 DMG，并声明 `auto_updates true`。正式 cask 中的显式 Beta 偏好会随应用渠道检查，用户指定仅用 Homebrew 时仍以 cask 为准。[`transmission@beta`](https://formulae.brew.sh/cask/transmission@beta) 同时收正式和 Beta，哪怕当前安装的是已晋升的正式版也保留 Beta 渠道。`transmission@nightly` 指向 Jenkins，Homebrew 已于 2026-09-01 因 Gatekeeper 验证失败而禁用。 [Awesome Mac](https://github.com/jaywcjlove/awesome-mac) · [Transmission 下载页](https://transmissionbt.com/download)
- 正式版和公开 Beta 实包使用 `org.m0k.transmission`。4.0.0-beta.3、4.1.0-beta.2、4.1.0-beta.5 的版本字段包含 Beta 标记，清单地址与正式版相同。当前清单只有无标签的正式版本，旧 Beta 可以升级到正式版。 [包内 Sparkle 清单](https://update.transmissionbt.com/appcast.xml)
- 厂商在 2.x 通过 `AutoUpdateBeta` 选择 Sparkle 的 Beta 标签。2.x 的 Beta 构建固定选 Beta。3.00 至 4.0.5 的选项处理为空操作，Duo 按包内版本保留正式或 Beta 身份，4.0.6 恢复按同一偏好筛选预发布。Duo 读取这个设置，并从清单中的新版构建号识别预发布。历史正式版的三段旧构建号保持原渠道。 [4.0.5 设置处理](https://github.com/transmission/transmission/blob/4.0.5/macosx/PrefsController.mm) · [4.0.6 版本比较器](https://github.com/transmission/transmission/blob/4.0.6/macosx/VersionComparator.mm)
- 官网页面的历史清单曾发布没有 Sparkle 渠道标签的 4.1.0-beta.5。这份清单同时提供 4.0.6 正式版和 4.1.0-beta.5。 [历史厂商清单](https://github.com/transmission/transmission.github.io/blob/8ae03f9650e4138c962255ee172c75cccaf1aeea/appcast.xml)
- 官网单列 Jenkins Nightlies。构建 10023 的通用 DMG 带有 `4.1.0-beta.5` 与 commit `a3202cbe47`，签名为 ad-hoc，Team 为空。它声明相同 Sparkle 清单，仅携带 DSA 公钥。同版本的公开 Beta 和这份快照均为 build `14718.1.5`。公开 Beta 的签名标识为 `org.m0k.transmission`，Jenkins 的 ad-hoc 标识为 `Transmission`。后者识别为 nightly，清单中的无标签正式版及公开 Beta 均被过滤，发布记录也不展示这些渠道的内容。基于 Jenkins 编号或 commit 的快照升级缺少独立的 Sparkle 清单与可信安装包，Duo 的无 Team 安装路径需要 EdDSA 更新公钥。 [Jenkins 构建 10023](https://build.transmissionbt.com/job/trunk-mac/10023/)

## 包签名与安装

- 4.1.4 和 4.1.5 是 ARM64 与 x86_64 通用包。两版使用相同 EdDSA 公钥，4.1.5 的 DMG 通过该公钥和厂商 appcast 的签名验证，SHA-256 也与官网下载页一致。
- 4.1.3、4.0.6、4.0.0、公开 Beta 样本及 3.00、2.94 使用旧 DSA 公钥；3.00、2.94 是 Intel 包。抽查的这些公开发行包与 4.1.4、4.1.5 均为 Team `5DPYRBHEAR`，严格签名与公证检查通过。
- Intel 版 2.84 仍用同一 Team，包内清单地址以 HTTP 开头。该地址与同路径 HTTPS 均重定向至官网同一清单，Duo 只将实包的这个确切 HTTP 地址升级为 HTTPS。Intel 2.42 使用相同旧地址，但没有 Team 与 EdDSA 公钥，支持检测并由用户手动换包。1.54 为 i386 包。
- 清单中的完整 DMG 按适用的 macOS 版本分列。在 Duo 支持的 macOS 15 及更新系统上，4.1.5 满足系统要求。Duo 对携带 EdDSA 公钥的副本验证完整包签名；旧 DSA 副本由同一 Developer ID Team 与 bundle 身份保护安装。当前 4.1.5 条目没有提供 delta。

## 发布记录

- Sparkle 的正式版摘要页链接到同一版本的 GitHub 正文。Duo 从 GitHub 返回的最近 40 条发布记录读取正文，保留厂商的安全修复、各平台与 macOS 客户端等分节。正式偏好只显示正式发布，Beta 偏好同时显示 Beta 和可升级到的正式发布。 [厂商摘要页](https://transmissionbt.com/appcast/releasenotes.html) · [发布记录](https://github.com/transmission/transmission/releases)

## 夜扫覆盖

- 当前 EdDSA 组使用 `sparkle:org.m0k.transmission:stable` 与 `sparkle:org.m0k.transmission:beta`。
- 旧 DSA 组使用 `sparkle:org.m0k.transmission:stable:legacy-dsa` 与 `sparkle:org.m0k.transmission:beta:legacy-dsa`。
- 旧 HTTP 与 DSA 组使用 `sparkle:org.m0k.transmission:stable:legacy-http-dsa` 与 `sparkle:org.m0k.transmission:beta:legacy-http-dsa`。这六项由 `duo verify-install --full` 核验，写入基线时 finding ID 带 `install:` 前缀。
- 旧 DSA 组使用同一 HTTPS 清单和 Developer ID 验证方式。当前 EdDSA 组额外使用从正式包读出的公钥校验。`feed:org.m0k.transmission:stable` 与 `feed:org.m0k.transmission:beta` 检查旧 HTTP 地址经绑定修正后的正式与 Beta 清单。Jenkins 快照与 2.42 无签名身份的副本作为各自的缺口记录。
- 结构化发布记录通过 `changelog:org.m0k.transmission:stable`、`changelog:org.m0k.transmission:beta` 检查。在下述 VM 中，两个 feed、两个 changelog 及六项完整安装包检查全部通过。安装包核验无警告、无未解析目标、无跳过。

## 历史与实测

- 接入前使用 Apple Silicon 实机上的生产 `channel-verify` 读取 4.1.3 与 4.1.5。旧版显示可更新至 4.1.5，新版显示已是最新。发布记录显示厂商网页。
- 4.1.4、4.0.6、3.00、2.94 和三个签名 Beta 样本探测同一清单。记录按包内版本、构建号及签名组区分。
- 现有 Sparkle 路径在 Apple Silicon macOS VM 中用签名 Release CLI 完成 4.1.3 至 4.1.5 的原地升级，安装结果为 `complete`。这个预检先于发布记录与旧 HTTP 清单改动。
- 加入发行记录后，4.1.3 和 4.1.5 的原生面板解析出 32 个正式版本。4.1.5 保留了 `Security`、`All Platforms`、`macOS Client` 等分节。签名 4.1.0-beta.5 仍由同一清单检测到 4.1.5。Beta 偏好的发布记录解析出 40 个版本。
- 接入的生产检测在 2.84 真包中将声明的 HTTP 清单替换为 HTTPS，并从 Sparkle 返回 4.1.5。
- 历史清单在生产解析器中回放。4.0.6 关闭 Beta 时选中正式版 4.0.6，开启时选中 4.1.0-beta.5。2.84 可跟随 Beta，3.00 与 4.0.5 在同一偏好输入下仍选中正式版。

### macOS 27.2 Apple Silicon VM 验收（2026-12-10）

使用 `8161ebf06` 构建的 Developer ID 签名 Release CLI，更新目标为 4.1.5（14718.1.599）。

| 官网副本 | 检测与安装结果 |
|---|---|
| 4.1.4 正式版 | 关闭时与运行中分别完成原地升级。已完成首次设置且没有传输任务的实例通过 `duo restart` 切到新进程（23385 → 23423）。 |
| 4.1.0-beta.5、4.0.0-beta.3 | 两份公开 Beta 分别在开启 Beta 偏好和旧版按包内版本选轨时识别为 Beta，均升级至正式版 4.1.5。 |
| 2.84，Intel、旧 HTTP feed | 识别到正式版。无人值守模式保留旧版本，显式确认跨大版本后完成原地升级。 |
| 2.42，无签名 Team | 显示更新并给出手动路径。尝试安装时因缺少可比对的 Team 而跳过，原副本仍为 2.42。 |
| Jenkins 10023 | 与公开 Beta 共享版本和构建号。实际扫描识别为 nightly，未提供正式版更新，日志面板为空，安装命令没有替换副本。 |

五次成功安装均下载 11,516,315 字节的完整 DMG。升级后均显示最新，严格签名验证通过，Team 为 `5DPYRBHEAR`，Gatekeeper 确认为公证 Developer ID。对同一份 4.1.4 切换偏好，日志面板分别显示 32 条正式发布和 40 条含 Beta 的发布。4.1.5 正文有 34 条内容，保留 `Security`、`All Platforms` 和 `macOS Client` 等标题。Homebrew 渠道归属由 Core 测试覆盖。
