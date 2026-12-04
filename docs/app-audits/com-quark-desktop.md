# 夸克浏览器（Quark）

## 覆盖矩阵

| macOS 副本 | 更新检测 | 一键更新 | 结构化更新日志 |
| --- | --- | --- | --- |
| 官网 stable，`com.quark.desktop`，`updatech=stable` | VendorProbe | 通过现有 Vendor DMG 安装路径 | 无 |
| 同 bundle ID，`updatech` 缺失或为其他值 | 轨道无法确认，无匹配规则 | 无 | 无 |

厂商另有 x64 包。DuoUpdater 支持的主机使用 arm64 规则。夸克网盘和浏览器在线安装器各有独立 bundle ID。公开 Homebrew cask 列表中的 `quarkclouddrive` 对应夸克网盘。

## 更新检测与安装

- [官网默认 Mac 下载](https://download.quark.cn/download/quarkmac?platform=mac&ch=pcquark@store_guanwang_zx) 提供在线安装器。其二进制内的 [Apple Silicon 完整包备用入口](https://download.quark.cn/download/quarkmac?platform=mac&ch=pcquark@app_downloader_fail_arm64) 用于 VendorProbe。
- `.redirectFilename` 从同一个 302 的 `Location` 读取四段版本及 arm64 完整包 URL。规则只接受浏览器的 CDN 路径及完整包文件名。该入口读取公开分发的正式版，未核实厂商自更新器给特定机器分配的构建。
- `ChannelBinding` 从已装 bundle 的 `Info.plist` 读 `updatech`。只有 `stable` 匹配此规则。未确认当前公开测试轨道及早期内测包的身份和更新源。
- 使用现有 DMG 解包、签名、安装身份和架构检查，并核对签名包的短版本与报价一致。

## Changelog

[官网日志](https://www.quark.cn/documents/quark-updates/release-notes) 使用三段版本。本次所见最新条目为 `7.2.2`，未找到与当前 macOS 四段构建匹配的日志。

## 夜扫覆盖

VendorProbe 注册表自动提供 `vendor:com.quark.desktop:stable`。同一规则带完整 DMG 安装 spec，由 `duo verify` 和 `duo verify-install` 分别检查版本入口和安装包。缺少可确认 stable 标记的副本无法使用此规则。

## 历史与实测

2026-12-04，Apple Silicon macOS VM 上，官网默认入口返回 4,302,723 字节的 DMG，只有 `com.quark.macinstaller`，自报 `1.0.8 (1)`。安装器携带的 arm64 备用入口返回 `QuarkMac_V7.5.5.1078_mac_pf30004_(zh-cn)_abiarm64_(Build3317042).dmg`，最终 GET 200，共 440,013,498 字节。包内 `Quark.app` 报 `7.5.5.1078 (5.1078)`、`updatech=stable`、最低 macOS 10.13，主程序为 arm64。Intel 备用入口同版本，重定向到 `abix64`。

完整包带 `Quark.app` 和 Omaha v4 使用的 `.install` 脚本。签名 Team ID 为 `6TFXDT6MK5`，Gatekeeper 返回 `accepted / Notarized Developer ID`。对普通 `ditto` 暂存副本执行 `codesign --verify --deep --strict` 时发现 `qradar.framework` 有 Finder 元数据，移除临时副本的 `com.apple.FinderInfo` 后命令通过。
