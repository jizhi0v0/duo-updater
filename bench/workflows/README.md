# Coding and review workflows · 编码与审查工作流

[中文](#中文) · [English](#english)

## English

Start bounded changes with GPT-6.3 Astra Low. For independent review, use a fresh context and ask for a concrete counterexample. Check it before changing the code. Delegate when separate work can proceed concurrently and someone can verify the combined result. This is a practical default with limited evidence.

| Experiment | Design | Observed outcome |
|---|---|---|
| Model and workflow | Five configurations on three tasks, two configurations on three extra tasks, one Persistent run | 22/22 passed common tests, 19/22 passed blind judgment, 18/22 passed the original expanded decision (11/15 core, 6/6 extra, 1/1 Persistent) |
| Delegation and review | Six workflows across three tasks, one run per cell | Frozen automated checks rose from 17/18 to 18/18. Blind judgment accepted five final outputs. Strict adjudication accepted three, or four with the disputed rounding case relaxed |
| Timing of contract checks | Three paired tasks with the same model and continuous context per run | Both orders passed automated checks 3/3. Follow-up probes found the same boundary failure in both versions of one task |

Only one first-round run actually delegated. The GPT-6.2 Astra Low lead used two Sol workers with overlapping activity and was the only configuration to pass the differentiating task after extra checks. The delegation instructions and execution settings varied. This does not isolate a model effect. The second round distinguished permission from required delegation. Optional delegation did not reliably produce collaboration.

A later audit identified a missed boundary case in five of six final solutions on one second-round task. None of the five relevant reviews flagged it. A separate review-driven change introduced an accounting error. Preserve original scores alongside later findings. Exercise sibling inputs, verify read-only behavior and check persisted results. The third round gives no reliable reason to require formal contract checks before implementation.

Counts refer to runs on a small set of repeated tasks. The acceptance rules differ across rounds. No pooled win rate or subscription-efficiency estimate follows. Only methods and aggregate outcomes are published.

## 中文

范围明确的改动可先用 GPT-6.3 Astra Low。独立审查使用新上下文，要求给出具体反例，核实后再改代码。有独立可并行的工作并且能验收集成结果时再委派。这是有限证据下的实用选择。

| 实验 | 设计 | 观察结果 |
|---|---|---|
| 模型与工作流 | 5 组各做 3 题，另有 2 组各做 3 道追加题，Persistent 单次 | 统一测试通过 22/22，匿名评判通过 19/22，按原追加裁决通过 18/22（核心 11/15，追加 6/6，Persistent 1/1） |
| 委派与审查 | 6 种流程各做 3 题，每格一次 | 冻结自动验收从 17/18 升至 18/18。终版匿名评判通过 5 份，严格裁决通过 3 份，放宽有争议的舍入条件后为 4 份 |
| 契约检查时机 | 3 道配对题，同一模型，每次运行内上下文连续 | 两种顺序自动验收各过 3/3。追加验证在同一道题的两个版本上发现相同边界缺陷 |

首轮仅一次实际委派。GPT-6.2 Astra Low 主控使用两名活动时间重叠的 Sol 协作者，只有该组合在追加检查后通过了拉开差距的题目。委派指令和执行设置不同，无法单独归因于模型。第二轮区分了允许委派与强制委派，允许委派时并未稳定触发协作。

后续审计发现第二轮某题六份终版中五份存在同一边界缺陷，相关的五次审查均未指出。另一次按审查建议修改引入了统计错误。应同时保留原成绩和追加发现，检查相邻输入、只读行为与实际落盘结果。第三轮不足以支持强制将正式契约检查前置。

少量任务重复执行，轮间验收口径有别，不合并计算胜率，也无法推算订阅额度效率。公开内容仅含方法与汇总结论。
