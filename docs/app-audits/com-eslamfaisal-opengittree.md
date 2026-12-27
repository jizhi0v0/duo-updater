# Git Tree（GitTree）

## 基本信息

- 观测版本 3.2.1，2026-12-27。磁盘上的应用名为 `Git Tree.app`，`CFBundleName` 为 `GitTree`。
- Bundle ID 为 `com.eslamfaisal.opengittree`，Team ID 为 `CDRX96YDNZ`。
- [官网 Mac 下载](https://gittree.app/api/download/macos)重定向到[公开 GitHub Releases](https://github.com/git-tree-app/gittree/releases) 的通用 DMG。应用自带更新器，启动时可自动检查，用户选择下载和安装。[厂商发布约定](https://github.com/git-tree-app/gittree/blob/main/RELEASING.md)

## 覆盖矩阵

| 渠道 | Sparkle | Homebrew | MAS | GitHub | VendorProbe |
|---|---|---|---|---|---|
| 正式版 | — | 受管副本优先 | — | 3.2.0 检测到 3.2.1 | — |

## 覆盖清单

- 直接下载的 1.x、2.x 和 3.x 正式版使用同一条 GitHub 规则。四份实包的身份和版本见下表。3.2.1 的通用源探测未发现 Sparkle、Electron 或 MyGo 更新源。未见独立 Mac App Store 版，厂商列出的 Microsoft Store 版仅适用于 Windows。
- [官方 Homebrew tap](https://github.com/git-tree-app/homebrew-tap/blob/main/Casks/open-git-tree.rb) 的 `open-git-tree` cask 使用同一份版本化 DMG，标注 `auto_updates true`。受管副本沿用 Homebrew 优先策略，只有用户允许该副本使用其他来源，且 Homebrew 没有更新时，才继续查 GitHub。
- 3.2.1 可执行文件含 `settings.update.channel` 和 `settings.update.autoCheck`。厂商约定用户可选择 Beta，预发布标签为 `vX.Y.Z-beta.N`。公开的 28 个标签与发布均为正式版，尚无可核实的 Beta 包或持久化偏好字段。本规则只提供正式版，未读取应用内的 Beta 选择。出现首个预发布时需重查副本身份、偏好和分轨。
- 四个版本均为 arm64 和 x86_64 通用包，`LSMinimumSystemVersion` 为 13.0，覆盖 Duo 支持的 Apple Silicon、macOS 15 及以上主机。未见按系统版本或芯片分包的 Mac 发行线。

## 更新检测

按[发布列表](https://api.github.com/repos/git-tree-app/gittree/releases?per_page=40)取最高可用正式版本，防止旧分支补丁晚发导致回退。排除草稿和预发布，只接受 `vX.Y.Z` 三段数字标签。资产名须为 `Git-Tree_X.Y.Z_universal.dmg`，下载地址须指向同一仓库、标签和文件。固定名 `Git-Tree-macOS.dmg`、自更新归档 `.app.tar.gz` 和签名文件均不参与选包。

厂商会遍历所有页面并允许固定名后备。Duo 检测查看前 40 条，整页无可用版本才回查 `/releases/latest`。若最高正式版在此范围之外，或发布只剩固定名，Duo 可能漏报。当前全部历史均在一页内。

## 增量更新（delta / binary patch）

| 客户端能力 | 服务端实际下发 | Duo 能否消费 |
|---|---|---|
| 发布文档说明 Mac 优先解开完整的 `.app.tar.gz`，缺失时再用 DMG。3.2.1 二进制未发现 `BinaryDelta` 或 `bspatch` 标记。 | 2026-12-27 查询 `releases?per_page=40`，28 个发布均无 delta、patch 或 diff 资产。 | 未接入增量，使用完整 DMG。 |

## 已停放整包（自更新器下完、还没装的那份）

| 客户端会停放吗 | 本次实际停放了什么 | Duo 能否直接拿来装 |
|---|---|---|
| 厂商说明用户点击后下载、校验并安装，未说明缓存布局或保留期限。 | 厂商未公开可验证的缓存完成标记。 | 未接入 Git Tree 的缓存读取，Duo 独立下载版本化 DMG。 |

## Changelog

结构化读取同一页 GitHub 发布正文。与选包共用标签、资产名和下载地址校验，过滤草稿和预发布，按版本降序排列。保留[3.2.1 的英文和阿拉伯文变更](https://github.com/git-tree-app/gittree/releases/tag/v3.2.1)，略去重复的下载、安装、首次启动和校验说明。`channel-verify` 的最新条目保留两个语言分组。

```text
    changelog pane  recipe changelog:com.eslamfaisal.opengittree:-: 10 entries; newest 3.2.1: 8 items, headings ["What’s new", "ما الجديد"]; first items ["The Linux AppImage starts on newer distr", "Split diff highlights only the lines tha", "On Linux, a file opened in GitTree scrol"]
```

## 一键安装

- 读取人人可手动下载的 GA。GitHub 资产提供 SHA-256 时核对下载摘要，安装时沿用 Bundle ID、代码签名、签名团队和架构检查，并要求包内营销版本与所选标签一致。未发现内嵌应用或独立常驻服务。
- 3.2.1 通用 DMG 共 40,265,315 字节，实测 SHA-256 为 `45c6db63c6186991797a7db99f0c2c1b1b465a2cb440fc1097d5b9e805ec7dc5`，与 GitHub 资产摘要相同。
- `channel-verify` 在 3.2.0 上得到 3.2.1，3.2.1 显示为最新。退出与运行中升级、重启和备份按提交记录在关联 [#2741](https://github.com/jizhi0v0/duo-updater/issues/2741) 的 PR 中。

## 夜扫覆盖

正式版 1.x 至 3.x 共用 `github:git-tree-app/gittree:stable`、`changelog:com.eslamfaisal.opengittree:-` 和 `install:github:git-tree-app/gittree:stable`。`duo verify` 通过版本与日志检查，`duo verify-install --full` 验证了 3.2.1 的安装包。没有单独的 Beta 规则。

## 历史与实测

2026-12-27 读取 v1.3.0 至 v3.2.1 共 28 个发布。每个版本都有同标签的通用 DMG，固定名副本与版本化 DMG 的 GitHub 摘要及大小均相同。按发布时间回看各历史窗口，最高可用正式版最深在第 1 条。官网 Mac 下载返回 302，目标为 [Git-Tree_3.2.1_universal.dmg](https://github.com/git-tree-app/gittree/releases/download/v3.2.1/Git-Tree_3.2.1_universal.dmg)。

[早期发布说明](https://github.com/git-tree-app/gittree/releases/tag/v1.3.0)和 3.2.1 可执行文件仍提到 `eslamfaisal/git-tree`。该仓库与 `eslamfaisal/opengittree` 的 GitHub API 查询均返回 404。当前发布仓库保留了 1.x 的安装包，未发现需要另配旧仓库的副本。

| 实包标签 | CFBundleShortVersionString | CFBundleVersion | Bundle ID | Team ID |
|---|---|---|---|---|
| v1.3.0 | 1.3.0 | 1.3.0 | `com.eslamfaisal.opengittree` | `CDRX96YDNZ` |
| v2.2.8 | 2.2.8 | 2.2.8 | `com.eslamfaisal.opengittree` | `CDRX96YDNZ` |
| v3.2.0 | 3.2.0 | 3.2.0 | `com.eslamfaisal.opengittree` | `CDRX96YDNZ` |
| v3.2.1 | 3.2.1 | 3.2.1 | `com.eslamfaisal.opengittree` | `CDRX96YDNZ` |

四份 DMG 的 SHA-256 均与 GitHub 资产摘要一致。四份实包均通过 `codesign --verify --deep --strict`，`spctl` 均返回 `Notarized Developer ID`，均无 `SUFeedURL`。

## 如何复验

```bash
for version in 1.3.0 2.2.8 3.2.0 3.2.1; do
  image="Git-Tree_${version}_universal.dmg"
  gh release download "v$version" --repo git-tree-app/gittree --pattern "$image"
  .agents/skills/coverage-discovery/scripts/check-bundle.sh "$image"
  swift run --package-path application-test channel-verify "$image" --expect stable
done
.agents/skills/coverage-discovery/scripts/check-bundle.sh --diff Git-Tree_3.2.0_universal.dmg Git-Tree_3.2.1_universal.dmg
duo verify --only com.eslamfaisal.opengittree --github-token-env GH_TOKEN
duo verify-install --full --only com.eslamfaisal.opengittree --github-token-env GH_TOKEN
```
