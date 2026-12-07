# 网易云音乐（NetEase Cloud Music）

| 副本 | 检测 | 一键升级 | 更新日志 |
|---|---|---|---|
| 官网正式版 `com.netease.163music` | 官方 Mac 下载 API 提供 Apple Silicon 正式版。按构建号比较，显示产品版本 | 同一响应提供版本化 arm64 DMG。沿用安装链的 bundle ID、Team 和架构校验 | 厂商 appcast 中的历史日志，当前官网版本的日志有缺口 |
| 官网旧版，同 Bundle ID | 使用同一官网正式版源。同一签名 Team 的 1.x 与 2.x Intel 包、2.x 与 3.x 通用包均有实物证据 | 旧包与新包使用同一签名 Team，Apple Silicon 主机选择原厂 arm64 DMG | 同一历史日志 |
| Mac App Store，同 Bundle ID | 由商店来源按安装来源处理 | 由商店管理 | 商店自身日志 |
| Homebrew 托管 | 由现有 Homebrew 来源及其托管策略处理 | 由现有 Homebrew 托管路径决定 | 官网历史日志可用 |

[官网下载](https://music.163.com/download) · [正式版 ARM64 端点](https://music.163.com/api/mac/package/download/latest?arch=arm64&productName=music) · [Mac App Store](https://apps.apple.com/cn/app/id944848654) · [Homebrew cask](https://formulae.brew.sh/cask/neteasemusic)

## 夜扫覆盖

- `vendor:com.netease.163music:stable` 使用官网 Apple Silicon 正式版 JSON，取其 `buildVer` 比较、`appVer` 展示。
- `install:vendor:com.netease.163music:stable` 检查同一响应提供的官网正式版 DMG 的内容和签名身份。
- `changelog:com.netease.163music:stable` 检查厂商 appcast 的逐版条目。已知历史覆盖上限为 3.1.8，精确登记这个版本可以保留对后续变动的检测。

上述条目由现有 VendorProbe 和 Changelog 注册表自动枚举。原包检查已完成，签名 CLI 的两条夜扫验证和原地升级由同批 VM 验收记录提供。

## 历史与实测

2026-12-07 挂载六个厂商包，主程序 Bundle ID 均为 `com.netease.163music`，签名 Team 均为 `43B53CMF9D`。全部通过严格签名并获 Gatekeeper 接受，1.5.8 的来源为 Developer ID，其余样本为 Notarized Developer ID。

| 官网样本 | 产品版本 | 构建号 | 架构 |
|---|---|---|---|
| [旧版 DMG](https://d1.music.126.net/dmusic/NeteaseMusic_1.5.8_604_web.dmg) | 1.5.8 | 604 | x86_64 |
| [旧版 DMG](https://d1.music.126.net/dmusic/NeteaseMusic2.3.3_840_web.dmg) | 2.3.3 | 840 | x86_64 |
| [旧版 DMG](https://d1.music.126.net/dmusic/NeteaseMusic_2.3.21_1077_web.dmg) | 2.3.21 | 1077 | universal |
| [旧版 DMG](https://d3.music.126.net/c06c32a8-abe2-4cc9-8b2e-4c1d30ec117c.dmg) | 3.1.8 | 3330 | universal |
| [本轮正式版 DMG](https://d1.music.126.net/dmusic/NeteaseCloudMusic_Music_official_3.1.14.3459_arm64.dmg) | 3.1.14 | 3459 | arm64 |
| [同版 Intel DMG](https://d1.music.126.net/dmusic/NeteaseCloudMusic_Music_official_3.1.14.3459_x86_64.dmg) | 3.1.14 | 3459 | x86_64 |

两个架构的官网下载接口均返回同一产品版本和构建号。官网 API 给出公开下载的正式版安装包。旧 appcast 的多次 2.3.5 构建均使用相同产品版本号，构建号依次为 850、852、856，因此按构建号识别更新。新包包含 Sparkle 和 `SUPublicDSAKeyFile`，Info.plist 无 `SUFeedURL`。官网 DMG 是可直接复制的 App，登录项 `com.netease.163music.loginItemHelper` 随包位于 `Contents/Library/LoginItems`。本轮分析覆盖完整 DMG，增量包和运行中登录项的换包行为仍待验证。

公开 [厂商 appcast](https://music.163.com/api/mac/appcast.xml) 最新条目对应正式版 3.1.8，这个包与官网下载 API 的当前 3.1.14 处于同一官网产品线。查询官方 Mac 商店条目得到版本 3.1.12，也晚于 appcast 且早于官网当前正式版。结构化历史使用厂商正式版 appcast 原文和各条目的发布日，不补写缺失的 3.1.14 日志。

使用生产链 `channel-verify --expect stable` 对五个官网 DMG 复核。1.5.8、2.3.3、2.3.21 和 3.1.8 均经 Vendor 检出 3.1.14，3.1.14 显示已是最新版，五个样本均返回同一官网 arm64 DMG。结构化面板载入 32 条版本记录，展示 3.1.8 的一条厂商说明。

2026-12-07 在 Apple Silicon macOS 27.2（26B123）VM 用签名 Release CLI，官网测试副本从 `3.1.8` 原位升级至 `3.1.14`，`duo install` 返回 `installed` 和 `applied: true`。
