# 即时设计

> 2026-12-12 · P+B · 官网正式版与 Beta

## 分发与副本

[官方下载页](https://js.design/download)分别列出 M1 及以上与 Intel 两组下载。五份官方 DMG 的 `即时设计.app` 都是 `js.design`，Team `JBUQCCEHSK`，严格签名和公证通过。版本和构建号相同。官网菜单标注 Beta 2.0.0，实际包为 2.0.2。

| 发行轨道 | 真包短版本 | 最低系统 | 架构 |
| --- | --- | --- | --- |
| 正式版 | 1.0.7 | 10.11 | arm64、x86_64 两份 |
| Beta | 2.0.2 | 10.15 | arm64、x86_64 两份及清单中的 Universal |

另有私有部署版本的下载代码，对应的两个 M1 链接均返回 404，无法确认其标识及签名。更新规则要求识别公开服务的地址，其他地址不推断为正式版。

## 更新检测与日志

- 两轨的 `app-update.yml` 均声明 `img.js.design/assets/download/`，版本号均无 Beta 后缀。实际运行时 `app.asar` 的 `dist/main.js` 覆盖该设置。正式版使用 `feedURL` 指向 `ds.js.design/assets/download/`，Beta 的 `exports.FEED_URL` 指向其下的 `beta` 目录。Beta 中还保留注释掉的正式版地址。按打包脚本中的换行边界和完整赋值语句区分，同一脚本两者都命中、都不命中或不可读时停止推断，不跨轨推荐。
- 正式与 Beta 的脚本分别约 5 MB、6 MB。仅此处非缓存读取允许最多 8 MiB，原有安装门禁的 ASAR 缓存上限保持 64 KiB。
- 经 HTTPS 读取官网下载域名下的[正式版清单](https://download.js.design/assets/download/latest-mac.yml)及 [Beta 清单](https://download.js.design/assets/download/beta/latest-mac.yml)。两者与 `ds.js.design` 的对应清单一致。两份清单均无发行说明，未找到与 Mac 客户端短版本匹配的官方结构化历史。

## 一键安装

正式版清单只列 Intel DMG 和 ZIP，Apple 芯片包取自官网 M1 下载按钮，未复用 Intel 的摘要。Beta 取清单中的 Universal DMG，按对应条目的 SHA-512 校验，不取 ZIP 摘要。若对应 DMG 记录或摘要缺失，仅检测版本。

## 历史与实测

2026-12-12 在 Apple Silicon macOS 27.2 VM 上，接入前两个 M1 样本均未检出更新源。官网下载域名的正式版 M1 DMG 为 95,821,338 字节，清单中的 Intel DMG 为 94,260,207 字节。Beta 清单中的 Universal DMG 为 186,835,096 字节。

使用 channel-verify 只读挂载，首轮 Intel 正式版未取得来源，单独重试成功。再次完整挂载五份 DMG，两个正式版均命中 1.0.7，三个 Beta 均命中 2.0.2，生产检查均显示已是最新。未找到可供验证的对应旧版，未做原位覆盖升级。

## 夜扫覆盖

VM 中签名 CLI 的定向 verify 通过两条探测。verify-install --full 验证正式版 M1 包与 Beta Universal 包，均为 js.design / JBUQCCEHSK，两条通过，无警告或跳过。
