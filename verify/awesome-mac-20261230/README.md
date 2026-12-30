# Awesome Mac 直装版验收

本次从 [Awesome Mac 固定版本](https://github.com/jaywcjlove/awesome-mac/tree/4e5760924b383a687951d89e1560ad8babdd4850) 中选取 10 个应用。6 个使用 Sparkle，4 个使用 MyGo。它们的常用直装版原本就能检测到更新。本次补充可展开的结构化发布历史和定期检查，并修复以下 5 条可直接升级的旧版路径。Perch 的早期版本另需一次手动迁移。

- Keyameleon 和 Seven 的历史包内地址已经失效或停止更新。只替换已核对的旧地址，保留其他地址。
- SpotAsk 早期包缺少更新地址。补充 arm64 地址，保留包内已有的地址。
- Cleanzo 和 CurlGo 最初没有 MyGo。匹配 GitHub 正式版的 arm64 DMG，过滤同版本的其他资产。更新后由新版内置的 MyGo 清单继续检测。

[Perch](../../docs/app-audits/app-perch-mac.md) 的前三个正式版缺少更新地址。现在也能检测到新版。0.4.0 之前的 19 个正式版都没有可匹配的签名团队，需手动安装一次签名版。

原计划中其余 40 个应用和筛选时另外暂缓的 19 个候选见[未接入清单](deferred.md)。这些应用未加入本次发布规则。

## 常用直装版

每个应用使用官方发行的不同版本。✓ 表示已完成操作并核对结果，— 表示该样本未执行这一项。每行的说明版本数来自更新前副本的生产来源链。应用名链接到相应的实包和渠道审计。

| 应用 | 版本 | 检测源 | CLI 关闭并恢复 | CLI 运行并重启 | 工作台 关闭 / 自动 / 手动 | 说明版本数 |
|---|---|---|---|---|---|---:|
| [AgentLens](../../docs/app-audits/io-github-amlun-agentlens.md) | 0.3.0 → 0.3.1 | MyGo | ✓ | ✓ | ✓ / ✓ / ✓ | 5 |
| [Cleanzo](../../docs/app-audits/com-cleanzo-app.md) | 0.7.0 → 0.7.1 | MyGo | ✓ | ✓ | ✓ / ✓ / ✓ | 30 |
| [CresoEdit](../../docs/app-audits/dev-cresoedit-app.md) | 4.5.0 → 4.6.0 | Sparkle | ✓ | ✓ | ✓ / ✓ / ✓ | 40 |
| [CurlGo](../../docs/app-audits/com-echovic-curlgo.md) | 0.2.1 → 0.2.2 | MyGo | ✓ | ✓ | ✓ / ✓ / ✓ | 5 |
| [Keyameleon](../../docs/app-audits/dev-fedemas-keyameleon.md) | 0.9.0 → 0.10.0 | Sparkle | ✓ | ✓ | ✓ / ✓ / ✓ | 23 |
| [Perch](../../docs/app-audits/app-perch-mac.md) | 0.5.5 → 0.5.6 | Sparkle | ✓ | ✓ | ✓ / ✓ / ✓ | 35 |
| [Seven](../../docs/app-audits/com-crissun-seven.md) | 0.24.0 → 0.24.1 | Sparkle | ✓ | ✓ | ✓ / ✓ / ✓ | 20 |
| [SpotAsk](../../docs/app-audits/com-spotask-app.md) | 0.3.3 → 0.3.4 | Sparkle | ✓ | ✓ | ✓ / ✓ / ✓ | 16 |
| [Sweep](../../docs/app-audits/app-amlun-sweep.md) | 0.11.0 → 0.12.0 | MyGo | ✓ | ✓ | ✓ / ✓ / ✓ | 12 |
| [VoxCarrel](../../docs/app-audits/app-voxcarrel-VoxCarrel.md) | 1.2.2 → 1.3.0 | Sparkle | ✓ | ✓ | ✓ / ✓ / ✓ | 9 |

## 五条旧版路径

| 应用 | 版本 | 检测源 | CLI 关闭并恢复 | CLI 运行并重启 | 工作台 关闭 / 自动 / 手动 | 说明版本数 |
|---|---|---|---|---|---|---:|
| [Cleanzo](../../docs/app-audits/com-cleanzo-app.md) | 0.1.0 → 0.7.1 | GitHub → MyGo | ✓ | ✓ | ✓ / ✓ / ✓ | 30 |
| [CurlGo](../../docs/app-audits/com-echovic-curlgo.md) | 0.1.0 → 0.2.2 | GitHub → MyGo | ✓ | ✓ | ✓ / ✓ / ✓ | 5 |
| [Keyameleon](../../docs/app-audits/dev-fedemas-keyameleon.md) | 0.1.0 → 0.10.0 | Sparkle | ✓ | ✓ | ✓ / ✓ / ✓ | 23 |
| [Seven](../../docs/app-audits/com-crissun-seven.md) | 0.16.8 → 0.24.1 | Sparkle | ✓ | ✓ | ✓ / ✓ / ✓ | 20 |
| [SpotAsk](../../docs/app-audits/com-spotask-app.md) | 0.2.3 → 0.3.4 | Sparkle | ✓ | ✓ | ✓ / ✓ / ✓ | 16 |

## Intel 副本补充验证

| 应用 | 版本 | 检测源 | CLI 关闭并恢复 | CLI 运行并重启 | 工作台 关闭 / 自动 / 手动 | 说明版本数 |
|---|---|---|---|---|---|---:|
| [SpotAsk](../../docs/app-audits/com-spotask-app.md) | 0.2.3 Intel → 0.3.4 | Sparkle | ✓ | — | — | — |
| [SpotAsk](../../docs/app-audits/com-spotask-app.md) | 0.3.3 Intel → 0.3.4 | Sparkle | ✓ | — | — | — |

两个额外的 SpotAsk Intel 副本均在关闭时更新为原生 arm64 版本。启动新版、确认 Launch Services 报告启动完成并保持至少 10 秒，退出后恢复原版。运行这两个样本的 macOS 27.2 VM 没有 Rosetta，未运行旧 Intel 进程。它们没有计入 10 个应用或 5 条旧版路径。

## 实包操作与复验

首轮在 macOS 27.2 和 27.3 的 Apple Silicon VM 上使用同一份签名 Release 构建。表中 CLI 升级在 27.2 上运行。工作台结果按每次实际使用的系统版本记录。第三方应用、备份和测试目录均隔离。未修改第三方包内的版本、签名或更新配置。更新源和 CLI 源码摘要由 `duo verify --source-digest` 生成，为 `c6d11382c595960acc4dd2bc0bc66d67b163ab358996d30a113d4c38b3f58c1f`。

1. 取审计中列出的旧版和目标包，执行 `check-bundle.sh --diff`。先核对版本、build、Bundle ID 和开发者团队。安装前后均以 `codesign --verify --deep --strict` 及 Gatekeeper 检查签名与公证。
2. 用 `duo check <Bundle ID> --all --json` 定位唯一副本和待更新版本，再执行 `duo install <路径> --route <sparkle 或 vendor> --yes --json`。应用关闭时，确认发生原位替换且没有被打开。复扫为最新后执行 `duo backups restore <路径> --yes --json`，复核旧版本、build、签名和原更新地址。
3. 另取旧包并启动。检查可读缓存、容器与支持目录中有无新出现的候选安装包。运行中执行安装，确认旧进程仍在，执行 `duo restart <路径>`。检查原进程及已记录的附属进程退出，新进程从原路径完成启动，至少 10 秒内没有版本回退或二次替换。复扫最新状态与备份。
4. 通过工作台「更新」按钮分别验证三种情况。关闭的应用保持关闭至少 4 秒。运行中自动重启时检查旧进程退出和新进程完成启动。禁用自动重启时观察原进程保留至少 10 秒，再点击「重新启动」。两种重启都观察新进程至少 10 秒。每次核对安装日志、版本、应用目录编号、签名和备份。
5. 在 macOS 27.3.1 的 Apple Silicon Mac 上，从外接盘单独检查同一批 15 个旧副本和 10 个目标版。比对下载摘要和签名，用 `channel-verify <应用> --expect stable` 核对生产来源链、版本和更新说明首项。未在实体机安装或启动这些第三方应用。

[分项收据](receipts.json)包括 32 轮 CLI 操作（关闭 17、运行 15）和 45 轮工作台操作。`fullBytes` 是完整安装包大小，`cli.*.bytes` 是该次下载量。`swapSeconds` 从点击前最后一次核对起算。`observationSeconds` 记录替换后进程保持预期状态的时间，手动重启一栏记录的是点击重新启动之前的等待。

## 同步主分支后复验

主分支随后更新了 Claude、Gemini 及工作台 CLI 分组。这一轮的 10 个应用规则保持不变。重新生成的签名 Release 构建源码摘要为 `f01ccf411c3ac7332a12f0a32d047702d652519c78e579a958bd1bc055f111cf`。在 macOS 27.3 VM 上再次执行 15 次 CLI 关闭更新与恢复、15 次工作台关闭更新，核对每一条路径的版本、来源、签名、备份及发布说明。另对 6 条 Sparkle 常用路径、3 条 Sparkle 旧版路径和 4 条 MyGo 常用路径重复了 CLI 运行中更新与重启。两条 GitHub 旧版路径的首轮运行中升级和工作台两种重启见上表。重复操作的 CLI 下载量与首轮一致。对应数据在[分项结果](receipts.json)的 `retested` 中单列。19 项来源检查及 2 个 GitHub 整包检查也已重跑。

Cleanzo 0.7.0 通过 MyGo 增量升级后，工作台的 MyGo 复扫超时，继而由 GitHub 确认已是 0.7.1。首次在目录替换后查询时安装尚未完成，备份还不可见。安装日志确认完成后重新查询，0.7.0 备份已可用，目录编号和新版本没有再次改变。独立的 CLI 复扫仍由 MyGo 确认 0.7.1。此例按一次升级计数，记录首次观察到替换的时间和再次核对的时间。

macOS 27.2 VM 在补测时失去控制连接。上表只计入已导出并核对过的完整记录，未计入中断的尝试。重启后临时目录已清空，无法补查该轮系统诊断报告。macOS 27.3 的重启验收另按时间窗口和进程核对了可读的诊断报告。

## Perch 签名迁移与双来源复验

在 macOS 27.3 VM 核对了 Perch 全部 35 份正式版 ZIP。前三份没有更新地址。0.3.1 至 0.3.16 已有当前的 Sparkle 地址和公钥，但与前三份一样没有签名团队。旧规则在 0.3.16 上会提供原位更新，下载后因身份变化而拒绝替换。现在缺少地址的副本也能查到新版，0.4.0 以前的副本需先手动安装一次签名版。

[补测记录](followup.json)中的 `baseline` 是改动前的抽样对照。补上版本限制后，在工作台提示本地化前先完成了 8 次 CLI 更新，见 `priorToLocalization`。最终签名版的来源和 CLI 源码摘要为 `a217969fe1aed9f867cf7cb443cb979103480a9b146ec2d667464e13f1829aad`，本轮另做了以下检查。

- Perch 前 19 份副本分别联网和断网运行检查及安装命令。联网时都能发现 0.5.6，路由为 `manual`，安装跳过。断网时都没有安装条目。两组均未改写副本或生成备份。工作台对 0.1.0 和 0.3.16 均显示 Sparkle、目标版本和「Reveal in Finder」，未提供一键更新。
- 从 Perch 0.4.0 和 0.5.5 升级至 0.5.6。每份都在 CLI 测试关闭更新与恢复、运行中更新与重启，在工作台测试关闭更新、自动重启和手动重启。
- Cleanzo 和 CurlGo 各取 0.1.0 和带 MyGo 的上一版。四份都复验了两种 CLI 更新和工作台关闭更新。早期副本走 GitHub，带有内置清单的副本优先使用 MyGo。升级后 CLI 复扫均由 MyGo 确认已是最新版。

以上补测的成功升级为 8 次初验、12 次最终版 CLI 和 10 次最终版工作台操作。加上前两轮的 77 和 43 次，共 150 次实际升级，包含同一路径的复验。手动提示、失败保护和仅检查来源的操作均另计。

## 来源检查与下载量

加入 Perch 缺失地址的规则后，`duo verify` 的 20 项检查包括 10 个发布说明来源、4 个 Sparkle 地址、4 个 MyGo 清单和 2 个 GitHub 规则。`duo verify-install --full` 在 VM 核对了 6 个 Sparkle 完整安装包（120,930,822 字节），在实体机外接盘核对了 2 个 GitHub 包（15,589,363 字节）。没有警告或跳过。MyGo 清单另计，安装与签名通过真实更新核对。

共核对 252 条公开发布记录。其中 50 条标为预发布，另有 2 条属于 CurlGo 的独立 CLI。Cleanzo 和 CurlGo 共有 36 条匹配正式标签的发布记录。其中 20 条各自匹配唯一的现行文件名，另外 16 条使用以前的命名。详见对应审计。历史记录的比对没有计入升级次数。

以下三个常用旧版实测下载了增量，关闭和运行中两次的字节数相同。

| 应用 | 旧版 | 整包字节数 | 实际下载字节数 |
|---|---|---:|---:|
| Seven | 0.24.0 | 4,013,289 | 747,582 |
| Cleanzo | 0.7.0 | 11,595,455 | 98,820 |
| CurlGo | 0.2.1 | 7,277,133 | 1,450,399 |

GitHub 的匿名请求额度耗尽时，部分工作台详情无法显示版本说明。额度恢复后，在工作台详情中逐个核对了这 15 条路径的目标版本。收据中的 `visibleReleaseVersion` 仅标记该轮实际看到的版本。

## 拒绝、跳过和不写入的情况

首轮在联网 VM 内用签名版 CLI 逐个指定真实副本，执行 `check --all` 和按渠道筛选的 `install --yes`。逐项比较操作前后的目录编号、文件内容、符号链接和备份。下表的“无计划”表示没有安装条目。

| 应用 | 版本 | 条件 | 检测 | 安装 |
|---|---|---|---|---|
| AgentLens | 0.3.0 | 仅允许 sparkle | 有新版 | 无计划 |
| CresoEdit | 1.0.0 | 跨主版本未单独确认 | 有新版 | 跳过 |
| Keyameleon | 0.1.0 | 仅允许 vendor | 有新版 | 无计划 |
| Perch | 0.1.0 | 首轮未配置来源 | 来源未知 | 无计划 |
| Seven | 0.16.8 | 仅允许 vendor | 有新版 | 无计划 |
| SpotAsk | 0.1.0 | 没有 Team ID | 有新版 | 跳过 |
| SpotAsk | 0.3.4 | 已是最新 | 已是最新 | 无计划 |

CresoEdit 1.0.0 → 4.6.0 还验证了交互确认。批量同意跳过跨主版本，单独拒绝时返回 `declined`。单独确认后，旧版没有 Team ID，新包已有开发者签名，Duo 拒绝替换。三次操作后旧包内容、目录编号和备份都没有改变，未启动该旧版。

另在断网的 macOS 27.3 VM 中，用首轮的签名 Release 版 CLI 检查同一组 15 个旧副本。检测报告网络离线，安装未生成条目。目录编号、各文件的 SHA-256 和备份列表保持不变。签名、公证及实际升级在联网环境单独验证。

[首轮未写入检查](guards.json)保留修正前的结果。Perch 的最终行为见[签名迁移复验](followup.json)。未写入检查不计入成功升级次数。

## 验收边界

- 运行中使用空闲应用。未测试已打开的文档、登录、正在进行的任务、硬件、外部服务或用户数据库的恢复。应用包恢复不会回滚用户数据。
- 暂存检查仅覆盖观测窗口内有读取权限的候选目录。本次未预置更新包，未新增对厂商暂存包的读取或复用。
- 商店归属和非正式轨道的保护使用固定样本验证，未在真实账号上购买或切换渠道。新规则的首次来源检查不能证明跨日连续性。
