# Apifox

## 覆盖矩阵

| 副本 | 版本检测及安装候选 | 结构化日志 |
| --- | --- | --- |
| 官网正式版 | 包内 URL 的 `latest-mac.yml` | 正式版标题 |
| 官网 Alpha | 包内 URL 的 `alpha-mac.yml` | Alpha 标题 |

两轨共用 `cn.apifox.app` 和 Team `4RSTJKUL57`。包内 `app-update.yml` 的 `channel: alpha` 使日志与已在运行的 Electron 选轨一致。包内 feed URL 含当前版本和架构，由通用 Electron 路径读取。 [正式版](https://docs.apifox.com/download) · [Alpha](https://docs.apifox.com/download-alpha) · [官网日志](https://docs.apifox.com/changelog)

## 夜扫覆盖

`install:electron:cn.apifox.app:stable` 和 `install:electron:cn.apifox.app:alpha` 使用已验证的公开版本化基址。两份日志由 `changelog:cn.apifox.app:stable` 和 `changelog:cn.apifox.app:alpha` 验证。

## 历史与实测

2026-12-08，Apple Silicon 正式 2.8.55 和 Alpha 2.8.57-alpha.1 分别命中各自清单。正式 2.8.54 基址返回 2.8.55。官网手动下载包是 ZIP 包 DMG，Electron 更新 ZIP 直接包含 app。两轨清单都给出 `http://file-assets.apifox.com`，同一 CDN 路径实测支持 HTTPS。Duo 只对 Apifox 的该 CDN 地址使用 HTTPS，继续核对清单的 SHA-512。

签名版 Duo CLI 在 VM 中将正式版 2.8.54 原位升级到 2.8.55，复查显示已是最新。正式和 Alpha 的更新 ZIP 均通过 `verify-install --full`。
