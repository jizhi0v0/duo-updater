# CodeBuddy CN

## 覆盖矩阵

| 副本 | 版本检测 | 安装 | 日志 |
| --- | --- | --- | --- |
| 官网 Apple Silicon 正式版 `com.tencent.codebuddycn` | 官网 IDE 下载清单的 `productVersion` | 同一清单提供的 ZIP，有 SHA-256 时额外校验 | 中国站 IDE Release Notes |

4.12.4 的签名包只在 `product.json` 写 `genieVersion`。5.0.0 另有四段 `genieUpdateVersion`，与官网的更新版本一致。读取这两个字段可检测现有旧包，并在 5.0.0 的同版重打包之间比较构建号。VS Code 基线版本不参与比较。官网 WorkBuddy、插件和国际发行版使用独立产品路径。

## 夜扫覆盖

`vendor:com.tencent.codebuddycn:stable`、`install:vendor:com.tencent.codebuddycn:stable` 与 `changelog:com.tencent.codebuddycn:-`。 [官网版本源](https://www.codebuddy.cn/v2/update?platform=ide-darwin-arm64) · [官网更新日志](https://www.codebuddy.cn/docs/ide/release-notes/release-notes)

## 历史与实测

2026-12-21，官网 IDE 清单的 WorkBuddyCode 中国版 arm64 ZIP 仍为 `com.tencent.codebuddycn`，Team `FN2V63AD2J`，严格深度验签和 Gatekeeper 公证检查通过。包内 genieUpdateVersion 与清单同为 5.1.0.46905490。sha256hash 为空，保留摘要缺失告警。

2026-12-08，官方 arm64 4.12.4 DMG 和 5.0.0 更新 ZIP 中的 app 都通过严格验签，Team 为 `FN2V63AD2J`。更新 ZIP 的 SHA-256 与版本源发布值一致。签名版 Duo CLI 在 VM 中将 4.12.4 原位升级到 5.0.0，复查读取到本地 `genieUpdateVersion` 为 `5.0.0.45707234`，显示已是最新。
