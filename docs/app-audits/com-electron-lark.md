# 飞书（Feishu）

## 基本信息

- 中国大陆官网客户端，Bundle ID `com.electron.lark`，Team ID `XY6NLV7YTS`。DMG 内的文件名是 `Lark.app`。
- 国际版 Lark 官网包使用 `LarkSuite.app`、Bundle ID `com.larksuite.larkApp` 和 Team ID `JBRN9C6V7T`。

## 覆盖矩阵

| 安装副本 | VendorProbe | 结构化更新日志 |
| --- | --- | --- |
| Apple Silicon 官网正式版，签名框架清单确认产品和版本 | ✓ 一键 DMG | 未找到与当前 macOS 构建对应的公开逐版记录 |
| 国际版 Lark | — | — |
| 同 ID 且缺少可用正式版清单的副本 | — | — |

## 更新检测与安装

[官网下载接口](https://www.feishu.cn/api/downloads) 在 `MacOS_m1.download_link` 发布可直接下载的 Apple Silicon 正式版及版本化文件名。规则只使用中国大陆飞书 CDN 的该行。所比较的是当前官网向所有用户提供的正式版。

签名框架的 `Contents/Frameworks/Lark Framework.framework/Resources/manifest.json` 中，`appIdName` 标明产品，`isOfficialRelease` 标明正式发行，`appVersion` 是官网对应的产品版本。扫描、已下载包、安装结果和恢复检查均读取它，LaunchServices 的构建号比较仍使用 Chromium 的 `CFBundleVersion`。

一键沿用现有 DMG 解包和签名连续性校验，并要求下载包的签名清单版本等于报价。观察到的官网 DMG 内为完整应用包。官网 Intel 资产及内测包未在 Apple Silicon 路线使用。

## Changelog

[飞书帮助中心功能更新分类](https://www.feishu.cn/hc/zh-CN/category/7016613735984873500-%E5%8A%9F%E8%83%BD%E6%9B%B4%E6%96%B0) 发布面向多个平台的功能文章。当前官网 macOS 下载接口只包含安装资产、版本和日期等信息。尚无可核对到当前 Mac 构建的公开发布说明供结构化展示。

## 夜扫覆盖

VendorProbe 自动登记 `vendor:com.electron.lark:stable`，完整 DMG 检查为 `install:vendor:com.electron.lark:stable`。覆盖中国大陆官网 Apple Silicon 正式版。

## 历史与实测

2026-12-07 核对 [飞书 8.9.9](https://sf3-cn.feishucdn.com/obj/ee-appcenter/145de2d8/Feishu-darwin_arm64-8.9.9-signed.dmg) 和 [飞书 8.9.13](https://sf3-cn.feishucdn.com/obj/ee-appcenter/cdd3e70d/Feishu-darwin_arm64-8.9.13-signed.dmg)。两个官网包的 Info.plist 都报 `147.0.7727.149 (7727.149)`，框架清单分别报 `8.9.9` 和 `8.9.13`。两者 Bundle ID、Team ID 一致，严格签名和公证票据验证通过。

对照的 [国际版 8.9.13](https://lf16-larkversion.larksuitecdn.com/obj/lark-version-sg/5b6d54bb/Lark-darwin_arm64-8.9.13-signed.dmg) 拥有相同的 Chromium 版本和不同的 Bundle ID、Team ID，清单产品名为 `Lark`。

2026-12-07 在 Apple Silicon macOS 27.2（26B123）VM 用签名 Release CLI，官网测试副本从 `8.9.9` 原位升级至 `8.9.13`，`duo install` 返回 `installed` 和 `applied: true`。

同日在 VM 用接入分支 `4fef2c2ed` 的签名 Release GUI，从工作台点击「Update 8.9.13」。自动重启开启时，运行 `8.9.9` 的 PID `38584` 退出，升级后的飞书以 PID `46460` 启动。

关闭自动重启后重跑。安装完成时，磁盘签名清单已为 `8.9.13`，运行 `8.9.9` 的 PID `47153` 仍存活，飞书工作台页显示「Relaunch」。点击后旧进程退出，原路径的飞书以 PID `48058` 启动，工作台显示「v8.9.13 · up to date」并收起重启按钮。
