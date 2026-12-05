# Transmit 5

## 覆盖

Bundle ID 为 `com.panic.Transmit`。

| 副本 | 检测 | 一键安装 | 结构化日志 |
|---|---|---|---|
| 官网 5.6+ | Panic 正式版 Sparkle appcast，比较签名包版本对应的 build | 完整 ZIP，核对签名、Team、bundle ID、appcast build | Panic 5.x 历史页，保留日期和分节 |
| 官网 5.0–5.5 | 同一 5.x appcast | 手动更新。5.6 移除 Transmit Disk，厂商建议依赖它的用户保留 5.2.4 | 同一 5.x 历史页 |
| Homebrew 5.x | Brew 管理的 cask 依既有策略，成功的 Brew 结果优先 | Brew 升级，旧 Transmit Disk 副本受同一一键限制 | 直装 feed 获准接手时使用 5.x 历史页 |
| Mac App Store | 商店托管，以收据隔离 | 商店升级 | 商店版本说明 |
| Transmit 4 | 同 bundle ID 的已停维护版本。厂商独立 feed 保留最终版 4.4.13 | 厂商归档手动安装 | 厂商独立 4.x 日志 |
| Transmit 6 Beta | 公开测试已结束，产品查询返回 HTTP 404 | 等待厂商正式发布 | 厂商独立 6.x 日志 |

只对声明原始 `https://www.panic.com/updates/update.php` 的官网数字版本 5.x 补产品查询。裸地址返回 HTTP 400；Panic 的 `appName=Transmit 5`、`appVersion=5` 组合用于同一代产品。只按 bundle ID 改 feed 会把共享 ID 的 Transmit 4 误移到独立授权的 Transmit 5。当前 feed 仅给完整 ZIP，包内未声明 Sparkle Ed25519 公钥；enclosure 要求验证应用代码签名。官网稳定版为 universal，macOS 下限为 13。

[5.x 官网](https://panic.com/transmit/) · [Panic File Museum](https://download.panic.com/transmit/) · [厂商校验说明](https://help.panic.com/transmit/transmit5/release-integrity/) · [5.x 更新日志](https://help.panic.com/releasenotes/transmit5/) · [Transmit Disk 停用说明](https://help.panic.com/transmit/transmit5/transmit-disk/) · [商店与官网授权](https://help.panic.com/transmit/transmit5/purchase-faq/) · [4.x 停止维护](https://help.panic.com/releasenotes/transmit4/) · [6 Beta 公告](https://help.panic.com/transmit/transmit-beta/)

## 历史与实测

2026-12-05，官网 5.0/45656、5.11.6/774261、5.11.7/821687 和 4.4.13 真包使用同一 bundle ID 和 Team `VE8FC488U5`。5.11.6 和 5.11.7 为 universal，严格签名和 Gatekeeper 公证通过，5.11.7 ZIP 匹配厂商公布的 SHA-256。5.0 为 Intel Developer ID 包，内嵌 Transmit Menu。两份 Intel 公证包 5.5.2/124163 和 5.6.0/129171 同为 Panic Team，前者带 Transmit Menu 登录项，后者已经移除。5.11.6 和 5.11.7 只见 Sparkle 自身的 XPC 辅助程序。5.x appcast 在加入 `appVersion=5`、`5.0`、`5.11.6` 或 `5.11.7` 时均返回当前 5.11.7/821687。Transmit 4 的 `appName=Transmit&appVersion=4` 查询保留 4.4.13。

Panic 的菜单文档说明退出会停止正在进行的传输。程序内的一键安装沿用 Duo 的运行中更新策略。 [厂商菜单说明](https://help.panic.com/transmit/transmit5/menus/)

Apple Silicon macOS 27.2 VM 中，首次检查识别到厂商已经暂存 5.11.7 并让该更新先完成。重置测试包至 5.11.6 并关闭应用后，Duo 一键替换为 5.11.7/821687。签名、公证及最新状态通过，含测试收藏的 `Connections.transmitstore` 与更新前字节一致。未运行活动传输。

## 夜扫覆盖

`sparkle:com.panic.Transmit:stable` 从已审核的公开 feed 读取当前正式项，下载并检查完整 ZIP 及代码签名。正式版两组共用同一公开版本和 ZIP。Ed25519 校验缺口来自官网包本身。4.x 已退休的独立 feed 和 6.x 已关闭的公开测试分别在公开 feed 清单记录缺口。逐版日志由 `changelog:com.panic.Transmit:-` 检查。2026-12-05 的完整 ZIP 和逐版日志实跑均通过。
