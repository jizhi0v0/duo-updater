# 腾讯元宝

## 基本信息

- Bundle ID `com.tencent.yuanbao`
- Team ID `88L2Q4487U`
- 官网正式版 2.96.0（604），universal DMG
- [腾讯元宝官网](https://yuanbao.tencent.com/)

## 覆盖矩阵

| 发行来源 | 更新检测 | 结构化日志 | 安装 |
| --- | --- | --- | --- |
| 官网 macOS 正式版 | VendorProbe，比较产品版本及同版本下的构建号 | 官网下载接口未提供 Mac 逐版日志 | 下载同一字段指定的签名 DMG，替换现有 app |
| Homebrew `yuanbao` | 现有 Homebrew 来源 | 同官网版 | 由现有 Homebrew 托管逻辑处理 |
| App Store 移动版 `com.tencent.hunyuan.app.chat` | 独立 Bundle ID，由 App Store 管理 | App Store 产品页 | App Store |

## 更新检测

官网公开配置的 `pcDownloadUrl.mac` 同时提供版本和 universal DMG 地址。安装文件名有四段，前三段等于 `CFBundleShortVersionString`，最后一段等于 `CFBundleVersion`。构建号跨版本可以回落，2.95.1 的构建号是 611，2.96.0 是 604。Duo 先比较产品版本，同版本再比较构建号。回归测试覆盖历史 cask 记录中的 2.29.0（640 → 647）重打包，以及 2.95.1（611）→ 2.96.0（604）的跨版本升级。安装时核对签名载荷内的两项版本。 [官网公开配置](https://yuanbao.tencent.com/api/info/public/general) · [2.29.0.640 cask](https://github.com/Homebrew/homebrew-cask/blob/a0fe251591f772c515ba29bb06dd3fe5d8b81cc0/Casks/y/yuanbao.rb) · [2.29.0.647 cask](https://github.com/Homebrew/homebrew-cask/blob/b0558bea16c3b876f4f0ef54ae05f0d8d6609ad0/Casks/y/yuanbao.rb)

官网包内是腾讯 `DTMPUpdater`。抽样公开包未见 Sparkle feed 或 Electron 更新清单，官网目前也只公开一个 Mac 下载字段。未发现公开的其他桌面发行轨。

## Changelog

官网配置没有更新日志字段，下载中心展示的是软件介绍。查到的 App Store 日志对应独立的移动端 Bundle ID。桌面版暂无经过验证的公开逐版来源。 [下载中心](https://yuanbao.tencent.com/evt/sdl?shareId=f11d5b2f36fa102f73e64ff9c758688b) · [移动版 App Store](https://apps.apple.com/cn/app/id6480446430)

## 一键安装

官网 DMG 直接提供可拖放的完整 app。`Contents/Resources/content.pkg` 是应用 Web 界面的 ZIP 资源，随 app 签名校验。当前和上一版的完整 app 在 VM 均通过 `codesign --verify --deep --strict --check-notarization` 和 `spctl --assess --type execute`，Team ID 均为 `88L2Q4487U`。单独的 app 没有嵌入 notarization ticket，DMG 的 ticket 检查受 VM 到 Apple CloudKit 的连接错误阻断。签名 Duo CLI 完成 2.95.1（611）→ 2.96.0（604）原位升级，Team ID 保持一致，升级后整包深度严格验签通过，复查显示已是最新版。

## 夜扫覆盖

VendorProbe 枚举 `vendor:com.tencent.yuanbao:stable`，安装包扫描枚举 `install:vendor:com.tencent.yuanbao:stable`。两者覆盖官网原生正式版。 安装包夜扫下载 111.9 MB，Bundle ID 与 Team ID 通过检查，无告警。

## 历史与实测

2026-12-07 Apple Silicon macOS 27.2（26B123）VM 包检查覆盖官网 1.0.36、2.26.10、2.95.1 和 2.96.0。前两版的文件名是 `腾讯元宝.app`，后两版为 `元宝.app`，四份 app 的 Bundle ID 和 Team ID 相同，均为 universal 且通过严格整包签名校验。2.95.1 官网 DMG 的 SHA-256 与当时 cask 一致。 [1.0.36 官网 DMG](https://updatecdn.meeting.qq.com/yuanbao_desktop/7303c3bd9e0d634234a908be68e0b2cb/yuanbao_publish_release_1.0.36_universal.dmg) · [2.26.10 cask](https://github.com/Homebrew/homebrew-cask/blob/7433cda91138b04814569d83b2c93978be32a41c/Casks/y/yuanbao.rb) · [2.95.1 cask](https://github.com/Homebrew/homebrew-cask/blob/34a36630b725072951592e60e706397d0048368d/Casks/y/yuanbao.rb)
