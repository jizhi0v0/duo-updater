# Bob

当前 Bob 从 Mac App Store 分发，Bundle ID 为 `com.hezongyidev.Bob`。历史免费社区版使用独立的 `com.ripperhe.Bob` 和自己的 Sparkle feed。两个副本沿用各自更新来源。 [当前官方分发](https://bobtranslate.com/guide/) · [历史社区版](https://github.com/ripperhe/Bob/releases/tag/v0.10.3)

## 夜扫覆盖

`install:sparkle:com.ripperhe.Bob:stable` 使用历史社区版包内公开 feed 和 EdDSA 公钥。商店版由 App Store 提供更新。

## VM 验证

2026-12-08，历史样本 0.10.3（33）通过严格验签、公证，Team 为 `7V7KE8TM86`。VM 实测其 Sparkle feed 返回同版和 17 个结构化历史条目。中国区商店版公开版本为 1.22.0。
