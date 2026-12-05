# Nagram Desktop（Qt）

## 覆盖清单

| 副本 | 本地证据 | 更新路径 |
| --- | --- | --- |
| Qt Stable | `xyz.nextalone.nagram.desktop`、四段数字版本。旧包名为 `Nagram.app`，新包名为 `Nagram Desktop.app` | 走 Qt 仓库的最新正式版；缺 macOS 包时从正式版列表选择 |
| Qt Beta | 同一 bundle ID，plist 里的版本省略 `-beta` | 默认数据目录的 `tdata/devversion` 优先。未写偏好时用已装版本对应的 GitHub 标签及 Mac 资产判定。Beta 接收更新的 Beta 或 Stable |
| Qt 早期预发布 | `v7.2.10-pre.1` 的 bundle ID 相同，版本写作 `7.2.10` | 原始测试标签不进入当前候选集。偏好缺失时检测正式版 |
| Qt CI | 上游 CI 更新为 `td-update-…-canary-…`，用户可在应用内启用 | 默认目录 `tdata/ciupdates` 为 `1` 时识别 CI 轨，由原生更新器继续处理这类签名更新包 |
| Swift 原生版 | 独立 [Swift 规则](xyz-nextalone-nagram.md)，两个不同的 bundle ID | 分别走 Nagram-macOS 发布仓库 |

## 更新检测和发布说明

- 官方 [Nagram-Qt Releases](https://github.com/NextAlone/Nagram-Qt/releases) 的 `v<版本>` / `v<版本>-beta` 标签。候选需带相同标签下的 `Nagram-<版本>[-beta]-macos.zip`，以四段数值排序。`v7.4.6.3-beta` 没有 macOS 包，`ci` 和 `updates` 是内置更新渠道的资产标签。
- 两轨保留通用 GitHub Markdown 结构化发布说明，历史排除无适用 Mac 归档的标签。
- Qt 使用 [独立的内置更新源](https://github.com/NextAlone/Nagram-Qt/blob/main/Telegram/SourceFiles/nagram/core/updates.cpp)，按 Stable / Beta 或 CI 路径取签名的 `td-update-` 包。DuoUpdater 使用同仓库发布的完整 ZIP。默认数据目录为 `~/Library/Application Support/Nagram Desktop/tdata`；偏好读取失败时暂停发布轨更新。通过 `-workdir` 自定的数据目录以及只由 CI 构建标志决定的更新轨由应用自身处理，DuoUpdater 的偏好判断只读默认目录。

## 一键安装

- Swift 和 Qt 的安装身份以 bundle ID 为准。Qt 改过应用文件名，早期与当前的 GitHub 包使用相同 ID 和独立数据目录。
- 公开 Qt ZIP 内是 universal bundle，最低 macOS 10.13。真实包是 ad-hoc 签名且无 Team ID，严格深度签名校验通过。GitHub API 对两个轨的 ZIP 都提供 SHA-256。
- 沿用 DuoUpdater 用户开启的摘要更新方式。安装核对 ZIP 摘要、应用签名、bundle ID 和营销版本；设置关闭时走发布页。厂商的 CI 更新文件使用原生更新器的签名元数据和打包格式，没有对应公开完整 ZIP。

## 夜扫覆盖

- `duo verify --github --only xyz.nextalone.nagram.desktop` 检查 `github:NextAlone/Nagram-Qt:stable` 和 `github:NextAlone/Nagram-Qt:beta`。
- `duo verify-install --only xyz.nextalone.nagram.desktop` 检查两轨完整包的摘要与安装身份。

## 历史与实测

- 2026-12-05 Apple Silicon macOS 27.2 (26B123) VM：检查公开的 `7.2.10-pre.1`、`7.3.5.2`、`7.4.4.1`、`7.4.6.1`、`7.4.6.2-beta` 与 `7.4.7.1-beta`。六个 ZIP 均为同一 Qt bundle ID、ad-hoc 签名，`codesign --verify --deep --strict` 通过。所选 Stable `7.4.6.1` 和 Beta `7.4.7.1` ZIP 的 SHA-256 与对应 GitHub 资产记录一致。
