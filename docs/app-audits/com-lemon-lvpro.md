# 剪映专业版

## 基本信息

- Bundle ID: `com.lemon.lvpro`
- Team ID: `X2JNK7LY8J`
- 观测版本: 11.9.3，官网正式版
- 发布渠道: 官网直装

## 覆盖矩阵

| 发行轨 | 检测 | 结构化日志 | 安装 |
| --- | --- | --- | --- |
| 官网正式版 | VendorProbe | ChangelogRecipe | 厂商签名 DMG |
| 官网 Beta | 识别本地测试轨 | — | 继续由厂商更新 |

## 更新检测

设置接口的 `lastest_stable_url` 提供正式版，文件名含三段产品版本。Beta 样本和正式版共用 Bundle ID 和 Team，样本的 `CFBundleShortVersionString` 为 `11.9.13660`，只有 `CFBundleVersion` 的 `12.0.0-beta6` 表明它属于测试轨。扫描器用后者识别剪映的发行轨，正式版规则因此不会匹配这份 Beta 副本。

## Changelog

从 lastest_stable_update_content 提取公告中的版本号与更新条目。

## 一键安装

官网 universal DMG。正式版资产字段独立于测试版和按设备分配的通用字段。

## 夜扫覆盖

VendorProbe、安装包扫描使用 `vendor:com.lemon.lvpro:stable` 和 `install:vendor:com.lemon.lvpro:stable`。日志由 ChangelogRecipeRegistry 枚举。

## 历史与实测

2026-12-07 对官网下载样本做了只读包检查，严格签名通过。分诊时生产检测无应答。

2026-12-07 在 Apple Silicon macOS 27.2（26B123）VM 用签名 Release CLI，官网测试副本从 `11.9.2` 原位升级至 `11.9.3`，`duo install` 返回 `installed` 和 `applied: true`。

升级后生产检测报告已是最新。VM 的独立安装包夜扫对设置接口或 CDN 的重试仍遇 TLS 错误，实际升级使用的官网包通过生产安装校验。

同日在 VM 复测，`curl` 和使用同一 User-Agent 的 `nscurl` 从设置接口取得 HTTP 200。对响应中 `lastest_stable_url` 指向的 11.9.3 DMG 发起三次单字节请求，均收到 HTTP 206。签名 Release CLI 的 `duo check` 仍报 TLS 错误，`duo verify --vendor` 在设置接口请求阶段连续三次得到 `URLError -1200`。CFNetwork 记录底层错误 `-9816`，连接关闭且未收到 TLS 关闭通知，没有 HTTP 响应。

在同一 VM 复现时，宿主机 Surge 将设置接口的 DNS 别名 `lv-api-hl.ulikecam.com.bytedns1.com` 命中 `REJECT-TINYGIF`。添加该别名的精确直连规则后，两次签名 CLI 厂商检测均解析到 11.9.3。指定该别名建连并保留原域名的 TLS 和 HTTP 校验，接口返回 HTTP 200。VM 中原有的本地代理无服务监听，测试期间暂时停用，测试后已恢复原设置。

在宿主机对下载域名及其别名临时指定直连后，签名 CLI 的完整 `verify-install` 下载并验证了 11.9.3 官网 universal DMG（2241.4 MB，Bundle ID `com.lemon.lvpro`，Team ID `X2JNK7LY8J`）。扫描结果为一项通过且无警告，临时下载规则随后撤销。
