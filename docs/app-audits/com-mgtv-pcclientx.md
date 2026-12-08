# 芒果 TV

## 覆盖

官网版与商店版共用 `com.mgtv.pcclientx`，商店副本由 App Store 管理。官网 Mac 标签页的下载按钮提供版本化 DMG，Duo 读取按钮的实际版本和文件名。公开的下载页是产品介绍，暂未核实到官网 Mac 逐版日志。

[官网下载](https://www.mgtv.com/app/) · [App Store](https://apps.apple.com/cn/app/id1462725166)

## 历史与实测

2026-12-08，官网 universal DMG 内的应用为 6.6.1（202610201555001），Team 为 `NHYHE776Y8`。应用通过 Apple Silicon VM 的严格签名和 Gatekeeper 检查。6.6.0 和 6.6.1 使用不同的下载文件名词干，配方沿用官网按钮提供的词干。

签名版 Duo 在 VM 将官网 6.6.0 原位更新为 6.6.1，复检判为最新。

## 夜扫覆盖

`duo verify` 枚举 `vendor:com.mgtv.pcclientx:stable`。Apple Silicon VM 的 `verify-install --full` 通过，检测了官网 6.6.1 DMG。
