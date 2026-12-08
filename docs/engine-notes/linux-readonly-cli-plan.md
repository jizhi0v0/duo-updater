# Linux VPS 只读更新检测计划

首个交付物是独立运行的 Rust 命令行程序 `duo`。在 Ubuntu 或 Debian 上，普通用户可以列出已安装的 deb 包，再查看当前设备的 APT 索引选出的更高候选版本。先交付 Linux x86_64；本阶段只做本机查询。SSH 部署、Mac 工作台、通知和独立二进制检测属于后续阶段。

## 命令与数据契约

沿用仓库 [Mac CLI 的 list/check 语义和 JSON 入口](../../CLI/Sources/DuoKit/Check.swift)。Linux 的两个命令均离线执行，继承设备的 APT 软件源、架构、pin 和本地目录配置。普通输出面向终端用户，`--json` 供自动化使用。

| 命令 | 用户得到什么 |
| --- | --- |
| `duo list [--json]` | dpkg 确认处于 installed 状态的包，包含包名、架构、完整安装版本和 hold 状态。包清单包含依赖，包数不等于 CLI 数。 |
| `duo check [--json]` | 已安装包中具有更高本机候选版本的条目，附安装版本、候选版本和 hold 状态。检查结果同时报告所依据的本地仓库索引及其可得的发布日期、有效期；零条候选也要能表达缺索引或检查不完整。 |

输出中的包以包名、架构共同标识。hold 的更新仍可供调用方展示。检查时间、仓库 Release 的 Date 和可选的 Valid-Until 含义各异，分别记录。相同版本可来自多个仓库，仓库信息描述当前可用来源，不能凭此认定历史安装来源或操作者。机器输出写 stdout，诊断写 stderr；命令执行或解析失败须能与成功且零更新区分。

## 实现顺序与源码依据

1. **从 dpkg 取已装清单。** 一次调用 `dpkg-query -W`，显式选择 `Package`、`Architecture`、`Version`、`db:Status-Status` 和 `db:Status-Want`。按实际安装状态筛选，独立读取 hold。dpkg 的遍历只跳过 not-installed，因此会输出 config-files；只筛状态缩写 ii 又会漏掉 hold installed。[dpkg 查询循环](https://github.com/guillemj/dpkg/blob/1.22.21/src/query/main.c#L589-L601) · [1.19 字段实现](https://github.com/guillemj/dpkg/blob/1.19.7/lib/dpkg/pkg-format.c#L376-L382)
2. **批量查询 APT 的本机策略。** 对已装包使用带架构的查询参数，固定子进程 `LC_ALL=C`。APT 的 policy 输出用 FullName(true) 显示标题，可能省略本机架构；匹配时保留 foreign architecture，并验证 Architecture: all 的真实输出。明确区分无候选、未返回请求的包和相同版本。用 APT 选出的 Candidate，遇到不同版本串才调用 `dpkg --compare-versions` 判断升级方向；保留 epoch、修订号与波浪号。[APT 2.0 输出](https://github.com/Debian/apt/blob/2.0.10/apt-private/private-show.cc#L526-L558) · [APT 3.0 输出](https://github.com/Debian/apt/blob/3.0.3/apt-private/private-show.cc#L564-L597) · [候选与降级策略](https://github.com/Debian/apt/blob/2.8.2/apt-pkg/policy.cc#L140-L165) · [dpkg 版本比较](https://github.com/guillemj/dpkg/blob/1.22.21/lib/dpkg/version.c#L140-L155)
3. **解释索引与候选。** 以当前启用的源和索引目标对应本机缓存，读取对应 InRelease 或 Release 元数据，区分缺失、部分可用与已知过期；单独存在 dpkg status 也可能返回与安装版本相等的候选。不要仅按目录中最新文件的时间代表整机，或自行设定统一过期天数。APT 的候选选择和升级求解是两个步骤；分阶段推送时更高候选可能暂缓安装，CLI 只承诺报告候选。[有效期检查](https://github.com/Debian/apt/blob/3.0.3/apt-pkg/acquire-item.cc#L1780-L1791) · [分阶段策略开关](https://github.com/Debian/apt/blob/2.8.2/apt-pkg/policy.cc#L291-L325) · [升级求解](https://github.com/Debian/apt/blob/2.8.2/apt-pkg/upgrade.cc#L39-L64)
4. **守住离线只读契约。** 直接执行系统查询工具；不调用 sudo、update、upgrade、安装命令或后台服务。apt-cache 在缓存失效且目录可写时可能生成二进制缓存，实施时验证用空的 Dir::Cache::pkgcache 和 Dir::Cache::srcpkgcache 禁用落盘生成，保留系统配置对候选版本的影响。对普通用户及有写权限的调用者都验证系统包状态和索引目录没有变化。[APT 缓存构建](https://github.com/Debian/apt/blob/2.8.2/apt-pkg/pkgcachegen.cc#L1737-L1808)

## 交付与验收

- 在同仓库独立 Rust crate 开发，Mac 上运行解析与序列化测试，本机 Linux 容器走实际命令入口。GitHub Actions 的 Linux job 构建 release musl x86_64 静态 ELF，并用构建出的同一产物验证 list/check。记录 stripped 体积、压缩体积及真实查询耗时；之前只枚举包的原型不能代替完整 check 的指标。
- DMIT 的观测基线是 575 条 dpkg 记录，其中 568 个 installed、7 个 config-files。以验收当天的 dpkg 输出为准。容器用 hold installed、同名多架构和架构无关包验证身份；保留真实 Debian 版本串，并验证 pin 到旧版不会报升级。
- 用 Debian 12/13、Ubuntu 22.04/24.04 覆盖 APT 2.x/3.x。用含已知更高候选的离线索引走正向路径，再用只有 dpkg status 的精简容器和部分源缺失的场景验证空结果语义。多个源提供同一版本时保留来源歧义。用已有元数据分别校验 Date 和可选的 Valid-Until。
- 在断网、只读包数据库及索引目录的容器内，以普通用户完成两个命令；另在可写的隔离容器比较检查前后 APT 索引、二进制缓存和 dpkg 数据库。DMIT 只用已有索引做终验，核对 Git、Certbot、Tailscale 的本机候选及各自仓库证据。
- 验收以官方源码、系统命令与自有样例为准。第一阶段完成条件是同一 release 产物能通过上述本机查询与只读验证，并给出足以供后续 UI 消费的 JSON 示例。
