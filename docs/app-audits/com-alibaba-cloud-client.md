# Alibaba Cloud Client

2026-12-01 核对了本机的 arm64 2.3.8 和官方 ZIP 中的 arm64 2.3.10。两者的 Bundle ID 都是 `com.alibaba-cloud.client`，Team ID 都是 `QBMN2BBW3K`。2.3.10 ZIP 解包后的应用通过了严格签名校验。

两份安装包的 `app-update.yml` 均声明 generic provider、latest 频道和公共 OSS 基址。直接在基址请求 `latest-mac.yml` 返回 403。实际的 `UpdaterHandler.doCheckForUpdate` 调用 `setFeedURL`，按服务器、运行中进程的架构和语言选择清单，附上 `Referer: cloud-assist/<CFBundleShortVersionString>`。语言选项为 `en` 和 `cn`。

- 从官方取得的 2.3.3、2.3.6 和本机 2.3.8 均导入 `main/server/develop.json`，区域服务器在 `/client/beta` 下发布。默认设置为 Shanghai，不认识的服务器名称回退到 Beijing。
- 2.3.10 的打包应用采用 `main/server/product.json` 中的 `/client`，允许 Shanghai、Beijing 和自动选择的 OSS 加速域名。2.3.9 发布说明记录了正式包更新源修正。本机没有 2.3.9 macOS 样本。
- 2.3.3 之前的打包行为未经核实，仍按包内声明检查。区域和语言从用户的 `Alibaba Cloud Client/options.json` 读取。客户端跳过非普通文件、超过 1 MiB 的文件，以及解析或热键迁移失败的配置，回到 Shanghai 和系统地区对应的语言。历史基址修正仅用于已知静态 URL 和 latest 频道。
- 两条上海 arm64 英文清单在核对日均返回 2.3.10、100% 推送，以及 89,513,509 字节的 ZIP。旧源清单的 SHA-512 与下载文件一致。运行时把摘要从 hex 转为安装器使用的 base64。清单的 `releaseDate` 填了版本号，不能充当发布日期。
- Nightly 跟踪上述两条公共清单。Intel 安装包与本机替换、重启流程未在此次核对中执行。

[2.3.8 使用的上海清单](https://aliyun-client-assist-cn-shanghai.oss-cn-shanghai.aliyuncs.com/client/beta/releases/darwin/arm64/en/latest-mac.yml) · [正式包上海清单](https://aliyun-client-assist-cn-shanghai.oss-cn-shanghai.aliyuncs.com/client/releases/darwin/arm64/en/latest-mac.yml)
