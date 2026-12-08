# TRAE CN

## 覆盖矩阵

| 副本 | 版本检测 | 安装 | 日志 |
| --- | --- | --- | --- |
| 官网 Apple Silicon 正式版 `cn.trae.app` | 官网清单中中国区的 Mac Apple 芯片条目 | 同条目的官方 DMG | 官网中文文档的分版本说明 |

官网同时列出国际版、TraeWork 和企业构建。Duo 只取中国站主桌面清单，按 `cn.trae.app` 匹配。两份已检查的国内版样本均在包内声明 `quality: stable`。尚未找到独立公开 Mac 预发布包可用来验证选轨。

## 夜扫覆盖

`vendor:cn.trae.app:stable`、`install:vendor:cn.trae.app:stable` 与 `changelog:cn.trae.app:-`。 [官网版本源](https://api.trae.cn/icube/api/v1/native/version/trae/cn/latest) · [官方日志](https://docs.trae.cn/ide_changelog)

## 历史与实测

2026-12-08，官网旧包 3.3.22 和当前 3.4.30 的 Bundle ID 与 Team `CG2SCM6AV5` 一致。当前 arm64 包严格验签，原始 DMG 的公证票据校验通过。签名版 Duo CLI 在 VM 中将 3.3.22 原位升级到 3.4.30，复查显示已是最新。公开文档最新条目为 3.4.21。
