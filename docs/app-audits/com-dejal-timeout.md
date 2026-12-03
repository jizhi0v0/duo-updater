# Time Out

## 分发和更新渠道

- 官网直装版 `com.dejal.timeout` 根据官网 appcast 选择 macOS 26 及以后的正式版，用 build 比较并通过版本化 HTTPS ZIP 更新。签名包内的显示版本和构建号都要与探测结果一致。
- macOS 15 上的官网旧副本使用厂商仍提供的 2.x 正式系列。兼容规则和当前规则都读 Dejal 的构建号。旧副本在支持 macOS 26 的主机上可发现厂商的当前版。
- Mac App Store、TestFlight 和 Setapp 使用各自的管理路径。官网规则查询 direct/general。结构化日志来自厂商的 general 发行历史，略过 TestFlight 条目。

[分发版本](https://dejal.com/help/timeout/en/editions.html) · [下载](https://www.dejal.com/timeout/) · [正式发布记录](https://www.dejal.com/timeout/release/?to=1002&rel=gen)

## 历史与实测

2026-12-03 复核官网 2.9.7/2073、4.0/4005 和 4.1/4105。三个版本均为 universal，Team 为 `6Z7QW53WB6`，严格签名和 Gatekeeper 公证通过。4.0 和 4.1 的厂商更新器会给 appcast 拼产品、版别、安装 build 和发行轨参数。裸 `/appcast/` 无有效 feed，参数 `prod=timeout&ed=direct&from=2073&rel=gen` 返回当前正式版及其最低系统版本。校验样本中，feed HTTPS 下载与版本化 ZIP 字节一致。

在 Apple Silicon macOS 27.2 VM 用签名 Release CLI 将 4.0/4005 原地升至 4.1/4105。新版启动成功，复查为最新，严格签名和 Gatekeeper 公证通过。生产日志读取 40 个正式版条目，4.1 保留 10 个标题和 43 条更新说明。macOS 15 的 2.9.7 路由由探测测试和完整包检查覆盖，实际换包在 macOS 27.2 完成。

## 夜扫覆盖

- `vendor:com.dejal.timeout:stable:current` 与 `vendor:com.dejal.timeout:stable:legacy` 检查当前和兼容系列。
- `install:vendor:com.dejal.timeout:stable:current` 与 `install:vendor:com.dejal.timeout:stable:legacy` 检查两个站点提供的版本化 ZIP。
- `changelog:com.dejal.timeout:-` 检查正式发布记录及分节标题。

用同一签名 CLI 的 `duo verify --only com.dejal.timeout` 和 `duo verify-install --only com.dejal.timeout --full` 通过两个版本源、结构化日志和 4.1、2.9.7 ZIP 的完整检查。
