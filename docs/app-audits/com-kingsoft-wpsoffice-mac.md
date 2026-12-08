# WPS Office 中国官网版

## 基本信息

- Bundle ID：`com.kingsoft.wpsoffice.mac`，Team ID：`YK4WKE5WAM`。
- 观测版本：`12.1.29697`（29697）与 `12.1.30313`（30313），arm64。
- [中国官网](https://mac.wps.cn/) · [官方版本与下载说明](https://help.wps.cn/c/cjwt/2117097781098360834)。

## 覆盖矩阵

| 副本 | 检测与安装 | 更新日志 |
| --- | --- | --- |
| 中国官网个人正式版 | VendorProbe 读官网下载区块，按其中的版本选择 Apple Silicon 完整 DMG。 | 全新 HTTP 会话停在金山文档单点登录页。 |
| Homebrew `wpsoffice-cn` | 同一官网下载，按既有 Homebrew 安装归属处理。 | 官网日志入口。 |
| 国际版 | 国际包使用独立的 `com.kingsoft.wpsoffice.mac.global`。 | 国际版发布轨独立。 |
| Mac App Store | 按商店收据由 Mac App Store 管理。 | 商店发布说明。 |
| WPS 365 教育版 | 单独下载的教育版使用 `com.kingsoft.wpsoffice.mac.edu`。部分院校也提供官网包并通过账号激活教育权益。 | 由相应分发渠道提供。 |
| 企业专用及其他定制包 | 由企业渠道分发。其 macOS 包身份和版本范围待独立取证。 | 由相应分发渠道提供。 |

[中国版 cask](https://formulae.brew.sh/cask/wpsoffice-cn) · [国际版 cask](https://formulae.brew.sh/cask/wpsoffice)。

## 更新检测与一键安装

官网 Online Installer ZIP 是启动下载器。正式版 probe 按官网 `banner_txt` 的版本字段比较 `CFBundleShortVersionString`。同处的第三段为构建号，用现有 `.bodyTemplate` 同时填充完整 arm64 DMG URL 的版本和构建号。这条规则读的是用户能从官方分发渠道取得的公开发布版。

完整 DMG 用仓库已有的 Vendor 安装通道，保留 Apple 签名、Bundle ID、Team 和架构校验。两版镜像根目录均提供 `wpsoffice.app` 与 `Applications` 快捷方式。包内携带 `wpslaunchhelper.app` 登录项、WPS 原生更新工具及 XPC 服务。运行中的登录项和原位升级由 VM 按实际安装结果验收。

## 更新日志

[官网更新日志](https://jump.wps.cn/jumper/v1?code=macwpsweb_2019) 跳转至[金山文档](https://www.kdocs.cn/l/cmp3Wp4rVMzB)，全新 HTTP 会话只取到单点登录页，能否匿名取得正文仍待确认。中国官网公开下载区块提供版本与发布日期。[国际站 Mac 日志](https://www.wps.com/whatsnew/mac/)截至 2026-12-07 的最新条目为 `12.1.29697.29697`，与中国官网上一版同号。页面没有标明适用的安装包，也未列出中国官网当前版 `12.1.30313`。结构化发布说明缺口登记于 `ChangelogCoverage`。

## 夜扫覆盖

- `vendor:com.kingsoft.wpsoffice.mac:stable` 由 VendorProbe 注册表自动枚举，监控中国官网正式版版本。
- `install:vendor:com.kingsoft.wpsoffice.mac:stable` 检查 Apple Silicon 完整 DMG 和签名身份。
- 日志正文尚无经过验证的公开机器读取入口，未建立日志夜扫。

## 历史与实测

2026-12-07 检查官网 HTML，`banner_txt` 给出 `12.1.30313/2026.12.02`。官网下载按钮指向 `WPS_Office_Installer.zip`。解包可见其身份为 `com.kingsoft.wpsoffice.mac.installer`，与下载后运行的 WPS Office 身份分开。

还核对了 `12.1.25867`（25867）的个人版与教育版。两者 Team 同为 `YK4WKE5WAM`，教育版的实际 bundle ID 带 `.edu` 后缀。[个人版 arm64 DMG](https://package.mac.wpscdn.cn/mac_wps_pkg/12.1.25867/WPS_Office_12.1.25867%2825867%29_arm64.dmg) · [教育版 universal DMG](https://edu-download.wpscdn.cn/download/365edu/12.1.25867/WPS365Edu_Office_25867_universal_24.43300001.dmg) · [院校 Mac 下载说明](https://oi.nju.edu.cn/WPS365/list.htm)。

| 观测版本 | 完整包 | 包信息 |
| --- | --- | --- |
| `12.1.29697`（29697） | [官方 arm64 DMG](https://package.mac.wpscdn.cn/mac_wps_pkg/12.1.29697/WPS_Office_12.1.29697%2829697%29_arm64.dmg) | 1,157,295,682 字节，SHA-256 与上一版 cask 一致。只读挂载后核对营销版本、构建号、arm64、Bundle ID 和 Team，严格签名校验通过。 |
| `12.1.30313`（30313） | [官方 arm64 DMG](https://package.mac.wpscdn.cn/mac_wps_pkg/12.1.30313/WPS_Office_12.1.30313%2830313%29_arm64.dmg) | 1,023,559,074 字节，SHA-256 与当前 cask 一致。Apple Silicon VM 的前置分诊记录中严格签名校验通过。 |

Swift fixture 以官网下载区块为输入，核对完整新包 URL、旧包应升级及新包已是最新。2026-12-07 在 Apple Silicon macOS 27.2（26B123）VM 用签名 Release CLI，将官网 `12.1.29697` 原位升级至 `12.1.30313`，`duo install` 返回 `installed` 和 `applied: true`。

2026-12-08（#2395），两轮夜扫都下载到 1,023,559,074 字节，然后在复制 DMG 内应用时收到 SIGTERM。VM 只读挂载同一镜像后，手动 `ditto` 复制约 2.8 GiB 的应用用时 330 秒，完整复制后通过严格签名校验。同轮更大的 DMG 均有正常通过的记录。中国版 WPS 的 DMG 应用复制时限因此单独设为 600 秒，夜扫和真实升级共用这段复制流程。挂载时限、取消处理和签名校验沿用原逻辑。
