# 夸克网盘（Quark Cloud Drive）

2026-12-01 调研。官网新版的正式 bundle ID 为 `com.quark.clouddrive.desktop`。

## 覆盖矩阵

| macOS 副本 | 更新检测 | 一键安装 | 结构化更新日志 |
| --- | --- | --- | --- |
| Homebrew 管理的新版 | `HomebrewCaskSource` 读取 `quarkclouddrive` | #877 修复后路由给 `brew upgrade`，由 Brew 运行厂商在线安装器。已有路由回归测试 | 无 |
| 官网直装新版 stable | VendorProbe 读取完整包重定向 | 使用现有 Vendor DMG 安装路径 | 无 |
| 旧 Electron 版 | 声明的 manifest 跳回官网，通用 Electron 源无法从该地址取得版本 | 待确认厂商迁移流程 | 无 |

## 更新检测

- [广告分发配置](https://pan.quark.cn/api/desktop_buwang_config) 列出 `entry`、`ch` 和下载入口。实测 `pckk@baidu_sem_pinzhuan` 跳到 `7.2.2.806` 在线安装器。
- [官网客户端配置](https://pan.quark.cn/api/client_version) 的 `data.origin_macDmgForArmUrl` 给出 `7.5.5.832` 的 `releasemini`。[Homebrew cask](https://github.com/Homebrew/homebrew-cask/blob/HEAD/Casks/q/quarkclouddrive.rb) 用该字段做 livecheck。约 4.2 MiB 的 DMG 只有 `com.quark.clouddrive.macinstaller`，自报 `1.0.1 (1)`。同一份 JSON 的 `data.version` 只有三段 `7.5.5`，还混有旧版和其他分发渠道的数据。
- 安装器二进制带有 [Apple Silicon 下载失败备用入口](https://download.quark.cn/download/quarkclouddrivemac?platform=mac&ch=pckk@app_downloader_fail_arm64)。HEAD 返回 302，完整文件名为 `QuarkCloudDriveMac_V7.5.5.832_mac_pf30003_(zh-cn)_abiarm64_(Build3312174).dmg`。最终 GET 返回 200，共 348,587,612 字节。包内 `CFBundleShortVersionString` 为 `7.5.5.832`，`CFBundleVersion` 为 `5.832`，`updatech` 为 `stable`，最低系统为 macOS 10.13，主程序为 arm64。Intel 备用入口单独跳到 `abix64`。Apple Silicon 入口覆盖 DuoUpdater 支持的主机。
- 新版官网副本使用 `VendorProbeRecipe` 的 `.redirectFilename`。从同一个 302 的 `Location` 提取四段版本和 arm64 完整包 URL。安装时核对签名包的短版本与报价一致。`HomebrewCaskSource` 对已识别 Brew 副本有优先权。
- 截图中的 Quark 浏览器属于独立产品。它的 [Apple Silicon 备用入口](https://download.quark.cn/download/quarkmac?platform=mac&ch=pcquark@app_downloader_fail_arm64) 同样提供完整 DMG，已挂载核对 `com.quark.desktop`、`7.5.5.1078 (5.1078)`、`updatech=stable` 和 arm64。

## 一键安装

完整网盘 DMG 含正式 `QuarkCloudDrive.app` 和供 Omaha 更新调用的 `.install`，没有 `.pkg`。脚本通过版本目录和 `Current` 链接更新应用。DuoUpdater 复用 `ArchiveExtractor`、`VendorInstaller` 和现有替换及重启路径。

普通 `ditto` 解包会保留厂商 DMG 中的 `com.apple.FinderInfo`，`codesign --verify --deep --strict` 因嵌套 framework 的这些属性失败。只读挂载共发现 1,521 条相同的值，位置字段为 `(-1, -1)`，其余字段为零。对临时副本只移除 `com.apple.FinderInfo` 后，命令行严格深度验签通过，`spctl` 返回 `accepted / Notarized Developer ID`，签名 Team ID 为 `6TFXDT6MK5`。DuoUpdater 的安装验签走现有 Security.framework 路径，实际安装结果见 [PR 的 VM 验证记录](https://github.com/jizhi0v0/duo-updater/pull/2282)。

## 旧版范围

官网 `/api/client_version` 中 `pckk@information_ch` 的 arm64 ZIP 实测含 `com.alibaba.quark.clouddrive`，短版本 `3.24.0`，Team ID 为 `ZQTE7CLYL9`。其 `app-update.yml` 指向 `https://pan.quark.cn/update`，按 Electron 通用源规则请求 `latest-mac.yml`（带 `noCache`）跳到官网 HTML。新版同时改变 bundle ID 和签名 Team。旧版到新版的登录、同步配置及数据迁移待确认。同一新版 ID 的其他 release track 未验证。

## Changelog

[客户端配置](https://pan.quark.cn/api/client_version) 的顶层 `changelog` 实测是 TV 播放器宣传文案。`packages` 中的 `releaseNotes` 属于对应的旧包或其他平台。当前未确认新版 macOS 的逐版本日志来源。

## 夜扫覆盖

新版随 VendorProbe registry 进入版本与完整包夜扫。旧版通用 Electron feed 跳回 HTML，缺少可枚举的有效 manifest。

## 历史与实测

2026-12-01，arm64 网盘 DMG 下载与挂载结果见上文。官网客户端配置中的 `pcquark@drive_update` 还给出 arm64 旧正式包 `6.5.1.714`，实测 bundle ID 与新版相同，Team ID 同为 `6TFXDT6MK5`，`updatech=stable`。

## 如何复验

```sh
url='https://download.quark.cn/download/quarkclouddrivemac?platform=mac&ch=pckk@app_downloader_fail_arm64'
curl -fsSIL "$url"
curl -fsSL -o QuarkCloudDrive.dmg "$url"
```

只读挂载后读 `QuarkCloudDrive.app/Contents/Info.plist`。用普通 `ditto` 复制正式 app 到临时目录，运行 `codesign --verify --deep --strict`。在该临时副本上用 `xattr -dr com.apple.FinderInfo` 清理 Finder 元数据后重复严格验签，并运行 `spctl --assess --type execute --verbose=4`。
