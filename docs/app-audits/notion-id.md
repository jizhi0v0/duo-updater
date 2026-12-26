# Notion

## 基本信息
- Bundle ID: `notion.id`
- Team ID: `LBQJ96FQ8D`
- 观测版本: 7.31.3（universal，`x86_64 arm64`）
- 自更新机制: Electron + electron-updater（`Contents/Resources/app-update.yml`，`channel: latest`）

## 覆盖矩阵

> ✓ = 已接入  ○ = 可接入(未实现)  ✗ = 已调查不可行  — = 不适用

|              | Sparkle | Homebrew | MAS | GitHub | VendorProbe | Electron |
|--------------|---------|----------|-----|--------|-------------|----------|
| **stable**   | —       | ✗(auto)  | —   | —      | ✓           | ✗(见下)   |

当前生效源（`UpdateChecker` 优先链中第一个应答的）: **VendorProbe**

## 三个产物，版本互不同步 —— 这是这份审计的重点

Notion 同时维护三条互不同步的发布面。三者都真实、都由 Notion 自己发布，但它们**不是同一条轨的不同架构**：

| 面 | 端点 | 产物 | 谁在读 |
|---|---|---|---|
| 官网下载 | `www.notion.so/desktop/mac/download` 307 | `Notion-<ver>-universal.dmg` | **我们的 VendorProbe 配方** |
| 默认 manifest | `desktop-release.notion-static.com/latest-mac.yml` | `Notion-<ver>.zip` —— **纯 x86_64** | `channel: latest` 的构建 |
| arm64 轨 | `desktop-release.notion-static.com/arm64-mac.yml` | `Notion-arm64-<ver>.zip` | **`channel: arm64` 的构建** |

2026-09-01 实测的一次错开（四天、一个 minor）：

```
latest-mac.yml   version: 7.31.3   path: Notion-7.31.3.zip         releaseDate 2026-08-27T01:59:39Z
arm64-mac.yml    version: 7.32.0   path: Notion-arm64-7.32.0.zip   releaseDate 2026-08-31T20:30:08Z
官网 307         →  Notion-7.31.3-universal.dmg
```

### `arm64-mac.yml` 是另一条轨，不是另一个架构

两条硬证据：

1. **electron-updater 在 macOS 上不按架构选 manifest。** `Provider.getChannelFilePrefix()` 只对 linux 追加 `-${arch}`（且仅当 arch ≠ x64）；对 darwin 返回 `-mac`。架构选择发生在 manifest **内部**——`MacUpdater.ts` 判断 `process.arch === "arm64"` 后从 `files:` 列表里挑 arm64 条目。所以 `arm64-mac.yml` 不是标准路径，只有 `app-update.yml` 写着 `channel: arm64` 的构建会读它。
   - <https://github.com/electron-userland/electron-builder/blob/master/packages/electron-updater/src/providers/Provider.ts>
   - <https://github.com/electron-userland/electron-builder/blob/master/packages/electron-updater/src/MacUpdater.ts>

2. **arm64 包自己就换轨。** 下载 `Notion-arm64-7.32.0.zip` 解开读它自带的配置：

   ```
   Notion-arm64-7.32.0.zip → Contents/Resources/app-update.yml
     channel: arm64
   ```

   而 universal 构建带的是 `channel: latest`。装上 arm64 包会把用户从 `latest` **单向搬到** `arm64` 轨，此后 Notion 自己的更新器也回不去。

**结论：不要让 `ElectronManifestSource` 接管 Notion。** 走 `latest-mac.yml` 会拿到纯 x64 包（本仓库 arm64-only，装上就是架构降级）；走 `arm64-mac.yml` 会换轨。官网那条 universal dmg 才是用户所在轨该装的东西，而那正是 VendorProbe 配方读的。

## 更新检测
- 源: VendorProbe
- 端点: `https://www.notion.so/desktop/mac/download`，`mode: .redirectFilename`，`followRedirects: false`
- 为什么不跟随: 跳转目标就是 ~200 MB 的 dmg，跟随会让 CDN 直接把包发过来。读 307 的 `Location` 即可。
- 为什么用 `.so` 而不是 `.com`: `.com/desktop/mac/download` 会先绕一跳 `app.notion.com`。
- 版本方案: `Notion-([0-9]+\.[0-9]+\.[0-9]+)-` 从 `Location` 文件名取，marketing 版本，与 bundle 的 `CFBundleShortVersionString` 同构。

## Changelog
- 来源: What's New (Mac & Windows) 页，`ChangelogRecipe(notion.id)` 渲染原生条目
- `VendorProbe.changelogURL` 指同页作 WebView 兜底
- 注意: **不要**指向 `www.notion.com/releases` —— 那是产品公告 feed，「版本」是文章标题、不带 build 号，与安装版对不上
- 页面会比构建慢：2026-09-11 实测页上最新是 v7.32.0（Released 2026-08-31；页面块最后编辑于
  2026-09-01 01:22 UTC，即太平洋时间 08-31 当天），
  而官网 307 已经是 `Notion-7.33.0-universal.dmg`。解码没错，是 Notion 还没写 7.33.0 的说明，
  所以 recipe 带 `acknowledgedStaleEntry: "7.32.0"`（#493）。它只认这一个版本：页面一动
  （出 7.33.0，或 pattern 滑到更旧的条目），`duo verify` 的落后检查就恢复。

## 一键安装
- 状态: 支持
- 格式: dmg（官网 307 HEAD-follow 到 `Notion-<ver>-universal.dmg`）
- 门: VendorInstaller 强制同 Team `LBQJ96FQ8D` + 签名 + bundle id + 架构
- 说明: 装在 Notion 自己的 Squirrel 更新器之上；`defersToSelfUpdater` 在「运行中 + 延后」策略下会让路

## 已知问题
- 无阻塞项。脆弱点是官网那条 307：Notion 改下载页路由或改文件名前缀，`versionPattern` 就会失配 → 退化成 unknown（不会造假版本）。

## 如何复验

```sh
duo verify --only notion.id --samples

# 三条面各自现在给什么（不跟随重定向，避免拉下 200 MB）
python3 - <<'PY'
import urllib.request
class NR(urllib.request.HTTPRedirectHandler):
    def redirect_request(self,*a,**k): return None
try:
    urllib.request.build_opener(NR).open("https://www.notion.so/desktop/mac/download")
except urllib.error.HTTPError as e:
    print("官网 307 →", e.headers.get("Location"))
for f in ("latest-mac.yml","arm64-mac.yml"):
    b=urllib.request.urlopen("https://desktop-release.notion-static.com/"+f).read().decode()
    print(f, [l for l in b.splitlines() if l.startswith(("version","path","releaseDate"))])
PY
```

要复核「arm64 是另一条轨」这条结论，把 `Notion-arm64-<ver>.zip` 下下来读 `Contents/Resources/app-update.yml` 的 `channel:` 字段即可。

## 历史与实测

2026-12-21，桌面版 loadPageChunk 首条标题为 v7.46.0（11 月 30 日），响应未含 7.48.0，官方下载已到 7.48.0。仅确认 7.46.0 这一条日志滞后。

从 recipe 注释迁出（2026-09-14）。正文逐字，只去掉了行首 `// `；每组标明出处。

### Recipes/notion-id.swift — VendorProbe（读 307 的 `Location`）

转引自 recipe 注释，未复测。整段原文；代码里只把「a ~203 MB dmg」换成了「the full dmg」。原句没写日期，引入它的提交是 `599e8dde`（2026-06-04）。

Notion desktop — public "latest" download redirect. www.notion.so/
desktop/mac/download 307s straight to the versioned installer
(…/Notion-<ver>-universal.dmg); the version is in that `Location`
filename. It redirects on BOTH HEAD and GET, but the target is a
~203 MB dmg, so don't follow — read the small 307 Location. Use the
`.so` host: it's a single hop, whereas `.com/desktop/mac/download`
bounces through app.notion.com first. ChangelogRecipe(notion.id) renders
notes. One-click: the very same `/desktop/mac/download` 307 IS the
installer link — the install spec HEAD-follows it to the versioned
universal dmg and swaps in place (on top of Notion's own self-updater).

### Recipes/notion-id.swift — ChangelogRecipe（页面是空壳，数据走 `loadPageChunk`）

转引自 recipe 注释，未复测。整段原文；代码里只去掉了「19 KB」。原句没写日期，引入它的提交是 `5bae327d`（2026-08-22）。

The rendered HTML is a 19 KB empty Next.js shell — zero content. The real
notes come from Notion's own internal, unauthenticated page-rendering API,
which only answers a POST:
```
  POST https://notion.notion.site/api/v3/loadPageChunk
  {"pageId":"5936dabc-8dd6-4978-9578-6c91b9d6f12a","limit":50,
   "cursor":{"stack":[]},"chunkNumber":0,"verticalColumns":false}
```
(`source` below is set to that API URL directly — there is nothing
useful to fetch at the human-facing page URL itself.) See
`StructuredChangelogDecoder.decodeNotionPageChunk` for the response shape
(`recordMap.block`, double-`value` wrapping, and the page block's
`content` array as the true reading order) and how the header/text/
bulleted_list blocks are grouped into releases.

### Recipes/notion-id.swift — ChangelogRecipe（2026-08-22 的现场核对）

转引自 recipe 注释，未复测。整段原文；代码里留下的是结论（标题是带 `v` 的版本、新到旧、是真实的桌面构建而不是产品公告标题，verified live 2026-08-22），当天读到的版本顺序搬到这里，版本号标成了示例。

Verified live 2026-08-22: the header text is "v7.31.0" (`v` stripped so
the rail label reads "7.31.0", matching the installed build the vendor
probe's `.redirectFilename` reports) and the release order runs
v7.31.0 → v7.29.0 → v7.28.0 → … — newest first, real desktop builds, not
the product-announcement post titles the old recipe surfaced.

### Recipes/notion-id.swift — ChangelogRecipe（`acknowledgedStaleEntry`）

转引自 recipe 注释，未复测。整段原文；代码里留下的是结论和日期（2026-09-11 读到的页面最新标题落后于下载重定向给的版本，是厂商没写说明），两个版本号与页面块的编辑时间搬到这里；被确认的版本就是紧挨着的 `acknowledgedStaleEntry` 的值。

`acknowledgedStaleEntry` (#493): read live 2026-09-11, the page's newest
header is still v7.32.0 ("Released" 2026-08-31; the page block was last
edited 2026-09-01 01:22 UTC), while `www.notion.so/desktop/mac/download` already
307s to `Notion-7.33.0-universal.dmg`. The decoder reads the page
correctly — Notion has not written the 7.33.0 notes — so the sweep's
"a whole release behind" is the vendor's lag, not ours. Named rather than
switched off: once the page moves, to 7.33.0 or anywhere else, the check
runs again.
