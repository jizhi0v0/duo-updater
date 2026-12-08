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
- 本次 Runner 的六份产物已下载并核对格式。2026-12-08，最新 CI 的 x86_64 产物在 DMIT 上通过普通用户权限与 Mac SSH 的复验。ARM64 的当前证据来自原生 Runner 容器。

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

两个管道并行排空，stdout 增量按行解码，stderr 单独截留。一次设备刷新按视图所需批量调用 check 或 list，避免逐包 SSH。工作台按设备限制并发，同一次查询内复用已认证的 SSH 连接。记录建连时间、远端查询时间、首行到达与总字节、峰值内存，用冷连接、热连接、大清单和高延迟链路比较。首版保留 NDJSON 便于离线复现。

### VPS 查询结果缓存与刷新（C3）

VPS 按 ELF 摘要复用托管构建，支持缓存的构建也在同一 SSH 账户内按操作保存查询快照。工作台按设备和操作保留本次会话的最近一次成功结果。VPS 刷新 APT 索引后，客户端在下一次刷新 **Updates** 时读取新的候选。VPS 安装或升级包后，客户端在下一次刷新 **Installed** 时读取新的已装版本，刷新 **Updates** 时按新的已装版本重新计算候选。

- **共享条件。** 将查询快照放在 VPS 的 SSH 账户私有目录中。账户仅有查询所需的读取权限时，仍可现场执行 `list` 和 `check`。缓存目录无法创建或写入时，直接返回本次查询结果。同账户的两个客户端在包管理后端、操作（`list` 或 `check`）、查询语义、输出 schema 和有效查询输入都一致时，可共享同一份快照。首版仅在同一 ELF 摘要下共享。跨构建复用需明确验证候选选择、包身份、完整性语义和输出兼容性，再允许这些构建共享缓存。相同 schema 只说明响应可解析，修复查询逻辑的构建仍可能得出不同结果。每个客户端继续按自己的清单校验并启动对应的 ELF。
- **并发与失效。** 同一缓存键的并发请求共用一次计算，完成后等待者复用完整结果。查询输入变化时重新计算。APT 的 `list` 依赖有效配置和 dpkg 状态，`check` 还依赖索引、软件源和 pin。复用 `check` 现有的查询前后状态核对逻辑作为起点，补齐缓存命中所需的有效配置和输入校验。仓库跨过 `Valid-Until` 时，即使文件未变也要重新计算过期状态。只发布成功生成的完整响应，其中可包含明确标记为不完整的 APT 检查。输入在查询过程中变化、执行失败或取消时，保留客户端上次成功结果及其时间。
- **检查频率。** Remote 的自动 **Updates** 检查沿用本机 CLI 使用的 App「检查频率」和后台调度。App 运行期间，每个到期周期通过 SSH 为已配置设备发起只读 `check`，工作台关闭时也适用。将现有 Remote 模型的生命周期提升到 App，后台检查与工作台共用设备配置、并发限制和结果。「仅在我检查时」停用远端自动检查，手动 **Refresh** 和按需读取 **Installed** 继续使用现有入口。远端查询独立完成，本机 CLI 按原有条件结束本轮检查。缺失 ELF 时保留现有的显式同步确认。[本机后台调度](../../App/Sources/AppListModel.swift) · [CLI 后台检查](../../App/Sources/CLIToolsModel.swift)
- **更新传播。** 检查频率决定 Mac 何时发起 SSH 请求。VPS 仍按包状态、配置和索引有效期判断缓存是否可复用。VPS 状态改变后，客户端在相应操作下一次成功查询时取得新快照。`check` 命中缓存时保留原始 `checkedAt`，工作台继续区分查询发生时间和本机收到结果的时间。优先验证 VPS 端查询去重。若重复传输全量结果成为主要成本，再加入快照标识与条件读取，客户端缺少基线时获取全量。实时通知需要独立的长连接或推送机制，另行评估。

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
| C3 · VPS 共享查询结果 | 通过现有 SSH 入口复用同一 VPS 账户的有效快照，按现有检查频率更新 **Updates** | 工作台关闭时仍按期检查，手动模式只响应手动刷新，SSH 失败时本机 CLI 正常完成。两台 Mac 同时刷新同一操作只触发一次计算，`list` 的包记录一致，`check` 保留原始 `checkedAt`。更改 dpkg 状态、APT 索引或 pin 后重新计算，覆盖仓库过期、查询失败、跨构建不兼容和缓存目录不可写 |
| D · Remote 分组与第二后端 | [按来源汇总 Remote，并以 Fedora/DNF5 验证多来源契约](#d-remote-分组与第二个查询后端) | 旧 APT 路径继续可用，真实 Fedora 对照系统工具，Remote 共用列表和刷新路径 |
| E · 可选远端接管 | 独立提案定义授权主体、目标包、计划、确认、执行与审计 | 设备端分别授权读取、管理 CLI 和修改系统包；写操作用请求 ID 查询终态，失联显示待核实，禁止盲目重放；执行前重新验证包状态及权限 |

E 的系统包写权限和提权代理需另行评审。授予读取权限的旧客户端、SSH 可达性或设备上报的 capabilities 均不能授权写入。升级托管 CLI 可切换回原二进制；系统包事务的恢复由具体包管理器定义，不能承诺通用回滚。


## A–C2 实施记录（2026-12-08）

- A 已冻结握手 v1 和 Linux 操作 schema 1。Rust 0.2.0 保留无选择器的旧入口。Swift 用同一组真实 0.1.0 产物样本验证包身份和检查结果，识别旧端，并拒收截断、非法或无共同版本的响应。样本和复现命令见 [Linux CLI 说明](../../LinuxCLI/README.md#capability-negotiation)。
- B 的 Mac CLI 支持通过 SSH 查询已有副本，或使用客户端清单查询托管构建。显式同步按 ELF 摘要原子发布。一次操作复用一条通过系统 SSH 认证的连接，App 同步确认绑定该次发现的主机密钥与登录账户。Debian 隔离容器用 UID 1000 验证读取、主机密钥变化、取消和上传断线重试。断线时旧 ELF 的摘要仍匹配，新路径未发布。另用两台均已信任的主机验证，即使两端账户名相同且目标已装有同摘要构建，原主机的同步确认也不能用于另一主机。DMIT 实测 568 个已安装包、6 个软件源和 0 个候选更新，索引覆盖完整，前后 dpkg 状态及 APT 索引与缓存的摘要一致。
- C 在工作台加入 Remote 页签，按设备和操作保存本次 App 会话的最近一次成功结果。App 的签名资源包含上述 CI 验证过的六份 Linux CLI 0.1.0 归档。每份包独立从自己的清单选择 ELF，App 的发布渠道与 Linux CLI 渠道独立。

- 在 macOS VM 上，两个签名测试壳复用正式工作台的远程视图与模型，分别装载 stable 0.1.0 和本地验证的 0.2.0 清单。它们从无默认路由的两个 Debian SSH 端点同步和查询。双端点的同名测试包分别显示版本 1 和 2。刷新期间断开一台设备后，界面显示连接失败，并保留该设备上次成功清单及时间。
- C2 在 `c94883789` 用两台 Mac 的 `duo remote` 直连同一个 DMIT Ubuntu 24.04 x86_64 普通账户。VM 和 Mac mini 先共用 stable 0.1.0，随后仅 VM 同步 development 0.2.0。DMIT 的同一批进程采样中同时出现两个 `check`，分别执行清单指定的 ELF，首尾同时观测相隔约 8.46 秒。两个 `checkedAt` 相差约 48 毫秒，各自得到相同的 568 个已安装包，APT 检查均完整，覆盖 6 个源、0 个候选。两端用只含清单的目录重复查询及显式同步均成功，两个远端 ELF 的摘要、inode 和时间戳保持一致，确认复用了已部署的 ELF。测试账户和密钥已清理。

## C3 实施记录（2026-12-08）

- App 复用现有定时检查，由 App 持有工作台和后台共用的设备、在途查询与最近快照。自动检查只查询 Updates，托管 ELF 缺失时仍由用户显式同步。
- VPS 在同账户、同 ELF 摘要下按操作复用完整 NDJSON。缓存键核对 dpkg status 和待合并日志、有效 APT 配置以及 check 使用的软件源、pin 和索引。APT 子命令单独改写路径、缓存目录不可写或 CLI 不支持缓存时回到实时查询。
- [Linux CLI CI](https://github.com/jizhi0v0/duo-updater/actions/runs/48059247474) 在 `ecc013b05` 通过 6 个架构的 26 个发行版组合，App 随附该次产物。另以 Ubuntu 24.04 隔离数据验证 pin 和索引改动、Release 有效期跨越、失败保留上次缓存，以及不可写目录降级。
- macOS 27.2 Apple Silicon VM 和 macOS 26.7 Mac mini 并发直连同一 DMIT 普通账户，使用签名验证包内的 x86_64 CI 构建。两份 list 的 568 条包记录一致，check 字节一致，共用 `2026-12-08T12:35:01.220406050Z`，6 个软件源覆盖完整，0 个更新候选。CI 集成测试用实际 dpkg 调用次数验证每次冷缓存只有一次计算。0.1.0 仍可并存并返回各自的实时检查时间。
- mini 和 VM 的签名 App 都验证了手动模式不发起后台查询，以及工作台关闭时按 5 分钟设置启动后台检查并生成 VPS 快照。VM 的验证包隔离了钥匙串名称，并在配置一个不可达 SSH 目标的同一轮完成了 52 个本机 CLI 工具的检查流程。mini 也实测并发 SSH 失败时，本机 Codex 版本检查正常完成。

## D. Remote 分组与第二个查询后端

### 接手基线

`121dab278` 已交付顶层 Remote 页签、逐主机查询、显式同步托管 ELF 和 APT 快照缓存。另有一次手动刷新并行查询 Installed 和 Updates 的本地试用改动，已经在两台 Mac 安装，并通过隔离 SSH 验证。该改动仍在本地工作树，本分支上的 D 方案提交只包含计划。接手时先核对工作树中的 [`RemoteLinuxWorkbenchModel.refresh`](../../App/Sources/RemoteLinuxWorkbench.swift) 和 [`RemoteLinuxClient.queryManaged`](../../DuoUpdaterCore/Sources/DuoUpdaterCore/RemoteLinux/RemoteLinuxClient.swift)，有原型时沿用其一次认证和握手、各操作完成即发布的流程。后台继续只做 `check`。

### D1 · 用现有 APT 数据交付分组

- 保留 **Remote** 与本机 **CLI** 同级。Remote 默认按软件来源汇总，提供「全部主机」和单主机筛选。每行标明主机，同名条目各自保留。已安装项和更新候选合并在同一列表，候选显示在对应条目上，并沿用 CLI 的更新优先排序、搜索和详情交互。合并时采用来源定义的条目 ID，`check` 返回而当前 `list` 快照尚未包含的候选也可显示。
- 对照 [`WorkbenchWindowView.cliEntries` 和 `cliListView`](../../App/Sources/WorkbenchWindowView.swift)，复用 [`SidebarList`](../../App/Sources/SidebarList.swift) 和 [`HomebrewGroupHeader`](../../App/Sources/HomebrewGroupHeader.swift) 的折叠、选择和滚动行为。现有 APT 返回已足够交付这一阶段。主机添加、SSH 别名、身份文件、主机身份验证和显式同步放在主机配置，沿用现有设备记录。
- 刷新所选主机范围，每台主机独立执行和报错。读失败时保留最近成功结果及时间。「未发现更新」要求当前范围内支持检查的来源都已成功完成，且候选总数为零。权限问题、缺索引和暂不支持检查的来源有各自的状态。

### D2 · 由远端报告查询来源

- 在 [`LinuxPackageProtocol.swift`](../../DuoUpdaterCore/Sources/DuoUpdaterCore/RemoteLinux/LinuxPackageProtocol.swift) 和 [`LinuxCLI/src/main.rs`](../../LinuxCLI/src/main.rs) 约定带版本的来源目录。远端 CLI 报告当前账户下已探测且受支持的来源、稳定的来源 ID、用于展示的分组、各操作及其 schema。Mac 按分组汇总，主机仍是认证、刷新和错误隔离的单位。
- 新查询按来源定向，例如 `list|check --source <id> --json --schema 2`。响应注明来源和操作。工作台行键使用设备 UUID、来源 ID 和来源内的条目 ID，快照按设备、来源、操作保存并绑定经过验证的 SSH 主机密钥和账户。各来源负责识别条目、比较版本和选择候选，共享协议只表达名称、已安装版本、候选版本和检查完整性等可共用的语义。APT 的 pin、Release 和索引证据留在 APT 格式中。
- Swift 客户端先支持旧 APT 和新来源目录。保留握手 v1、明确识别的 0.1.0，以及 APT 无来源选择器的命令和 schema 1。按来源公布 `list` 和 `check` 能力，只支持 `list` 的来源仍可显示清单。手动刷新复用一条认证连接并逐项发布，来源或操作失败时只影响对应结果。继续保留远端 `checkedAt` 和本机 `receivedAt`。
- [`cache.rs`](../../LinuxCLI/src/cache.rs) 继续执行 APT 输入指纹和过期规则。多来源的缓存区分 ELF、来源、操作和 schema，只有能够可靠核验本机查询输入和有效期的来源才复用快照。

### D3 · 在 Fedora/DNF5 上验证第二个来源

- [`RemoteLinuxClient.selectedBuild`](../../DuoUpdaterCore/Sources/DuoUpdaterCore/RemoteLinux/RemoteLinuxClient.swift) 目前把 `dpkg --print-architecture` 作为 ABI 探测的一部分。将启动探测与包管理器分开。先使用经过实机验证的 Linux 用户态架构证据匹配签名清单中的 ELF，保留现有受支持的 64 位内核配 32 位用户态组合，再由启动后的 CLI 探测来源。显式同步仍绑定主机身份、账户和构建摘要。
- 先在真实 Fedora 上采集已装 RPM、本地仓库缓存的候选和缓存缺失样本，据此提取 APT、DNF 共用的最小查询入口。DNF 保留 RPM epoch、release 和架构，同名同架构的并存版本各有条目 ID。以普通用户离线对照系统工具，确认查询前后的包数据库及系统包管理器缓存一致。指向受支持 DNF 实现的 `yum` 归同一来源。经典 Yum 和 DNF4 按自己的实测结果分别声明支持。[Red Hat 的 Yum 兼容说明](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/managing_software_with_the_dnf_tool/con_software-management-tools-in-red-hat-enterprise-linux-9_managing-software-with-the-dnf-tool)
- Rust 写端和 Swift 读端共用样本。放行至少覆盖真实 Debian/APT 与 Fedora/DNF5、同主机多来源、跨主机同名条目、仅支持 `list`、无共同 schema、截断、一个查询失败时另一项照常发布，以及后台只检查更新。以窄侧栏和搜索验证分组、主机标识与键盘选择。

远端 Homebrew 和手装工具各自接入已经验证的发现方式和版本来源后，即可复用同一套分组。D 的交付范围为已安装清单和可用更新检查。
