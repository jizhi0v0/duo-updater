# Seafile Client

## 分发和更新渠道

- 官网 Desktop Syncing Client 的 Mac 下载按钮给出版本化 DMG。旧直装副本保留失效的 Sparkle 地址，官网检测由 VendorProbe 接续，安装前核对签名包内版本。SeaDrive 的产品和包有独立命名。
- Homebrew `seafile-client` 副本继续用 Homebrew 所有权路径。
- 官网当前下载页链接到 Seafile Wiki 的 Sync Client 发布说明。结构化日志保留其中的平台标注。厂商手册另保留较早的历史说明。

[官网下载](https://www.seafile.com/en/download/) · [当前日志](https://plus.seafile.com/wiki/publish/seafile-wiki/ox69/) · [历史日志](https://manual.seafile.com/latest/changelog/client-changelog/)

## 历史与实测

2026-12-03 复核官网 9.0.21 和 9.0.22。两包都是 universal，bundle ID 为 `com.seafile.seafile-client`，Team 为 `55LCTZ5354`，严格签名和 Gatekeeper 公证检查通过。两包的 `/api/client-updates/seafile-client-mac/appcast.xml` 均返回 HTTP 404。

在 Apple Silicon macOS 27.2 VM 用签名 Release CLI 将 9.0.21 原地升至 9.0.22。新版复查为最新，严格签名和 Gatekeeper 公证通过。运行新版后观察到主进程及 FinderSync 扩展注册。VM 未连接实际同步账户。生产日志读取 9.0.22 的五条更新说明。

## 夜扫覆盖

- `vendor:com.seafile.seafile-client:stable` 检查官网 Mac 下载，`install:vendor:com.seafile.seafile-client:stable` 检查同一 DMG。
- `changelog:com.seafile.seafile-client:-` 检查 Sync Client Wiki。

用同一签名 CLI 的 `duo verify --only com.seafile.seafile-client` 和 `duo verify-install --only com.seafile.seafile-client --full` 通过当前源、结构化日志和 9.0.22 DMG 检查。
