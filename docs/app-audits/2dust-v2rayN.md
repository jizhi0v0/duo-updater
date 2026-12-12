# v2rayN

## 更新检测与渠道

[官方 GitHub 发布](https://github.com/2dust/v2rayN/releases) 同时发布正式版和预发布版。macOS 直装 DMG 使用 `2dust.v2rayN`。两轨都使用没有前缀的三段数字，无法单凭版本格式区分。优先采用用户在「检查更新」中对 GUI 的选择，未保存选择时才按安装版本的同名发布记录和 prerelease 字段判轨。发布记录也无法证明轨道时保留正式版检测。

[7.25.6](https://github.com/2dust/v2rayN/blob/7.25.6/package-osx.sh#L16) 与 [8.0.4](https://github.com/2dust/v2rayN/blob/8.0.4/scripts/package-osx.sh#L16) 的 Mac 打包脚本都放置 NotStoreConfigHere.txt。[AppManager](https://github.com/2dust/v2rayN/blob/7.25.6/v2rayN/ServiceLib/Manager/AppManager.cs#L63-L71) 和 [Utils](https://github.com/2dust/v2rayN/blob/7.25.6/v2rayN/ServiceLib/Common/Utils.cs#L1177-L1220) 因此选用 [.NET 10 在 macOS 的 Application Support](https://github.com/dotnet/runtime/blob/v10.0.0/src/libraries/System.Private.CoreLib/src/System/Environment.GetFolderPathCore.Unix.cs) 目录。官方 DMG 使用 `~/Library/Application Support/v2rayN/guiConfigs/guiNConfig.json`。

- [上游保存的预发布列表](https://github.com/2dust/v2rayN/blob/7.25.6/v2rayN/ServiceLib/ViewModels/CheckUpdateViewModel.cs#L115-L128) 是 `CheckUpdateItem.CheckPreReleaseCoreTypes`。仅精确包含 `v2rayN` 时跟随预览，空数组或仅有 Xray 等核心时跟随正式版。SelectedCoreTypes 是要检查哪些项目，不能据此选轨。
- [7.20.0 的更新器](https://github.com/2dust/v2rayN/blob/7.20.0/v2rayN/ServiceLib/ViewModels/CheckUpdateViewModel.cs#L105-L116) 使用旧版布尔值 `CheckUpdateItem.CheckPreReleaseUpdate`。新列表缺失或为 null 时读取此值，false 指向正式版，true 指向预览。两种偏好均缺失时才按已装版本判轨。
- 文件无法读取或格式错误时不猜测。配置与 [guiNDB.db](https://github.com/2dust/v2rayN/blob/7.25.6/v2rayN/ServiceLib/Helper/SqliteHelper.cs#L12-L16) 位于同一目录，不递归监听数据库写入，在扫描或应用启动、退出时复查。未验证自行封装的便携副本。
- 正式版先查 latest。若缺本机架构的 DMG，在回退列表中按版本号从高到低选择可用的正式版，避免把列表靠前的旧分支维护版误判为最新版。预览版取可用的最高版本，也可跟进后续正式版。两轨均要求目标架构的 DMG，Apple Silicon 对应 `v2rayN-macos-arm64.dmg`。例如 [7.25.3](https://github.com/2dust/v2rayN/releases/tag/7.25.3) 只有 Windows 和 Linux 资产，跳过该版。手动下载指向所选版本的发布页。

## 历史与实测

2026-12-12 Apple Silicon macOS 27.2 VM 核对 [7.25.4](https://github.com/2dust/v2rayN/releases/tag/7.25.4)、[7.25.6](https://github.com/2dust/v2rayN/releases/tag/7.25.6) 和 [8.0.4](https://github.com/2dust/v2rayN/releases/tag/8.0.4) 的 arm64 DMG。三份均没有 CFBundleVersion，最低系统为 13.6。接入前均无更新来源。channel-verify 对 7.25.4 提示 7.25.6，7.25.6 已是最新，8.0.4 使用 beta 历史并显示最新。未启动应用。

同一 VM 另验证显式偏好。已装 7.25.6 时为 GUI 开启预发布检查，检测转到 beta 并提示 8.0.4。已装 8.0.4 时关闭预发布检查，查询正式版得到 7.25.6，未建议降级。旧版布尔值和回退列表中维护版本排在前面的情形由单测覆盖。

## Changelog

按发布记录区分正式与预览。独立日志页仍展示对应轨道的上游发布说明，可能包含其他平台专属发布。供版本检测使用的时间线仅列具有匹配 DMG 的版本。VM 实测正式历史 15 个版本，7.25.6 有 11 条。预览历史包含转正版本，共 40 版，8.0.4 有 18 条。

## 安装

仅检测并链接到官方发行页。三个 DMG 的 SHA-256 都与 GitHub 发布值相同，但内部应用均没有 Team ID，严格验签时报签名要求的资源缺失，不能启用一键安装。另在 VM 核验 7.25.6、8.0.4 的 arm64 ZIP 及 8.0.4 AOT ZIP，均符合发布摘要。解压后为程序目录，均不含 .app，无法用于替换应用。

## 夜扫覆盖

版本检查为 `github:2dust/v2rayN:stable` 和 `github:2dust/v2rayN:beta`。日志为 `changelog:2dust.v2rayN:stable` 和 `changelog:2dust.v2rayN:beta`。无自动安装目标。
