# 暂缓的 Awesome Mac 候选

[这一批](README.md)合入 10 个应用。这里保留 2026 年 12 月 30 日暂停时的进度。所有候选均来自对 [Awesome Mac](https://github.com/jaywcjlove/awesome-mac/tree/4e5760924b383a687951d89e1560ad8babdd4850) 的筛查。下列实测使用较早、范围更大的试验构建。合并版本未加入下列应用的规则。后续接入需要重新确认发布版本、签名和实际行为。

## 原清单中尚未完成验收的 40 个应用

下表按应用去重。已核对所有目标版的应用包、版本来源和更新说明。“CLI 两轮”包括关闭时升级与恢复，以及运行时升级、重启与复扫。“自动”和“手动”分别表示工作台开启自动重启和关闭自动重启后再点击重新启动。只列出完整通过的场景。没有通过记录的项目中，有些尚未执行，具体异常单独列出。

### Sparkle 与发布说明（7 个）

| 应用 | 抽查版本 | 已通过的升级场景 | 待验证 |
|---|---|---|---|
| [Gzyms](https://github.com/zalewskigrzegorz/gzyms/releases) | 0.5.0 → 0.6.0 | CLI 两轮，工作台关闭 | 工作台自动、手动。 |
| [Helmr](https://github.com/neelrocketbots/helmr/releases) | 0.9.2 → 0.10.0 | CLI 两轮，工作台关闭、自动 | 工作台手动。0.1.0 没有可用更新来源，联网后仍为未知。 |
| [Imark](https://github.com/migsilva89/imark/releases) | 0.9.0 → 0.10.0 | CLI 两轮，工作台关闭、自动 | 工作台手动。0.1.0 无 Sparkle 的 GitHub 路径还需单独验证。 |
| [LokalBot](https://github.com/stevyhacker/LokalBot/releases) | 0.16.3 → 0.18.0 | CLI 两轮，工作台关闭 | 工作台自动、手动。0.18.0 启动可能出现系统钥匙串提示，取消后才能确认启动完成。 |
| [Qampanion](https://github.com/qampanion/qampanion/releases) | 0.0.83 → 0.0.84 | CLI 两轮，工作台关闭、自动 | 工作台手动。另测过 0.0.77 → 0.0.78 → 0.0.84，再恢复到 0.0.78。 |
| [RamDock](https://github.com/simonsruggi/RamDock/releases) | 1.0.0 → 1.1.1 | CLI 两轮 | 工作台三种状态。原目标 1.1.0 验收中变为 1.1.1。已重验 CLI 和新版说明，旧版的说明与工作台需按新版本重验。 |
| [Volant](https://github.com/mysticcoders/volant/releases) | 0.4.16 → 0.4.17 | CLI 两轮，工作台关闭 | 工作台自动、手动。部分暂存目录无读取权限，无法排除厂商预下载。 |

### GitHub 正式版（33 个）

| 应用 | 抽查版本 | 已通过的升级场景 | 待验证 |
|---|---|---|---|
| [AI Token Bar](https://github.com/serefkaynak/AITokenBar/releases) | 1.34 → 1.35 | — | CLI 两轮，工作台三种状态。 |
| [Back to Bug](https://github.com/skarpovdev/backtobug/releases) | 0.4.0 → 0.5.0 | — | CLI 两轮，工作台三种状态。 |
| [Blink](https://github.com/megootronic/Blink/releases) | 1.1 → 1.2 | — | CLI 两轮，工作台三种状态。 |
| [Clipsa](https://github.com/mordamax/clipsa/releases) | 0.1.6 → 0.1.7 | — | CLI 两轮，工作台三种状态。 |
| [Deckle](https://github.com/Kelvanic/deckle/releases) | 2.0.0 → 2.1.0 | — | CLI 两轮，工作台三种状态。 |
| [DiskWise](https://github.com/DreamOfXM/diskwise/releases) | 2.4.2 → 2.4.3 | — | CLI 两轮，工作台三种状态。 |
| [Explorer for Mac](https://github.com/vp-k/explorer-for-mac/releases) | 1.3.0 → 1.3.1 | — | CLI 两轮，工作台三种状态。 |
| [FinchGram](https://github.com/FinchGram/FinchGram/releases) | 0.9.4 → 0.9.5 | CLI 关闭与恢复 | CLI 运行与重启，工作台三种状态。运行中升级在钥匙串提示处停住。取消提示后只单验了启动，尚未重做完整交接。 |
| [GitHalo](https://github.com/chobitsX/githalo/releases) | 0.10.21 → 0.10.22 | CLI 两轮 | 工作台三种状态。 |
| [Glowbar](https://github.com/Kombuchelada/glowbar/releases) | 1.2.0 → 1.3.0 | — | CLI 两轮，工作台三种状态。 |
| [Grux](https://github.com/dotcomjack/grux/releases) | 3.3.1 → 3.4.0 | — | CLI 两轮，工作台三种状态。 |
| [Heres](https://github.com/trenchrun/heres/releases) | 0.3.0 → 0.3.1 | — | CLI 两轮，工作台三种状态。0.1.0 还有 tar.gz，未核实该版本与当前发布方的签名连续性。 |
| [Kagan](https://github.com/kagan-sh/kagan/releases) | 0.31.0 → 0.33.0 | CLI 两轮 | 工作台三种状态。缩短测试路径后 CLI 通过。0.33.0 的通信路径长 103 字节时可重启，104 字节时退出。 |
| [LangSwitcher](https://github.com/reg2005/langSwitcher/releases) | 1.0.0 → 1.1.0 | — | CLI 两轮，工作台三种状态。 |
| [LiveBridge](https://github.com/getLiveBridge/LiveBridge/releases) | 0.6.8 → 1.0.0 | — | CLI 两轮，工作台三种状态。 |
| [LogoLight](https://github.com/Ark0N/LogoLight/releases) | 1.4.0 → 1.4.1 | — | CLI 两轮，工作台三种状态。 |
| [MacDirStat](https://github.com/phalladar/MacDirStat/releases) | 0.5.0 → 0.5.1 | — | CLI 两轮，工作台三种状态。 |
| [Meeting Me](https://github.com/Zonghang-FU/Meeting-Me/releases) | 3.1 → 3.1.1 | — | CLI 两轮，工作台三种状态。 |
| [MemStats](https://github.com/sown-oss/MemStats/releases) | 1.3.2 → 1.4.0 | — | CLI 两轮，工作台三种状态。 |
| [MirrorAct](https://github.com/sopitz/MirrorAct/releases) | 0.6.0 → 0.7.0 | — | CLI 两轮，工作台三种状态。 |
| [NotchOTP](https://github.com/Photon94/NotchOTP/releases) | 0.3.0 → 0.3.1 | — | CLI 两轮，工作台三种状态。 |
| [OffPDF](https://github.com/McanKul/offpdf/releases) | 0.5.1 → 0.6.0 | — | CLI 两轮，工作台三种状态。 |
| [OpenClean](https://github.com/leoAnimesh/OpenClean/releases) | 0.6.0 → 0.7.0 | — | CLI 两轮，工作台三种状态。 |
| [Papr](https://github.com/l0ng-ai/papr/releases) | 0.16.0 → 0.16.1 | — | CLI 两轮，工作台三种状态。另有带 beta 后缀的历史安装包，需确认发行轨道。 |
| [PasteBar](https://github.com/PasteBar/PasteBarApp/releases) | 0.7.0 → 0.8.0 | — | CLI 两轮，工作台三种状态。 |
| [Pixtamer](https://github.com/heysidhant/pixtamer/releases) | 0.1.0 → 1.0.0 | — | CLI 两轮，工作台三种状态。 |
| [Plays](https://github.com/velocityzen/Plays/releases) | 0.11.0 → 0.12.0 | — | CLI 两轮，工作台三种状态。 |
| [Scratch](https://github.com/erictli/scratch/releases) | 0.10.0 → 1.0.0 | — | CLI 两轮，工作台三种状态。需区分早期 beta 与正式发行，实包抽查的 0.1.0-beta 未通过公证核验。 |
| [ShinyMac](https://github.com/pballada/shinyMac/releases) | 0.4.0 → 0.5.0 | — | CLI 两轮，工作台三种状态。 |
| [Sidelight](https://github.com/second-light/Sidelight/releases) | 1.4.3 → 1.5.0 | — | CLI 两轮，工作台三种状态。 |
| [Wavefunction](https://github.com/stoyan-stoyanov/wavefunction/releases) | 0.11.0 → 0.12.0 | CLI 两轮 | 工作台三种状态。 |
| [WellSnap](https://github.com/hashtriton/wellsnap/releases) | 0.3.8 → 0.3.9 | — | CLI 两轮，工作台三种状态。 |
| [Whisk](https://github.com/nathan-poncet/whisk/releases) | 1.0.6 → 1.0.7 | — | CLI 两轮，工作台三种状态。 |

## 清单之外另行暂缓的候选

筛查时还遇到以下情况。它们不在上述 40 个应用之内。有些需要补充发布路径或识别条件，有些在实包安装、进程交接或退出时未通过验证。表中观测只针对所测版本。

| 应用 | 此次停下的位置 |
|---|---|
| [UsageSwitch](https://github.com/deximple/usageswitch/releases) | 1.5.0 没有更新地址，2.6.4 已能通过 Sparkle 检测。厂商将同一标识的 [2.2.0](https://github.com/deximple/usageswitch/releases/tag/v2.2.0) 标为预发布，版本号没有后缀。给所有缺少地址的副本填入正式地址前，需要先识别这类副本。 |
| [JoeBro](https://github.com/joexk1/JoeBro/releases) | 1.8.0 → 2.0.0 必须单独确认跨主版本安装。确认后更新文件请求返回 HTTP 404，无法完整验收。 |
| [Flock](https://github.com/baahaus/flock/releases) | 同名 Homebrew 条目指向另一款通讯工具，版本对比触发警告。需要先区分两者，避免把外部版本差异解释成该应用落后。 |
| [OwnNotes](https://github.com/nks-hub/ownnotes/releases) | 0.3.7 → 0.3.8 的重启窗口中，旧进程出现 EXC_BAD_ACCESS 崩溃报告。新进程存活不能证明旧进程正常退出。 |
| [Footbridge](https://github.com/mrahmadt/footbridge/releases) | 0.3.0 → 0.3.1 关闭安装通过，但重启后的观察窗口内应用目录或进程再次改变，未证实最终生效的是同一份安装。 |
| [Listenjar](https://github.com/listenjar/app/releases) | 0.3.45 → 0.3.46 替换后观察到重启状态再次变化。一次落盘成功不足以确认两套更新流程不会互相干扰。 |
| [Paste It!](https://github.com/yipeng-git/paste-it/releases) | 0.2.13 启动后出现 5,992,849 字节的候选暂存文件，与整包大小相同。未获得可排除厂商下载干扰的运行中样本。 |
| [cctop](https://github.com/st0012/cctop/releases) | 0.21.3 启动后出现 3,726,692 字节的候选暂存文件。需先确认它的完成标记与退出安装时序。 |
| [Pilot](https://github.com/banozz0/pilot/releases) | 1.9.0 → 1.9.1 写入后，原进程在主动重启前已不在。需要区分应用自行退出、厂商重启和异常终止。 |
| [WandelBar](https://github.com/alexiosus/WandelBar/releases) | 0.2.0 → 0.3.0 后正常重启请求未完成。需先验证窗口阻止退出时用户可以安全处理的路径。 |
| [Loadout](https://github.com/migsilva89/loadout/releases) | 0.8.0 → 0.8.1 的运行中重启未通过。另需处理说明中残留的页面样式。 |
| [SnipTick](https://github.com/SoaringLabs/SnipTick/releases) | 试启时同一可执行路径出现两个进程。当前样本未能确认两者的职责及重启后各自的归属。 |
| [Trace](https://github.com/lxyeternal/Trace/releases) | 试启后标准退出请求未能让旧进程及时退出。未强杀进程来完成升级。 |
| [AMR](https://github.com/1orgar/amr/releases) | 试启后正常退出未完成。旧进程仍在时无法证明升级后的运行状态。 |
| [IconCraft](https://github.com/gshipman223/IconCraft/releases) | 试启后正常退出未完成。需区分窗口关闭与应用真正结束。 |
| [Dimly](https://github.com/Punshnut/macos-dimly/releases) | 1.0 包内地址在本次返回 HTTP 404，2026.5.1 使用不同的仓库地址。需要先验证旧地址迁移后的下载内容和退出行为。 |
| [OpenClicky](https://github.com/prasanthsasikumar/openclicky/releases) | 0.2.0 与 0.5.0 抽样包不带更新地址，未通过 Gatekeeper。0.15.2 已有 Sparkle。未启动前两份包，也未放宽校验。 |
| [LyricGlow](https://github.com/ateymoori/lyricglow/releases) | 0.1.4 与 0.7.0、0.8.0 的签名情况不同，早期包未通过公证核验。没有跨团队替换的授权依据。 |
| [KChess](https://github.com/ketansingrole/KChess/releases) | [厂商的发布流程](https://github.com/ketansingrole/KChess/blob/v2026.12.2/docs/releasing.md#L56-L63)让 2026.10.15 及以前的 Electron 版本先升至 2026.11.4 再到新版。直接按最新版本替换会跳过配置迁移。 |
