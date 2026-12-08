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

## 长期接入方案（设计提案，2026-12-08）

工作台应能回答三个独立问题：我在哪台设备上查、这台设备允许查什么、上次结果有多完整。第一步用系统 SSH 打通一次 Linux CLI 查询。每台 Mac 直接连接目标 VPS，已连通的 Tailscale 地址可承载连接。内置组网留待独立评估。Rex 的界面分别显示 UI 和 Server 构建，本机 CLI 也区分远端选择、SSH 安装与 server 生命周期。值得借鉴的是独立发布和可见性；单凭版本截图无法确定 Rex 的协议兼容窗口。

### 多台 Mac 直连同一 VPS

每份 App 的发布清单按远端 ABI 绑定确切的 Linux CLI 构建。开发机和 mini 各自通过 SSH 在 VPS 上按路径启动自己绑定的可执行文件，读同一套本机包数据库，结果经各自连接返回。执行结束进程即退出。两台 Mac 可分别使用开发构建、stable 或 beta，任一台离线均不影响另一台。

建议以远端 SSH 账户私有的目录作为构建缓存，例如 `~/.local/share/duo/builds/<elf-sha256>/duo`。同账户、相同 ELF 可复用；不同内容即使版本号相同也分目录。渠道用于展示，精确选择由本机清单和 ELF 摘要决定。每次按选定路径执行，无需全局 current 链接、PATH 切换或常驻 Duo Server。App 升级仅引入自己需要的新构建，保留其他客户端可能仍在使用的旧构建。

### 版本、渠道与协议草案

| 标识 | 谁维护 | 客户端如何使用 |
| --- | --- | --- |
| App 版本、build、channel | Mac 发布流程 | 展示 UI 来源，决定本次随包提供哪些 CLI |
| CLI 版本、build、channel、目标 ABI、摘要 | Linux 发布流程 | 精确识别内置和远端两份可执行文件，独立修补、固定版本与回退 |
| 操作及其 schema major | 生产者与消费者共同维护 | 对每个命令选择双方实现的最高共同版本；能力缺失只禁用对应操作 |

建议 CLI 产品版用 major.minor.patch，修复升 patch、兼容功能升 minor、破坏公开 CLI 用法升 major。预发布带预发布标识，构建可追踪到源码提交。产品版本不参与数据解码。App nightly 默认可携带最近通过配对验收的 stable CLI；每台 Mac 独立选择自身清单指定的构建。UI 在设备详情分别显示 App、随包 CLI、实际执行的远端 CLI 与协商结果。切换 UI 渠道本身不触发远端写入或降级。

建议增加固定入口 `duo capabilities --json`，成功时 stdout 恰为一个 UTF-8 JSON 对象。例如：

```json
{"handshakeVersion":1,"platform":"linux","backend":"apt","version":"0.2.0","build":"example","channel":"stable","operations":{"list":[1],"check":[1]}}
```

握手 v1 的必需字段和含义冻结，数组中的数字是可实际输出的 schema。支持协商的新 CLI 接受 `duo check --json --schema 1` 等显式选择；旧的无选择器命令继续履行原契约。仅增加可忽略字段可沿用同一 major。删除字段、改类型、改变身份或完整性含义、加入旧读者可能误判为包的记录类型都另开 major。读取器忽略未知对象键，对未实现的操作、schema 或影响判断的新枚举值报告不支持。Linux 和 Mac CLI 的 schema 编号各自独立。无共同版本时保留主机配置，显示双方支持范围与可选升级路径。

#### 客户端如何判定与提示同步

连接时先从本客户端的清单解析目标 ABI 和期望构建。若清单没有可用条目，提示“此客户端未提供适用于该设备的 CLI”，不猜测最新版本。定位该构建后检查文件摘要，再通过握手核对平台、构建及所需操作的 schema。摘要校验用于确认文件身份，握手用于确认运行能力。其他客户端留下的副本可以同时存在，无需枚举全部目录，也不据此提示更新。

| 检查结果 | 客户端行为 |
| --- | --- |
| 期望构建存在且握手支持本次操作 | 直接执行 |
| 期望构建缺失，或该路径的文件摘要错误 | 提示“同步远端 CLI”，显示目标设备、期望版本／构建和原因；同步后重新校验并握手 |
| 文件与清单一致，但握手身份不符或操作无共同 schema | 提示“此客户端与随附 CLI 不兼容”，展示期望与实际信息。重新传输相同字节无法修复发布配对问题 |
| SSH 未连接、认证失败或权限不足 | 显示连接或权限错误，保留原绑定 |

“同步”仅确保本客户端选中的构建就位，适用于首次部署、升级和回退。用户选择从旧客户端切回时，只要旧构建仍在且握手通过就直接运行。验收应额外覆盖摘要匹配但协议不兼容的情况，避免循环提示同步。

0.1.0 没有握手。首次接入时可运行固定的旧版只读命令，以实际返回的 Linux v1 头、行结构与退出状态验证该命令，仅开放验证过的读取能力。只有明确识别为原型版本且握手命令不受支持时才走此路径；认证失败、超时、损坏响应均按原错误报告。新版本引入 v2 时先发布双读 App，再发布能按请求输出 v1/v2 的 CLI。建议 stable 至少覆盖当前及上一个已发布协议 major；移除旧支持前公布最后兼容版本、迁移办法，在上一代真实发布产物上跑配对验收。安全撤回可单独标记受影响构建并说明原因。

### 内置产物、设备身份与部署

- Mac 发布时从同一 Linux 发布清单选取经过矩阵验证的静态归档，放入签名 App 的 Resources。清单记录版本、渠道、源码提交、目标 ABI、大小、SHA-256 和包内相对路径。六份现有归档合计约 2.4 MiB，初期可全部内置。独立于 App 下载的清单须先验证发布签名；只校验同源下载的摘要无法证明发布者身份。
- 用户添加设备时选择 SSH 主机或已有配置别名。按 SSH 主机密钥验证身份，首次连接让用户核对，密钥变化暂停并要求重新确认。凭据交给系统 SSH；首版禁用转发和 PTY。主机别名可改名，缓存以设备记录、已验证身份和远端账户隔离。远端账号现有权限决定失陷影响，普通 SSH shell 的权限可能远大于只读查询；专用账号或限制命令的 SSH key 可缩小授权。
- 按用户态架构和 ABI 选择清单条目。验证远端对应路径的 ELF 摘要，命中即复用。用户确认同步后仅上传缺失或需修复的产物，在同一私有目录内使用本次上传独占的临时文件，验证 ELF 摘要后原子发布；并发上传同一构建可复用先完成者。中断后重新检查目标，校验失败时报告部署错误。系统中独立安装的 duo 可继续供用户手动调用。
- 固定远端操作、参数与托管路径。SSH 远端命令通常仍经 shell 解析，包名、仓库描述、UI 文本等远端数据一律不拼入命令。主机输入作为目的地处理，拒绝被解释为 SSH 选项。远端返回的路径、URL、日志和控制字符作为不可信内容展示；默认诊断隐藏账户、仓库凭据和敏感路径。限制单行、总输出、诊断容量和运行时间，超限报告失败，不发布截断快照。

### 读取、错误与传输成本

| 观察到的情况 | 工作台行为 |
| --- | --- |
| 身份变化、认证失败、连接失败、CLI 缺失或 ABI 不匹配 | 指出失败阶段，分别提供核对身份、检查 SSH、重连或部署入口。保留原始退出状态和已脱敏的有限诊断，证据不足时显示 SSH 错误，不凭单个退出码猜原因 |
| 已启动但尚无 stdout | Linux 当前在收集完包和索引后才输出 header。区分连接期限与查询总期限，展示查询中，支持取消 |
| 完整 header 和行，正常退出 | list 接受零行；check 必须恰有一个末尾 summary。complete=true 且零候选才显示未发现更新 |
| check 成功且 complete=false | 展示已知候选、缺失或过期索引及 unresolvedPackages；空候选显示检查不完整 |
| 半行、非法 JSON、命令头不符、缺少 summary、非零退出、断线、取消 | 丢弃本次临时结果，保留带时间的上一份快照。list 即使收到了若干完整行，也须等远端成功退出 |

两个管道并行排空，stdout 增量按行解码，stderr 单独截留。一次设备刷新按视图所需批量调用 check 或 list，避免逐包 SSH；同设备的并发刷新合并，旧请求不得覆盖新快照。可复用系统 SSH 的连接复用机制，连接须限定在同一用户及信任配置。记录建连时间、远端查询时间、首行到达与总字节、峰值内存；用冷连接、热连接、大清单和高延迟链路比较。若重复全量传输成为主要成本，再协商快照标识或增量协议，定义基线丢失时的全量恢复。首版保留 NDJSON 便于离线复现。

### 代码复用与第二种包管理器

- Mac 的 CLI 与 App 应共用一份 Swift 远端客户端和解码器，归属 DuoUpdaterCore。复用 ChildProcess 的启动、期限和管道能力；CLIToolCommandRunner 面向本机更新，会合并输出且在调用者取消时继续运行，不适合直接承载只读 SSH。CLI/Sources/DuoKit/NDJSON.swift 提供演进先例，其写端与 Linux 读端职责不同。工作台沿用 CLIToolsWorkbench 的列表与详情交互，远端包的身份和操作独立于本机工具。
- LinuxCLI/src/main.rs 已有参数、输出和退出状态边界，但 run 直接调用 apt，APT 工具和选项也仍在入口文件。apt.rs 与 indexes.rs 可整体保留为 APT 实现。先将协议样本作为 Rust 写端、Swift 读端共同消费的 fixture，再在加入第二个真实后端时提取 list/check 接口。按包管理器区分实现，Debian 与 Ubuntu 已共用一份。
- 第二个后端建议以 Fedora/DNF 验证设计。插件负责本机身份、版本比较、候选策略、锁定语义和数据覆盖证据；模型只共享设备、后端、包身份、原始版本串、候选和完整性等有相同语义的字段。APT 的 Release、pin 和 multiarch 由 APT 解释。另一后端若无法表达 v1 的字段含义，发布新 schema 或专属能力。以同一 Swift 刷新、错误处理和展示路径读两种 fixture，并在真实发行版对照系统工具，作为抽象足够的判据。

### 后续接管与交付门槛

| 阶段 | 可独立交付的结果 | 放行依据 |
| --- | --- | --- |
| A · 冻结契约 | 发布握手、操作 schema、兼容变更规则及真实 0.1.0 样本 | Rust 输出与 Swift 解码同一组样本；覆盖零候选、不完整、截断、旧端和无共同版本 |
| B · SSH 只读 | 先在 Mac CLI 上跑通一个指定设备，分开验证已有副本与显式托管部署 | 普通用户真实 SSH 核对 list/check；改主机密钥、取消、部署断线时快照和既有构建完整 |
| C · App 内置 | 工作台选择设备、展示版本和结果，正式打包清单 | 已签名 App 在离线可达的局域网部署对应 ELF；stable/nightly App 分别执行各自清单指定的 ELF；两台设备同名包互不覆盖 |
| C2 · 两台 Mac 并存 | 开发机和 mini 直连同一 VPS 账户 | 并发查询分别执行各自绑定的 ELF；升级一端后另一端仍执行原构建；同摘要再次查询免上传 |
| D · 第二后端 | 用另一种包管理器验证查询边界 | 对照本机工具的结果；前端无发行版专属连接或版本比较逻辑 |
| E · 可选远端接管 | 独立提案定义授权主体、目标包、计划、确认、执行与审计 | 设备端分别授权读取、管理 CLI 和修改系统包；写操作用请求 ID 查询终态，失联显示待核实，禁止盲目重放；执行前重新验证包状态及权限 |

E 的系统包写权限和提权代理需另行评审。授予读取权限的旧客户端、SSH 可达性或设备上报的 capabilities 均不能授权写入。升级托管 CLI 可切换回原二进制；系统包事务的恢复由具体包管理器定义，不能承诺通用回滚。
