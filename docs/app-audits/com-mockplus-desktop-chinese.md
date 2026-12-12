# 摹客经典版（Mockplus Classic）

> 2026-12-12 · P+C · 官网 Mac 版，手动下载

## 分发与副本

[官网经典版](https://www.mockplus.com/download/mockplus-classic)及 [Homebrew mockplus](https://github.com/Homebrew/homebrew-cask/blob/main/Casks/m/mockplus.rb) 对应的官方 ZIP 内为 `Mockplus Classic.app`，标识 `com.mockplus.desktop.chinese`，Team `7PZMT8T5KL`。短版本及构建号均为 3.7.1.0，主程序仅含 x86_64。未见独立 Beta 下载。Mockplus RP 是不同产品，经典版更新日志说明用户可以把项目同步到 RP。

## 更新检测与日志

[官方 Mac 版本接口](https://api.mockplus.com/v6/software/checkNewerVersionForMockupV2?name=MockplusClassic&version=latest&platform=mac)限定 Classic，当前版本为 `value.version`。历史日志按 `newerVersions` 内的版本、日期、`updateLog` 拆分，忽略外层重复的当前日志。

## 历史与实测

2026-12-12 Apple Silicon macOS 27.2 VM 检查官网 3.7.1.0，接入前无更新源。3.6.2.2 同名规则的旧下载地址返回 404，未验证旧版安装包。

## 一键安装

官网 3.7.1.0 严格签名校验通过，签名为 Apple Distribution，Gatekeeper 拒绝。接口同时声明 `canAutoUpdate: false`。仅提供官网入口和检测，无一键安装，未尝试绕过系统校验。

## 夜扫覆盖

同一 VM 上 `channel-verify` 经 Vendor 返回 3.7.1.0 已是最新版，日志面板展示 40 个版本，最新两项。`duo verify --only com.mockplus.desktop.chinese` 版本及日志各通过一项，提示源中有 ZIP，原因见上文。`duo verify-install --only com.mockplus.desktop.chinese --full` 无匹配安装项。
