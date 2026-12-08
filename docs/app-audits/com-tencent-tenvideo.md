# 腾讯视频

## 覆盖

官网版和中国区 App Store 版都使用 `com.tencent.tenvideo`。带商店收据的副本走 App Store。官网下载配置的 Mac 条目给出 universal DMG、日期和当前版本说明。Duo 读取同一 DMG 文件名的产品版本及构建号，以构建号比较并以产品版本展示。

[官网下载](https://v.qq.com/download.html) · [Mac 配置所在的接口](https://cache.wuji.qq.com/x/api/wuji_cache/object?appid=vqqcom&schemaid=downloadpage_config&schemakey=5dbbd3491a7342ad9bd2ed9bc098484a&filter=isShow%3Dtrue) · [App Store](https://apps.apple.com/cn/app/id1231336508)

## 历史与实测

2026-12-08，Apple Silicon VM 读取官网 2.194.0（55976）universal DMG，应用通过严格签名和 Gatekeeper 校验，Team 为 `88L2Q4487U`。该包有自研更新框架，官网规则读取任何人可手动下载的当前公开版本。

签名版 Duo 在同一 VM 将官网 2.188.0（55899）原位更新为 2.194.0（55976），复检判为最新。

## 夜扫覆盖

`duo verify` 枚举 `vendor:com.tencent.tenvideo:stable`。Apple Silicon VM 的 `verify-install --full` 通过，解析出官网 2.194.0 DMG，核对载荷 Bundle ID、签名、Team 与架构。
