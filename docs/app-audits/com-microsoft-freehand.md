# Microsoft Freehand

## 发行与覆盖

| 安装来源 | 更新检测 | 一键更新 | 结构化日志 |
|---|---|---|---|
| 桌面版 Preview，Apple Silicon | GitHub Releases，选择有 arm64 DMG 的最高版本 | 用户开启发布摘要验证选项后可用 | GitHub Releases |
| 独立 CLI，官方脚本默认安装 | `uv` 回执识别官方 Git 默认分支，读取该分支的 Python 包版本 | 由 `uv` 按原回执升级 | GitHub Releases 的已发布版本 |
| 独立 CLI，PyPI 的 `freehand-ai` | 现有 uv / pipx 托管检查 | 现有 uv / pipx 升级 | 现有通用逻辑未关联 Preview 日志 |

GitHub 公开的六个桌面 tag 为 `v0.1.0` 到 `v0.1.5`，均为 Preview。Apple Silicon DMG 的应用标识为 `com.microsoft.freehand`，短版本和构建版本均等于 tag 去掉 `v`，最低系统版本为 macOS 13.0。0.1.2 起，`app.asar` 的 `package.json` 声明 `freehandUpdateChannel: "preview"`。0.1.0 和 0.1.1 早于该字段，也是公开 Preview。上游构建脚本定义了 Stable，当前未发布 Stable 桌面包。[官方发布](https://github.com/microsoft/FreeHand/releases) · [桌面更新选择](https://github.com/microsoft/FreeHand/blob/v0.1.5/desktop/updates.js) · [发布构建规则](https://github.com/microsoft/FreeHand/blob/v0.1.5/desktop/scripts/release-updates.js)

独立 CLI 的安装脚本默认用 uv 安装 GitHub 默认分支。Freehand 自带的 `update` 同样交给 uv。Duo 只为该默认 Git 回执读取分支版本。明确指定 tag、分支、提交、分叉或本地源码的安装保留原来源。分支内尚未修改包版本的提交不会产生新版本提示，尚无发布说明时也没有对应的日志条目。[官方安装脚本](https://github.com/microsoft/FreeHand/blob/main/install.sh) · [Freehand CLI 更新实现](https://github.com/microsoft/FreeHand/blob/v0.1.5/src/freehand/cli.py) · [PyPI](https://pypi.org/project/freehand-ai/)

## 一键更新

六个 Apple Silicon DMG 均提供 GitHub SHA-256，并包含通过严格封印校验的 ad-hoc 签名应用。Duo 使用现有的发布摘要验证路径，校验下载摘要、应用标识和版本后原位更新。Preview 自带更新程序在 macOS 提供手动下载，未验证的完整包不会由 Duo 当作已下载更新复用。微软的桌面发行说明记录了 Gatekeeper 限制。[微软的安装说明](https://github.com/microsoft/FreeHand/releases/tag/v0.1.5)

## 夜扫覆盖

桌面版由 `github:microsoft/FreeHand:preview`、`install:github:microsoft/FreeHand:preview` 和 `changelog:com.microsoft.freehand:preview` 枚举。VM 的 `duo verify --only com.microsoft.freehand --samples` 通过检测与日志检查。`duo verify-install --only com.microsoft.freehand --full` 通过首次完整验包，检查了 151,548,612 字节的 0.1.5 arm64 DMG。CLI 的 Git 默认分支依赖安装后 uv 回执，现有桌面验包任务不覆盖该来源。

## 历史与实测

在 Apple Silicon macOS 27.2（26B123）VM 内打开了六个官方 DMG。0.1.5 DMG 的 SHA-256 与 GitHub 的资产摘要一致。官方脚本安装的独立 CLI 报告 `freehand 0.1.5`，uv 回执指向未指定版本的 Git URL。用官方 0.1.4 tag 安装旧版本并恢复这份默认回执后，厂商命令将 CLI 更新到 0.1.5。

同样准备的 CLI 旧副本经 `duo install freehand-ai --yes` 原位升级到 0.1.5。Duo 从 uv 回执识别了安装方式，安装结果为 `applied: true`，重查显示为最新。

签名 Release CLI 在 VM 检测到桌面 0.1.4 → 0.1.5。关闭发布摘要选项时保持 0.1.4，开启后原位替换，并通过严格签名校验。另一次从运行中的 0.1.0 升级也完成了文件替换。`duo restart` 保留了仍有窗口的旧进程，需要退出窗口并重新打开。Gatekeeper 独立评估拒绝供应商的未公证包。
