# EasyFind

**这不是审计**：family `org-grunenberg-EasyFind`（`Recipes/org-grunenberg-EasyFind.swift`）里 EasyFind `org.grunenberg.EasyFind` 的覆盖情况没有审过。这份文件只接收从 recipe 注释迁出的历史，登记在索引的「仅迁出历史（未审计）」一节。

## 历史与实测

从 recipe 注释迁出（2026-09-14）。正文逐字，只去掉了行首 `// `；每组标明出处。

### Recipes/org-grunenberg-EasyFind.swift — VendorProbe（一键 zip 的核对）

转引自 recipe 注释，未复测。整段原文；代码里留下的是结论（zip 里的 app、bundle id、`CFBundleShortVersionString` 与下载路径里的版本是同一个字符串、Team、Notarized Developer ID、spctl，checked 2026-08-16），具体版本号搬到这里。

One-click verified 2026-08-16 against that zip: `EasyFind.app`,
org.grunenberg.EasyFind, 5.0.2, Team 679S2QUWR8 (DEVONtechnologies,
LLC), notarized Developer ID, spctl accepted.

### 2026-12-04 官网迁移（#2323）

免费软件总览改为跳转到 EasyFind 独立产品页。该页直接链接 Standard 6.0 ZIP。Apple Silicon macOS 核查包内为 `org.grunenberg.EasyFind`、6.0（1034）、最低 macOS 15，Team `679S2QUWR8`，签名及 Gatekeeper 公证通过。现有 Vendor 与安装夜扫沿用 `vendor:org.grunenberg.EasyFind:stable`。
