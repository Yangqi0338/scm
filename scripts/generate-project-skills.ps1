[CmdletBinding()]
param([string]$ProjectRoot = (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)))
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath $ProjectRoot).Path
$targets = @(
    Get-Item (Join-Path $root 'Base/common/ddd') -ErrorAction SilentlyContinue
    Get-Item (Join-Path $root 'Base/common/core') -ErrorAction SilentlyContinue
    Get-ChildItem -Directory (Join-Path $root 'Base/biz') -ErrorAction SilentlyContinue | Where-Object Name -Like 'biz-*'
    Get-ChildItem -Directory (Join-Path $root 'Base/common/core') -ErrorAction SilentlyContinue | Where-Object Name -Like 'core-*'
    Get-ChildItem -Directory (Join-Path $root 'Plugin') -ErrorAction SilentlyContinue | Where-Object Name -Like 'plugin-*'
) | Where-Object { (Test-Path (Join-Path $_.FullName 'pom.xml')) -and $_.Name -ne 'pom.xml' }

foreach ($target in $targets) {
    $name = $target.Name
    $kind = if ($name -like 'biz-*') { '业务域' } elseif ($name -like 'plugin-*') { '插件扩展域' } elseif ($name -eq 'ddd' -or $name -like 'ddd-*') { 'DDD 通用基座' } else { '技术中间件' }
    $skill = @"
---
name: $name
description: $name $kind 施工手册。涉及该 Maven 单元的需求分析、代码修改、评审、排障或跨单元协作时必须使用；按能力加载 rules/docs，并用 CodeGraph 取得真实代码关系。
compatibility: Java 21, Maven, CodeGraph
author: project-platform
version: "1.2"
---

# $name 施工手册

## 全局施工协议

本技能是 $name 单元的施工入口。它只描述本单元的职责、行为和约束；项目归属、单元关系、跨单元路由由主管层提供。详细知识放在 rules/docs/，按任务加载，不要一次性读取全部文档。

### 开始前必须完成

1. 读取本单元 rules/Architecture.md、rules/Constitution.md、rules/FindBugs.md。
2. 判断任务模式：新增能力、修改能力、问题修复、代码评审、链路排障；再按 rules/docs/README.md 选择文档。
3. 运行 codegraph status <仓库根>。有待同步改动时先运行 codegraph sync <仓库根>。
4. 必须用 codegraph explore、codegraph callers、codegraph callees、codegraph impact 查询入口、调用链、跨单元边界和影响范围。CodeGraph 不足时才回退 rg，并在结果中标明缺口。
5. 修改前写清楚目标能力、前置条件、状态变化、红线、验收；修改后重新查询关系，再测试和编译。

### 不可自行假设

- 不得把 Mermaid、旧文档或类名猜测当作代码事实；事实须有 CodeGraph 或源码证据。
- 未确认的幂等、事务、权限、状态转换、重试和数据归属，标记 NEEDS-HUMAN-DECISION。
- 跨单元调用不得直接进入对方 infrastructure；先读取对方 SKILL.md，再确认公开 port/facade 契约。

## 能力总览

| 能力 | 触发语句/对象 | 首读文档 | 主要入口 | 验收重点 |
|---|---|---|---|---|
| 能力 A | 需求涉及本单元新增功能 | rules/docs/capability-template.md | CodeGraph route/class | 行为契约、状态和红线 |
| 能力 B | 修改已有链路或接口 | rules/docs/codegraph-query-guide.md | callers/callees/impact | 关系未破坏、兼容性 |
| 能力 C | 报错、数据异常、链路中断 | rules/docs/troubleshooting.md | route -> service -> repository | 复现证据、根因、回归 |
| 能力 D | 提交前规范检查 | rules/docs/review-checklist.md | 变更文件与影响图 | 分层、依赖、测试、文档 |
| 能力 E | 新增或修改 Controller、消息、任务、RPC/Facade | rules/docs/endpoint-catalog.md | CodeGraph route/handler | 入口契约、权限和下游关系 |
| 能力 F | 维护本单元知识与问题台账 | rules/docs/README.md | SKILL.md、rules、docs | 事实来源、状态和证据可追溯 |

能力名称、端点和链路只可在取得证据后补充；本表是路由，不替代能力事实。

## 按能力加载资料

### 能力1：需求拆解与能力卡片

用户提出新增业务、修改业务行为或补充需求规范时，先加载 rules/docs/capability-template.md，再按关键词加载本单元的业务资料。能力卡片必须先写清触发、前置条件、输入、状态、结果、副作用、红线和验收；缺失事实标记 NEEDS-HUMAN-DECISION，不得用默认值补齐。

### 能力2：代码关系与影响评估

用户要求定位实现、追踪链路、判断影响范围或准备改动时，加载 rules/docs/codegraph-query-guide.md。先查入口，再查 callers、callees、impact，把结果登记到任务记录；只有 CodeGraph 无索引或无法表达配置/SQL 时，才用 rg 或源码阅读补充。

### 能力3：施工与变更落地

需求已明确且影响范围已确认时，按本单元三份 rules 和对应业务资料施工。修改前登记端点、跨单元契约和验收命令；修改后复查调用关系、依赖方向、状态/幂等和兼容性。任何跨单元需求，先读对方 SKILL.md 与 rules/docs/README.md，再通过公开 port/facade 交接。

### 能力4：pre Code Review 规范评估

代码准备提交真实 CR 前，加载 rules/docs/review-checklist.md，只检查本次变更实际涉及的能力和模块。检查规则读取证据、分层、依赖方向、身份权限、状态转换、事务、缓存、事件、异常、测试、端点目录和 Mermaid；证据不完整时输出 NEEDS-HUMAN-DECISION，不得用“看起来正确”替代验证。

### 能力5：问题排查与回归

出现错误、数据异常、链路中断或回归失败时，先加载 rules/FindBugs.md 与 rules/docs/troubleshooting.md，记录症状、入口、时间、CodeGraph 关系、日志/请求/数据证据和根因假设。修复后必须执行复现用例、回归测试、编译或静态检查，并更新问题清单状态。

### 能力6：入口目录与知识维护

新增或修改 Controller、消息消费者、定时任务、RPC/Facade 时，加载 rules/docs/endpoint-catalog.md，只登记已经由 CodeGraph 或源码确认的事实。业务链路变化同步能力卡片和 Mermaid；规则变化同步本单元 rules/，不得把主管层 Project.md、skills.md 复制到本单元。

## 任务分流

FENCE_TEXT_OPEN
需求/问题 -> 判断是否跨单元 -> 读取规则与 docs -> CodeGraph status/sync
-> 定位入口和影响范围 -> 形成能力卡片或排障记录 -> 修改/修复
-> CodeGraph 复核 -> 测试、编译、规范检查
FENCE_CLOSE

## 单元边界

| 层/目录 | 可以做什么 | 禁止什么 |
|---|---|---|
| action | HTTP、消息、任务入口与参数适配 | 复杂业务决策、直接访问 DAO |
| application | 用例编排、事务边界、跨域协调 | 绕过 domain port 访问外部实现 |
| domain | 业务规则、聚合、领域服务、出站 port | 依赖 infrastructure 具体实现 |
| infrastructure | DAO、Repository、RPC/Facade 实现 | 反向修改领域语义、泄漏内部模型 |
| model | 请求、响应、DTO、事件、枚举 | 隐藏业务副作用、持有基础设施状态 |

## Controller/入口端点登记

| 类型 | 类/处理器 | Endpoint/Topic/Job | 触发条件 | 身份/权限 | 下游链路 | CodeGraph 证据 |
|---|---|---|---|---|---|---|
| 待补 | 先用 CodeGraph 查询 | 待补 | 待补 | 待补 | 待补 | 命令 + 日期 |

端点表只登记已确认的 route、消息消费者或任务入口。路径、HTTP 方法、参数、权限和调用方不得凭空填写。

## 能力卡片规范

每新增一个业务能力，必须形成一张卡片，至少包含：触发、前置条件、输入、CodeGraph 链路、状态变化、结果、副作用、红线、异常、幂等键、验证命令。

FENCE_MERMAID_OPEN
flowchart LR
    A[入口] --> B[Application]
    B --> C[Domain]
    C --> D[Repository or API]
    D --> E[(Storage or Remote)]
FENCE_CLOSE

该图是阅读导航；落地前必须用 CodeGraph 替换占位节点，并在卡片中记录查询证据。

## 四种施工模式

### 新增能力

先登记能力卡片、端点、状态机和跨单元契约，再写代码。缺少行为定义时不得先造表或先扩展 DTO。

### 修改已有能力

先查询 callers、callees、impact，列出现有调用方、数据写入点和兼容约束；保留外部契约，除非需求明确变更。

### 问题修复

先读取 rules/FindBugs.md 与 rules/docs/troubleshooting.md，建立复现证据和根因假设；修复后补回归验证，并更新问题状态。

### 代码评审

按 rules/docs/review-checklist.md 检查规则读取、CodeGraph 关系、分层、跨单元契约、状态/幂等、异常、测试和文档；发现证据不足则标记 NEEDS-HUMAN-DECISION。

## 交付报告格式

FENCE_TEXT_OPEN
能力/问题：
触发入口：
读取规则与文档：
CodeGraph 查询：
影响范围：
业务红线检查：
修改结果：
测试与编译：
未解决风险：
FENCE_CLOSE

## 验收门禁

- [ ] 三份本单元 rules 已读取
- [ ] 对应 rules/docs 已按任务加载
- [ ] CodeGraph status/sync 已执行
- [ ] 入口、调用链、跨单元边界已有证据
- [ ] 端点表与 Mermaid 无未经验证事实
- [ ] 红线、问题清单和兼容性已检查
- [ ] 测试、Maven 编译或静态检查已执行
- [ ] 修改后 CodeGraph 关系已复核
- [ ] 交付报告已说明证据和未解决风险

## 相关单元

涉及 biz-*、plugin-* 或 core-* 时，读取对方对应 SKILL.md 与 rules/docs；涉及 common/ddd 下任一分层目录时，统一读取 common/ddd/SKILL.md 与 common/ddd/rules/docs。跨单元调用必须通过公开契约。Java 改动加载 ddd-architecture、java-architecture。
"@
    $fence = ([char]96).ToString() * 3
    $skill = $skill.Replace('FENCE_TEXT_OPEN', $fence + 'text').Replace('FENCE_MERMAID_OPEN', $fence + 'mermaid').Replace('FENCE_CLOSE', $fence)
    $skillPath = Join-Path $target.FullName 'SKILL.md'
    $needsSkillUpdate = -not (Test-Path -LiteralPath $skillPath) -or
        -not (Select-String -LiteralPath $skillPath -Pattern '## 按能力加载资料' -Quiet -ErrorAction SilentlyContinue) -or
        -not (Select-String -LiteralPath $skillPath -Pattern 'version: "1.2"' -Quiet -ErrorAction SilentlyContinue)
    if (-not (Test-Path -LiteralPath $skillPath) -or
        (($name -notin @('biz-user', 'biz-course')) -and $needsSkillUpdate)) {
        Set-Content -LiteralPath $skillPath -Value $skill -Encoding utf8
    }

    $design = @"
# $name 维护说明

## 用途

$name 属于 **$kind**。本文件面向人维护；AI 施工规则以同目录 SKILL.md 为准。

## 文档分层

- SKILL.md：触发条件、施工协议、能力路由、门禁和输出格式。
- rules/：本单元的架构补充、业务红线、问题清单。
- rules/docs/：本单元的详细参考、能力卡片、查询命令、评审和排障资料。

## 维护方式

新增能力先补 rules/docs/ 中的事实资料，再在 SKILL.md 的能力总览中登记入口。端点和 Mermaid 只写已由 CodeGraph 或源码确认的内容。规则变化同步本单元 rules/；安装副本由 building-scm/scripts/install-skills.ps1 分发。
"@
    $designPath = Join-Path $target.FullName 'DESIGN.md'
    if (-not (Test-Path -LiteralPath $designPath)) {
        Set-Content -LiteralPath $designPath -Value $design -Encoding utf8
    }

    $rulesDir = Join-Path $target.FullName 'rules'
    $docsDir = Join-Path $rulesDir 'docs'
    New-Item -ItemType Directory -Path $rulesDir,$docsDir -Force | Out-Null
    $ruleFiles = @{
        'Architecture.md' = "# $name 模块架构规则`n`n全局架构规则见主管层；本文件只登记本模块补充约束。新增约束须先以 CodeGraph 证实依赖方向，再在此记录。"
        'Constitution.md' = "# $name 业务红线`n`n全局业务红线由主管层维护；本文件只登记本模块业务红线。每条红线必须写明触发条件、禁止行为和验证方式。"
        'FindBugs.md' = "# $name 问题清单`n`n已解决或正在解决的问题登记于此。每项须包含状态、证据、影响范围、负责人和验证命令；关闭问题须保留结论。"
    }
    foreach ($file in $ruleFiles.GetEnumerator()) {
        $rulePath = Join-Path $rulesDir $file.Key
        if (-not (Test-Path -LiteralPath $rulePath)) {
            Set-Content -LiteralPath $rulePath -Value $file.Value -Encoding utf8
        }
    }

    $docs = @{
        'README.md' = @"
<!-- generated: project-skill-docs-v1 -->
# $name 参考资料索引

本目录是 $name 的按需参考库，不是独立规则入口。施工时先读取同级 SKILL.md 与 rules/ 三份规则，再按任务类型和业务关键词加载最少必要文档；不得把整目录当作代码事实。

## 加载顺序

1. 需求拆解：读取 capability-template.md，并定位与业务关键词对应的资料。
2. 关系分析：读取 codegraph-query-guide.md，完成 status/sync、入口、调用方、下游和 impact 查询。
3. 施工落地：登记端点、能力卡片、跨单元契约和验收命令，再修改代码。
4. pre Code Review：读取 review-checklist.md，只检查本次变更涉及的能力。
5. 排障回归：读取 troubleshooting.md 与 FindBugs.md，保留证据和回归结果。

## 文档路由

| 文档 | 使用时机 | 输出要求 |
|---|---|---|
| capability-template.md | 新增或补充业务能力 | 能力卡片、状态、红线、验收 |
| codegraph-query-guide.md | 查入口、调用方、下游、影响范围 | 查询命令、结果、未解析关系 |
| review-checklist.md | pre Code Review 或提交前检查 | 通过项、问题项、证据缺口 |
| troubleshooting.md | 报错、数据异常、链路中断、回归排查 | 症状、根因、修复、回归 |
| endpoint-catalog.md | 维护 Controller、消息、任务、RPC/Facade | 已证实的入口和下游链路 |

业务资料以本目录中新增的领域文档为准；没有证据的能力不填入 SKILL.md，不用类名或 Mermaid 猜测。
"@
        'capability-template.md' = @"
# 能力卡片模板

## [能力名]

### 触发与范围
- 用户请求/代码入口：
- 不包含：

### 前置条件
- 身份与权限：
- 依赖状态：
- 必须存在的数据：

### 输入与链路
- 输入模型/事件：
- CodeGraph 查询命令：
- Controller/Consumer -> Application -> Domain -> Repository/API：

### 状态、结果与失败
- 状态变化：
- 持久化与缓存：
- 返回/事件/副作用：
- 异常、重试、补偿：
- 幂等键与重复调用：

### 红线与验收
- 禁止行为：
- 跨单元契约：
- 测试和编译命令：
- 修改后 CodeGraph 复核：

FENCE_MERMAID_OPEN
flowchart LR
    A[入口] --> B[用例]
    B --> C[领域规则]
    C --> D[持久化或远程契约]
FENCE_CLOSE
"@
        'codegraph-query-guide.md' = @"
# CodeGraph 查询手册

## 固定顺序

1. codegraph status <仓库根>
2. 有 Pending Changes 时执行 codegraph sync <仓库根>
3. codegraph explore <入口或业务对象> -p <仓库根>
4. codegraph callers <符号> -p <仓库根>
5. codegraph callees <符号> -p <仓库根>
6. codegraph impact <符号> -p <仓库根>

## 必须记录

记录查询时间、仓库根、目标符号、返回的入口/调用方/下游、跨单元边界和未解析关系。Mermaid 只能根据这些结果更新。

## 降级规则

CodeGraph 没有索引、结果为空或无法表达配置/SQL 字符串时，才用 rg 或源码阅读；报告必须说明降级原因和未验证部分。
"@
        'review-checklist.md' = @"
# pre Code Review 清单

- [ ] 本单元三份 rules 与所需 docs 已读取
- [ ] 入口、调用方、下游和影响范围有 CodeGraph 证据
- [ ] 分层边界与依赖方向正确
- [ ] 跨单元只经过 port/facade/公开契约
- [ ] 身份、权限、租户、状态转换和幂等已核实
- [ ] 异常、重试、事务、缓存和事件语义已核实
- [ ] Controller/Topic/Job 表已更新
- [ ] Mermaid 与代码关系一致
- [ ] 测试、编译、静态检查已执行
- [ ] FindBugs.md 已更新或明确无新增问题
"@
        'troubleshooting.md' = @"
# 排障记录模板

## 症状
- 错误/数据异常：
- 发生入口：
- 首次出现时间：

## 证据
- CodeGraph 查询：
- 日志/请求/事件：
- 数据库/缓存状态：

## 根因与修复
- 根因假设：
- 已证实事实：
- 修改范围：
- 回滚/补偿：

## 回归
- 复现用例：
- 测试命令：
- 编译/静态检查：
- FindBugs.md 状态：
"@
        'endpoint-catalog.md' = @"
# 入口目录

维护本单元已经 CodeGraph 确认的 HTTP Controller、消息消费者、定时任务和 RPC/Facade 入口。

| 类型 | 类/处理器 | Endpoint/Topic/Job | 输入 | 身份/权限 | 下游 | CodeGraph 查询日期 |
|---|---|---|---|---|---|---|
| 待补 | 先查询 | 待补 | 待补 | 待补 | 待补 | 待补 |

禁止使用猜测路径；新增入口后同步 SKILL.md 的端点表。
"@
    }
    foreach ($doc in $docs.GetEnumerator()) {
        $docContent = $doc.Value.Replace('FENCE_MERMAID_OPEN', $fence + 'mermaid').Replace('FENCE_CLOSE', $fence)
        $docPath = Join-Path $docsDir $doc.Key
        $refreshIndex = $doc.Key -eq 'README.md' -and
            -not (Select-String -LiteralPath $docPath -Pattern 'generated: project-skill-docs-v1' -Quiet -ErrorAction SilentlyContinue)
        if (-not (Test-Path -LiteralPath $docPath) -or $refreshIndex) {
            Set-Content -LiteralPath $docPath -Value $docContent -Encoding utf8
        }
    }
    Write-Output "Generated $name"
}
