# Hammerspoon 1

## 覆盖

| 副本 | 检测 | 一键安装 | 结构化日志 |
|---|---|---|---|
| 官网 v1，`org.hammerspoon.Hammerspoon` | 包内正式版 Sparkle appcast，比较 build | GitHub ZIP，沿用 Developer ID 签名、Team ID 和 bundle ID 检查 | 读取 appcast 指向的逐版发布页，保留版本日期和段落标题 |
| 官网早期 Intel 版本，`net.tenshu.Hammerspoon` | 由 GitHub 正式发行版查找 v1 更新 | 发布页手动换包 | GitHub 发行正文 |
| Homebrew `hammerspoon` | cask 设置 `auto_updates true`，分发同一官网 ZIP，Sparkle feed 相同 | 沿用 Brew 托管安装策略 | 由 Sparkle 提供版本时可显示结构化日志，Homebrew 提供版本时打开 cask 页面 |
| Hammerspoon 2 | 厂商独立发行的 JavaScript 应用，有独立配置和更新流程，可以与 v1 并存 | v1 appcast 继续发布 Lua 版 ZIP | 本条只接收 v1 appcast 的正式版页面 |

当前 v1 feed 不带渠道标签。公开 v1 发行历史与 Homebrew cask 均指向正式版，审查的发行记录未显示公开测试轨。Apple 的 Mac App Store 搜索也未返回对应的 v1 bundle ID。当前更新只提供完整 ZIP，两个近期包均未声明 Sparkle Ed25519 公钥，appcast 也没有对应的 EdDSA 签名。

[Hammerspoon 1 官网](https://www.hammerspoon.org/v1/) · [v1 发布](https://github.com/Hammerspoon/hammerspoon/releases) · [v1 appcast](https://raw.githubusercontent.com/Hammerspoon/hammerspoon/master/appcast.xml) · [Homebrew cask](https://github.com/Homebrew/homebrew-cask/blob/HEAD/Casks/h/hammerspoon.rb) · [Hammerspoon 2 产品说明](https://www.hammerspoon.org/)

## 历史与实测

2026-12-10 抽查官网 v1 0.9.82/5614、0.9.83/5819、0.9.100/6815、1.1.0/6933、1.1.1/6936。五个 ZIP 的 app 都含 arm64 与 x86_64，bundle ID、包内 feed、Team `VQCYSNZB89` 一致。严格代码签名与 Gatekeeper 公证检查均通过。再往前的 0.9.81/5594 是 Intel 包，签名 Team 与 appcast 也一致。

Apple Silicon macOS 上，`feed-discover` 识别到真实 bundle 声明的 Sparkle feed。生产 `channel-verify` 将 0.9.100、1.1.0 和 1.1.1 判为 stable，前两份检测到 1.1.1，最新版判定为已是最新。加入提取规则后，三份实包均显示两版结构化日志，最新版保留 `Fixed` 标题和一条更新。

[0.9.0 ZIP](https://github.com/Hammerspoon/hammerspoon/releases/tag/0.9.0)是 Developer ID Team `VQCYSNZB89` 签名的 Intel 64 位包，标识为 `net.tenshu.Hammerspoon`，适用于启用 Rosetta 的 Apple Silicon Mac。原 [Sparkle feed](https://raw.githubusercontent.com/cmsj/hammerspoon/sparkle/appcast.xml)返回 404。当前 v1 发行包的签名标识不同，原 id 的规则仅检测，替换由用户在厂商发布页进行。

## 夜扫覆盖

`sparkle:org.hammerspoon.Hammerspoon:stable` 检查 v1 正式版公开 feed 与完整 ZIP 的签名身份。已登记缺少 Ed25519 公钥的原因。发布页由 `changelog:org.hammerspoon.Hammerspoon:-` 检查。

`github:Hammerspoon/hammerspoon:stable` 检查早期 Intel 副本的 GitHub 版本源。此目标没有一键安装资产。
