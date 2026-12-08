# Linux VPS 只读更新检测计划

首个交付物是独立运行的 Rust 命令行程序 `duo`。在 Ubuntu 或 Debian 上，普通用户可以列出已安装的 deb 包，再查看当前设备的 APT 索引选出的更高候选版本。首版已为 6 种 Linux 架构提供独立静态 musl 产物。本阶段提供本机查询，接下来先打通 Mac 到远端的 SSH 查询，随后再接工作台。

## 命令与数据契约

沿用仓库 [Mac CLI 的 list/check 语义和 JSON 入口](../../CLI/Sources/DuoKit/Check.swift)。Linux 的两个命令均离线执行，继承设备的 APT 软件源、架构、pin 和本地目录配置。普通输出面向终端用户，`--json` 供自动化使用。

| 命令 | 用户得到什么 |
| --- | --- |
| `duo list [--json]` | dpkg 确认处于 installed 状态的包，包含包名、架构、完整安装版本和 hold 状态。包清单包含依赖，包数不等于 CLI 数。 |
| `duo check [--json]` | 已安装包中具有更高本机候选版本的条目，附安装版本、候选版本和 hold 状态。检查结果同时报告所依据的本地仓库索引及其可得的发布日期、有效期；零条候选也要能表达缺索引或检查不完整。 |

输出中的包以包名、架构共同标识。hold 的更新仍可供调用方展示。检查时间、仓库 Release 的 Date 和可选的 Valid-Until 含义各异，分别记录。相同版本可来自多个仓库，仓库信息描述当前可用来源，不能凭此认定历史安装来源或操作者。机器输出写 stdout，诊断写 stderr。成功的 `check --json` 始终带 summary，其中 `complete` 和 `indexCoverage` 表达检查完整性和索引覆盖。命令执行或解析失败以非零退出码返回。具体字段和示例见 [Linux CLI 使用说明](../../LinuxCLI/README.md#json-output)。

## 实现与源码依据

1. **从 dpkg 取已装清单。** 一次调用 `dpkg-query -W`，显式选择 `Package`、`Architecture`、`Version`、`db:Status-Status` 和 `db:Status-Want`。按实际安装状态筛选，独立读取 hold。dpkg 的遍历只跳过 not-installed，因此会输出 config-files；只筛状态缩写 ii 又会漏掉 hold installed。[dpkg 查询循环](https://github.com/guillemj/dpkg/blob/1.22.21/src/query/main.c#L589-L601) · [1.19 字段实现](https://github.com/guillemj/dpkg/blob/1.19.7/lib/dpkg/pkg-format.c#L376-L382)
2. **批量查询 APT 的本机策略。** 对已装包使用带架构的查询参数，固定子进程 `LC_ALL=C`。APT 的 policy 输出用 FullName(true) 显示标题，可能省略本机架构；匹配时保留 foreign architecture，并验证 Architecture: all 的真实输出。明确区分无候选、未返回请求的包和相同版本。用 APT 选出的 Candidate，遇到不同版本串才调用 `dpkg --compare-versions` 判断升级方向；保留 epoch、修订号与波浪号。[APT 2.0 输出](https://github.com/Debian/apt/blob/2.0.10/apt-private/private-show.cc#L526-L558) · [APT 3.0 输出](https://github.com/Debian/apt/blob/3.0.3/apt-private/private-show.cc#L564-L597) · [候选与降级策略](https://github.com/Debian/apt/blob/2.8.2/apt-pkg/policy.cc#L140-L165) · [dpkg 版本比较](https://github.com/guillemj/dpkg/blob/1.22.21/lib/dpkg/version.c#L140-L155)
3. **解释索引与候选。** 以当前启用的源和索引目标对应本机缓存，读取对应 InRelease 或 Release 元数据，区分缺失、部分可用与已知过期；单独存在 dpkg status 也可能返回与安装版本相等的候选。不要仅按目录中最新文件的时间代表整机，或自行设定统一过期天数。APT 的候选选择和升级求解是两个步骤；分阶段推送时更高候选可能暂缓安装，CLI 只承诺报告候选。[有效期检查](https://github.com/Debian/apt/blob/3.0.3/apt-pkg/acquire-item.cc#L1780-L1791) · [分阶段策略开关](https://github.com/Debian/apt/blob/2.8.2/apt-pkg/policy.cc#L291-L325) · [升级求解](https://github.com/Debian/apt/blob/2.8.2/apt-pkg/upgrade.cc#L39-L64)
4. **守住离线只读契约。** 直接执行系统查询工具；不调用 sudo、update、upgrade、安装命令或后台服务。apt-cache 在缓存失效且目录可写时可能生成二进制缓存，实施时验证用空的 Dir::Cache::pkgcache 和 Dir::Cache::srcpkgcache 禁用落盘生成，保留系统配置对候选版本的影响。对普通用户及有写权限的调用者都验证系统包状态和索引目录没有变化。[APT 缓存构建](https://github.com/Debian/apt/blob/2.8.2/apt-pkg/pkgcachegen.cc#L1737-L1808)

## 首版交付与验收

截至 2026-12-08，`duo 0.1.0` 已在 `plan/linux-readonly-cli` 的提交 `e58ae892e` 完成 Runner 验收。六个作业共通过 26 个架构与发行版组合。每个作业用随后打包上传的同一份 ELF 执行 `list/check`，压缩包保留文件执行权限。产物见 [GitHub Actions](https://github.com/jizhi0v0/duo-updater/actions/runs/48030599976)，各架构对应文件名见 [下载说明](../../LinuxCLI/README.md#standalone-downloads)。

| 架构 | Runner 验证方式 | 发行版覆盖 | ELF 大小（字节） | 压缩包大小（字节） |
| --- | --- | --- | ---: | ---: |
| x86_64 | 原生 | Debian 12/13，Ubuntu 22.04/24.04/26.04 | 866,280 | 404,664 |
| ARM64（aarch64） | 原生 | Debian 12/13，Ubuntu 22.04/24.04/26.04 | 750,976 | 381,426 |
| i686 | x86_64 runner 的 32 位兼容模式 | Debian 12/13 i386 用户态 | 817,540 | 417,027 |
| ARMv7（armhf） | QEMU | Debian 12/13，Ubuntu 22.04/24.04/26.04 | 684,076 | 363,406 |
| PowerPC LE（ppc64le） | QEMU | Debian 12/13，Ubuntu 22.04/24.04/26.04 | 1,146,024 | 514,365 |
| RISC-V 64 | QEMU | Debian 13，Ubuntu 22.04/24.04/26.04 | 720,576 | 398,080 |

- 容器验收覆盖 APT 2.x 和 3.x。场景包括 hold、同名多架构、`Architecture: all`、pin 到旧版、同一候选版本的多个来源、索引缺失或过期，以及查询期间输入变化。普通用户在断网和只读挂载下完成两个命令，另在可写环境比较前后的包数据库、索引和缓存。
- 早期同架构产物已在 DMIT Ubuntu 24.04 x86_64 上核对普通用户和 root 的只读行为。575 条 dpkg 记录中有 568 个已安装包和 7 个 config-files，当时有 18 份本地索引和 0 个更新候选。Git、Certbot 和 Tailscale 的本机候选及来源与 APT 一致，普通用户运行 `list` 约 0.08 秒，`check` 约 2.21 秒。
- 本次 Runner 的六份产物已下载并核对格式。最新 CI 的 x86_64 产物在 DMIT 上的冒烟验证待做，ARM64 的当前证据来自原生 Runner 容器。

## 下一阶段

1. 从上述 CI 下载 x86_64 产物，在 DMIT 用现有索引复验 `list/check --json`，核对候选和仓库证据。
2. 打通 Mac 到远端的只读查询。SSH 获取 `uname -m`，选择对应的 `duo` 产物并调用两个命令。解析 schema、包记录和 summary，分别处理有更新、完整检查下的零更新、检查不完整和命令失败。
3. 远程命令契约验证后接入 Mac 工作台。通知和独立二进制检测沿用后续阶段的范围。
