# macOS 原生 Swift 记账与预算软件设计文档

> **项目暂定名**：**BudgetPulse**（或 **ExtraLedger**）  
> **目标平台**：macOS 14.0+ (Sonoma / Sequoia / Tahoe)，原生 Swift 6 + SwiftUI  
> **核心定位**：轻量、本地优先（Local-First）、随时可记的 macOS「本月额外开支」与「实时剩余预算」管理工具，内置统计图表与可查询账单/预算的 AI Agent。

---

## 1. 项目背景与核心目标

日常使用 Mac 办公或学习时，固定开支（房租、订阅等）相对稳定，真正容易导致超支的是**高频、零散的「额外开支」**（如外卖、咖啡、冲动消费、聚餐、数码配件等）。传统全功能记账软件在桌面端往往操作路径长、打开成本高。

本项目围绕以下四个核心目标设计：
1. **零阻力随时记账**：常驻 macOS 菜单栏（Menu Bar）+ 全局快捷键唤起悬浮框，3 秒内完成「金额 + 分类 + 备注」录入。
2. **预算实时可见**：菜单栏图标旁实时显示本月剩余预算（及日均可用额度），随每笔录入即时扣减并按阈值变色预警。
3. **直观统计复盘**：基于原生 `Swift Charts` 提供分类占比、消费趋势、预算消耗燃尽图与大额开支排行。
4. **AI Agent 智能查询**：内置对话式财务 Agent（并可选暴露本地 MCP 接口），支持用自然语言查询账单明细、统计汇总与剩余预算状态。

---

## 2. GitHub 开源热门项目调研与借鉴

在架构与产品交互上，综合参考了 GitHub 上成熟度高、社区活跃的相关开源项目：

| 参考项目 | GitHub 仓库 | 领域 / 栈 | 核心亮点与借鉴点 | 本项目取舍 |
| :--- | :--- | :--- | :--- | :--- |
| **Dime** | `rafsoh/dimeApp` | SwiftUI 个人记账 | 极简高颜值交互、流畅的分类与预算卡片、清晰的账单流与筛选设计 | 借鉴其轻量交互与分类体系，针对 macOS 键鼠与菜单栏做深度适配 |
| **Actual Budget** | `actualbudget/actual` | 预算管理 (~30k+ Stars) | **Local-First（本地优先）**理念与信封预算（Envelope Budgeting）模型，极速响应、强隐私 | 吸收本地优先与分类子预算思路，不做复杂多账户同步服务端 |
| **Inpenso** | `VintusS/Inpenso` | SwiftUI + MVVM | 隐私优先、预算结转（Carry-over）、CSV 导出、App Intents / Widget 架构 | 借鉴预算结转配置与 CSV 导出能力 |
| **ExpenseTracker CDCK** | `alfianlosari/ExpenseTrackerSwiftUICDCKStarter` | SwiftUI + CloudKit (iOS/macOS) | 官方风格的 Apple 跨端数据持久化与 CloudKit 同步范式 | 升级采用 **SwiftData** 替代传统 Core Data，保留未来扩展 iCloud 同步的兼容设计 |
| **KeyboardShortcuts** | `sindresorhus/KeyboardShortcuts` | macOS Swift 工具库 | macOS 全局快捷键注册与 SwiftUI 录制控件的事实标准 | 直接通过 SPM 引入，实现 `⌘⇧E` 随时呼出快速记账窗 |
| **AgentRunKit / swift-ai-sdk** | `Tom-Ryder/AgentRunKit`<br>`zaidmukaddam/swift-ai-sdk` | Swift 6 AI Agent SDK | Swift 6 并发安全、声明式类型安全 Tool Calling、支持云端（OpenAI/Gemini/Anthropic）与本地模型（Ollama/MLX） | 采用类似协议抽象设计 Agent 引擎，解耦模型提供商与本地账单查询工具 |

---

## 3. 核心功能设计

### 3.1 随时分类型记录本月额外开支
- **三大快速入口**：
  1. **菜单栏弹窗（MenuBarExtra Popover）**：点击顶部状态栏余额直接展开轻量记账卡片。
  2. **全局快捷键悬浮窗（Quick Capture Panel）**：按下 `⌘⇧E`（支持自定义）在任意全屏应用上方弹出 Spotlight 风格的悬浮输入条，回车即记、ESC 关闭。
  3. **快捷自然语言解析（可选增强）**：支持在快速输入框直接键入如 `咖啡 32`、`打车 45.5 加班`，本地正则优先解析「分类 + 金额 + 备注」，无需等待网络请求。
- **分类体系**：
  - 预置常见额外开支分类（餐饮零食、交通出行、购物娱乐、社交聚餐、数码订阅、其他额外），每个分类绑定 SF Symbol 图标、主题色与可选子预算上限。
  - 支持用户新增、编辑、排序、归档自定义分类（已归档分类不影响历史账单统计）。
- **记录字段**：金额（`Decimal` 精确存储）、分类、发生时间（默认当前，可补录本月任意日期）、备注、标签（如 `#冲动消费`、`#可报销`）、是否计入本月额外预算（默认开启）。

### 3.2 实时展示剩余预算
- **菜单栏常驻展示**：
  - 状态栏实时渲染剩余预算金额（如 `¥1,420`），支持用户在设置中切换显示模式：仅图标 / 剩余金额 / 剩余百分比 / 今日可用额度。
  - **状态颜色预警**：
    - 剩余 > 30%：默认/绿色
    - 剩余 10% ~ 30%：琥珀色提醒
    - 剩余 < 10% 或超支：红色警示（显示 `-¥xxx`）
- **预算模型**：
  - **月度额外总预算**：按**自然月（每月 1 号 00:00 自动重置）**计算，不结转上月余额，保持每月预算清晰独立。
  - **分类子预算（可选）**：为高频超支分类（如「外卖/咖啡」）单独设置额度，超出时局部高亮。
  - **动态日均可用（Safe-to-Spend）**：实时计算公式：
    $$\text{今日可用} = \frac{\text{本月剩余预算}}{\text{本月剩余天数（含今日）}}$$
  - **周期切换**：跨月（1 号）自动沿用上月设定的预算模板（总预算与分类子预算），用户可随时针对当月微调。

### 3.3 统计分析功能
基于苹果原生 **Swift Charts** 构建可交互图表（支持鼠标悬停显示精确 Tooltip 与点击下钻到对应账单列表）：
1. **预算燃尽图（Budget Burndown / Pace）**：对比「实际累计支出曲线」与「理想匀速预算基准线」，一眼看出本月消费是否过快。
2. **分类占比环形图（Donut Chart）**：展示本月各额外开支分类金额与占比，点击扇区过滤明细。
3. **每日 / 每周支出柱状图**：按日查看消费高峰，标识周末与工作日差异。
4. **月度对比趋势**：跨月折线/柱状图，对比近 6 个月额外开支总额与预算达成率。
5. **大额开支 Top 5 & 高频分类卡片**：快速定位本月导致预算缩水的主要原因。
6. **数据导出**：一键导出当前月或全部账单为 CSV / JSON，便于备份或二次分析。

### 3.4 AI Agent 接入（查询账单与剩余预算）
采用**双通道 Agent 接入架构**，兼顾开箱即用与生态扩展：

- **通道 A：内置对话侧边栏 / 独立窗口（主功能）**
  - 用户可直接提问，例如：
    - *“这个月还剩多少预算？每天还能花多少钱？”*
    - *“帮我查一下本月花在咖啡和外卖上一共多少，列出最贵的 3 笔。”*
    - *“对比一下上个月，我这个月额外开支涨了多少？”*
  - Agent 自动触发本地 SwiftData 查询工具，获取精确聚合数据后再组织自然语言回答，并在聊天气泡中嵌入**结构化摘要卡片**（如预算进度条、账单迷你列表）。
- **通道 B：可选本地 MCP Server 模式（面向开发者与外部 Agent）**
  - 应用内可一键开启本地轻量 MCP（Model Context Protocol）端点（通过 stdio 桥接或本地 Unix Socket），让 Claude Desktop、Cursor 等外部 Agent 也能安全调用本软件的账单与预算查询工具。
- **云端大模型后端（已确认）**：
  - 主推 **云端 LLM API**（支持 OpenAI / Gemini / DeepSeek / 任意 OpenAI 兼容接口），用户可在设置中配置 Base URL、Model Name 与 API Key。
  - API Key 加密存储于 macOS Keychain（支持通过 iCloud Keychain 同步至未来 iOS 伴侣端），支持流式输出（SSE）降低首字延迟。

---

## 4. 系统架构设计

采用清晰的四层架构（**MVVM + Repository + Tool-Calling Agent Engine**），确保 UI 展示、数据持久化与 AI 能力完全解耦。

```mermaid
flowchart TB
    subgraph Presentation["表现层 (SwiftUI + AppKit)"]
        MB["MenuBarExtra<br/>实时剩余预算 + 快速记账弹窗"]
        QP["NSPanel 悬浮窗<br/>全局快捷键 ⌘⇧E"]
        MW["主窗口 NavigationSplitView<br/>概览 / 明细 / 统计 / AI 助手 / 设置"]
    end

    subgraph Domain["业务与状态层 (Swift 6 @Observable)"]
        BS["BudgetService<br/>预算计算 / 预警 / 日均可用"]
        ES["ExpenseService<br/>记账 / 筛选 / 快速文本解析"]
        AS["AnalyticsService<br/>聚合统计 / 燃尽图数据"]
    end

    subgraph AgentLayer["AI Agent 引擎层"]
        AO["AgentOrchestrator<br/>对话管理 + Tool Calling 循环"]
        TR["ToolRegistry<br/>账单与预算查询工具集"]
        LP["LLMProvider 协议<br/>云端 API (OpenAI / Gemini / 兼容接口)"]
    end

    subgraph DataLayer["数据持久化与云端同步层"]
        REPO["LedgerRepository<br/>SwiftData 封装 + 去重合并"]
        SD[("SwiftData<br/>本地 SQLite 缓存")]
        CK[("iCloud CloudKit<br/>私有数据库同步 macOS / iOS")]
        KC[("macOS Keychain<br/>API Key 安全存储")]
    end

    MB --> ES
    MB --> BS
    QP --> ES
    MW --> BS
    MW --> ES
    MW --> AS
    MW --> AO

    BS --> REPO
    ES --> REPO
    AS --> REPO

    AO --> LP
    AO --> TR
    TR --> BS
    TR --> ES
    TR --> AS

    LP -.-> KC
    REPO --> SD
    SD <--> CK
```

### 核心技术栈选型
| 模块 | 选型方案 | 选型理由 |
| :--- | :--- | :--- |
| **UI 框架** | SwiftUI + 少量 AppKit (`NSPanel`) | SwiftUI 适合快速构建现代 macOS 界面与 `MenuBarExtra`；`NSPanel` 解决无焦点抢占的全局悬浮录入窗 |
| **持久化与云同步** | SwiftData + CloudKit (`private` 数据库) | 苹果原生声明式 ORM + 免费免运维私有云同步，天然支持未来扩展 iOS 伴侣端与离线写入自动合并 |
| **图表库** | Swift Charts | 原生高性能、深浅色自适应、原生支持无障碍与交互手势 |
| **全局快捷键** | `sindresorhus/KeyboardShortcuts` | 社区验证度最高，无需手动处理 Carbon Event API |
| **Agent 编排** | 自研轻量 Tool-Calling 协议（或引入 `AgentRunKit`） | 保持零重依赖，精确控制上下文长度、流式输出（SSE）与工具执行权限 |
| **密钥存储** | Security Framework (Keychain) | 避免将 LLM API Key 明文存入 `UserDefaults` |

---

## 5. 数据模型设计 (SwiftData)

> [!IMPORTANT]
> **金额精度与 CloudKit 同步约束（关键规范）**：
> 1. 所有涉及金额的字段均使用 `Decimal` 类型存储，严禁使用 `Double` / `Float`，防止财务统计出现浮点精度误差。
> 2. 为兼容 **SwiftData + CloudKit**（以便同步未来 iOS 伴侣端），数据模型必须严格遵守 CloudKit Schema 要求：
>    - **禁止使用 `@Attribute(.unique)`**（CloudKit 不支持唯一约束；如 `monthKey` 唯一性改由 `LedgerRepository` 在读取/写入时按 `updatedAt` 去重合并）。
>    - **所有非可选属性必须提供默认值**。
>    - **所有关联关系（`@Relationship`）必须声明为可选类型**（如 `[Expense]?`）。

```mermaid
erDiagram
    CATEGORY ||--o{ EXPENSE : "classifies"
    CATEGORY ||--o{ CATEGORY_BUDGET : "has_limit"
    MONTHLY_BUDGET ||--o{ CATEGORY_BUDGET : "contains"

    CATEGORY {
        UUID id
        String name
        String symbolName
        String colorHex
        Int sortOrder
        Bool isArchived
    }

    EXPENSE {
        UUID id
        Decimal amount
        Date occurredAt
        String note
        String[] tags
        Bool countsTowardBudget
        Date createdAt
    }

    MONTHLY_BUDGET {
        UUID id
        String monthKey "YYYY-MM (每月1号重置)"
        Decimal totalLimit
        Date updatedAt
    }

    CATEGORY_BUDGET {
        UUID id
        Decimal limitAmount
    }
```

### 核心 SwiftData 模型定义参考（已适配 CloudKit）

```swift
import Foundation
import SwiftData

@Model
final class Category {
    var id: UUID = UUID()
    var name: String = ""
    var symbolName: String = "tag.fill"      // SF Symbol，如 "cup.and.saucer.fill"
    var colorHex: String = "#007AFF"         // 主题色，如 "#FF9500"
    var sortOrder: Int = 0
    var isArchived: Bool = false
    
    @Relationship(deleteRule: .nullify, inverse: \Expense.category)
    var expenses: [Expense]? = []
    
    @Relationship(deleteRule: .cascade, inverse: \CategoryBudget.category)
    var categoryBudgets: [CategoryBudget]? = []
    
    init(name: String, symbolName: String, colorHex: String, sortOrder: Int = 0) {
        self.id = UUID()
        self.name = name
        self.symbolName = symbolName
        self.colorHex = colorHex
        self.sortOrder = sortOrder
        self.isArchived = false
    }
}

@Model
final class Expense {
    var id: UUID = UUID()
    var amount: Decimal = 0
    var occurredAt: Date = Date.now
    var note: String = ""
    var tags: [String] = []
    var countsTowardBudget: Bool = true
    var createdAt: Date = Date.now
    var category: Category?
    
    init(
        amount: Decimal,
        category: Category?,
        occurredAt: Date = .now,
        note: String = "",
        tags: [String] = [],
        countsTowardBudget: Bool = true
    ) {
        self.id = UUID()
        self.amount = amount
        self.category = category
        self.occurredAt = occurredAt
        self.note = note
        self.tags = tags
        self.countsTowardBudget = countsTowardBudget
        self.createdAt = .now
    }
}

@Model
final class MonthlyBudget {
    var id: UUID = UUID()
    var monthKey: String = ""                 // 格式: "2026-12"，每月 1 号重置
    var totalLimit: Decimal = 0
    var updatedAt: Date = Date.now
    
    @Relationship(deleteRule: .cascade, inverse: \CategoryBudget.monthlyBudget)
    var categoryBudgets: [CategoryBudget]? = []
    
    init(monthKey: String, totalLimit: Decimal) {
        self.id = UUID()
        self.monthKey = monthKey
        self.totalLimit = totalLimit
        self.updatedAt = .now
    }
}

@Model
final class CategoryBudget {
    var id: UUID = UUID()
    var limitAmount: Decimal = 0
    var category: Category?
    var monthlyBudget: MonthlyBudget?
    
    init(limitAmount: Decimal, category: Category?, monthlyBudget: MonthlyBudget?) {
        self.id = UUID()
        self.limitAmount = limitAmount
        self.category = category
        self.monthlyBudget = monthlyBudget
    }
}
```

> [!TIP]
> **CloudKit 容器初始化配置**：
> 使用 `ModelConfiguration(schema: schema, cloudKitDatabase: .private("iCloud.com.<your-team>.budgetpulse"))`，并在 Xcode Capabilities 中勾选 **iCloud (CloudKit)** 与 **Background Modes (Remote notifications)**，后续新建 iOS 伴侣端时共享同一组 SwiftData Model（可抽离为独立的 `BudgetPulseCore` Swift Package）与同一 CloudKit Container 即可实现双端无感同步。

---

## 6. AI Agent 与 Tool Calling 详细设计

### 6.1 交互时序流程

```mermaid
sequenceDiagram
    actor User as 用户
    participant UI as AgentChatView
    participant Orch as AgentOrchestrator
    participant LLM as LLMProvider (云端/本地)
    participant Tools as LedgerToolRegistry
    participant DB as SwiftData 本地库

    User->>UI: "本月还剩多少预算？最近3笔餐饮花了啥？"
    UI->>Orch: sendMessage(prompt)
    Orch->>LLM: 发送 System Prompt + 消息历史 + Tool Schemas
    LLM-->>Orch: 返回 tool_calls:<br/>1. get_budget_status(month="2026-12")<br/>2. query_expenses(category="餐饮", limit=3)
    
    par 并行执行本地工具
        Orch->>Tools: execute("get_budget_status")
        Tools->>DB: 聚合查询当月预算与已支出
        DB-->>Tools: 返回精确 Decimal 数据
        Tools-->>Orch: JSON 结果 1
    and
        Orch->>Tools: execute("query_expenses")
        Tools->>DB: 条件筛选并按时间倒序取 3 条
        DB-->>Tools: 返回账单列表
        Tools-->>Orch: JSON 结果 2
    end

    Orch->>LLM: 回传 tool_results
    LLM-->>Orch: 流式生成自然语言回复
    Orch-->>UI: 渲染回答文本 + 附带可点击预算/账单卡片
```

### 6.2 核心工具集（Tool Definitions）

默认优先提供**只读查询工具**（无需额外确认，自动执行），若后续扩展对话记账则强制要求用户点击确认按钮：

| 工具名称 | 权限 | 输入参数 (JSON Schema) | 返回核心数据 |
| :--- | :--- | :--- | :--- |
| `get_budget_status` | 只读 | `month`: `String?` (默认当前月 `YYYY-MM`) | `total_budget`, `spent`, `remaining`, `usage_percent`, `days_left`, `daily_safe_to_spend`, `category_budgets[]` |
| `query_expenses` | 只读 | `start_date`, `end_date`, `category_name?`, `keyword?`, `min_amount?`, `max_amount?`, `sort_by?`, `limit?` (默认 20) | 符合条件的账单列表（`id`, `date`, `category`, `amount`, `note`, `tags`）及合计 `total_matched_amount` |
| `get_category_breakdown` | 只读 | `month`: `String?` (默认当前月) | 各分类消费总额、笔数、占比、与该分类子预算的差额 |
| `compare_monthly_spending` | 只读 | `month_a`: `String`, `month_b`: `String` | 两月总支出对比、环比增减额与百分比、变化最大的前 3 个分类 |
| `propose_record_expense` *(V1.5 扩展)* | 需确认 | `amount`, `category_name`, `note?`, `occurred_at?` | **不直接入库**，返回待确认草稿卡片，由用户在 UI 点击「确认记账」后写入 |

### 6.3 隐私与安全设计
- **数据最小化**：工具默认分页限制（如 `limit <= 50`），聚合统计类问题直接在本地 Swift 计算完只把汇总结果发给 LLM，不上传全量历史流水。
- **System Prompt 约束**：明确告知模型当前本地日期（如 `2026-12-16`）与默认货币符号（如 `CNY / ¥`），禁止编造未通过工具查询到的金额数字。
- **API Key 安全管理**：云端 API Key 统一存入 macOS Keychain（不落盘明文配置），并支持在设置页一键测试连通性。
- **跨端数据去重**：因 CloudKit 同步允许双端离线同时创建当月 `MonthlyBudget`，应用层在读取 `monthKey` 对应记录时自动按 `updatedAt` 合并去重，避免重复预算记录。

---

## 7. UI / UX 界面与交互规划

### 7.1 菜单栏常驻区（Menu Bar）
- **顶部状态栏显示**：`[钱包图标] ¥1,420`（根据剩余比例动态变色）。
- **点击展开 Popover（宽 320pt）**：
  - **顶部**：本月剩余预算大号数字 + 细长进度条 + 今日可用 `¥94/天`。
  - **中部（快速记账表单）**：金额输入框（打开自动聚焦）+ 分类图标网格（一键单选）+ 备注框 + 「记一笔 (`↵`)」按钮。
  - **底部**：今日最近 3 条记录预览 + 「打开主窗口 / 问问 AI」快捷入口。

### 7.2 主窗口（NavigationSplitView）
采用原生 macOS 侧边栏布局（类似 Apple Notes / Things 3 的清爽风格）：
1. **本月概览（Dashboard）**：剩余预算 KPI 卡片、预算燃尽图、分类子预算进度条列表、今日/本周支出汇总。
2. **账单明细（Transactions）**：支持搜索、按分类/日期/金额区间筛选、行内快捷编辑与删除、批量导出 CSV。
3. **统计分析（Analytics）**：时间范围切换（本月 / 近3月 / 全年）、分类环形图、日支出趋势柱状图、Top 大额开支榜。
4. **AI 财务助手（Agent）**：类聊天窗口，顶部提供快捷提问 Chip（如「本月还剩多少？」「哪类花最多？」「最近 7 天大额消费」），回答中支持内联渲染账单表格或预算进度组件。
5. **预算与设置（Settings）**：月度总预算与分类子预算设置、分类管理、全局快捷键录制、LLM Provider 与 API Key 配置、数据备份与恢复。

---

## 8. 工程目录结构建议

```text
BudgetPulse/
├── BudgetPulseApp.swift              # App 入口 (MenuBarExtra + WindowGroup + Settings)
├── Models/
│   ├── Category.swift
│   ├── Expense.swift
│   ├── MonthlyBudget.swift
│   └── BudgetSummary.swift           # 非持久化计算 DTO
├── Data/
│   ├── ModelContainerFactory.swift   # SwiftData 容器配置 & 默认分类初始化
│   └── LedgerRepository.swift        # 统一查询与聚合封装
├── Services/
│   ├── BudgetService.swift           # 实时剩余预算、日均额度、状态颜色计算
│   ├── QuickInputParser.swift        # "咖啡 32" 快捷文本解析器
│   └── ExportService.swift           # CSV / JSON 导出
├── Agent/
│   ├── LLMProvider.swift             # 模型提供商协议
│   ├── OpenAICompatibleProvider.swift# OpenAI / Gemini / Ollama 通用实现
│   ├── AgentOrchestrator.swift       # 多轮对话与 Tool Calling 执行循环
│   ├── LedgerTools.swift             # get_budget_status / query_expenses 等工具定义
│   └── KeychainHelper.swift          # API Key 安全存取
├── Views/
│   ├── MenuBar/
│   │   ├── MenuBarLabelView.swift    # 状态栏动态数字与图标
│   │   └── QuickAddPopoverView.swift # 菜单栏快速记账弹窗
│   ├── QuickPanel/
│   │   └── FloatingPanelController.swift # NSPanel 全局快捷键悬浮窗
│   ├── Dashboard/
│   ├── Transactions/
│   ├── Analytics/                    # Swift Charts 图表视图
│   ├── AgentChat/                    # AI 对话界面与结构化结果卡片
│   └── Settings/
└── Resources/
    └── Assets.xcassets
```

---

## 9. 分阶段开发路线图

| 阶段 | 目标 | 核心交付物 | 验收标准 |
| :--- | :--- | :--- | :--- |
| **Phase 1: MVP** | 跑通「随时记 + 实时看 + 云同步基础」 | SwiftData (CloudKit 兼容模型)、共享 `BudgetPulseCore` 模块、默认分类、MenuBarExtra 实时剩余预算（每月 1 号重置）、快速记账弹窗、基础账单列表 | 录入一笔开支后，顶部菜单栏剩余预算在 100ms 内实时更新，数据自动同步至 iCloud 私有库 |
| **Phase 2: 体验与统计** | 补全桌面端效率与可视化复盘 | 接入 `KeyboardShortcuts` 实现全局悬浮记账窗、分类子预算、Swift Charts 统计页（燃尽图/占比/趋势）、CSV 导出 | 任意全屏应用下 `⌘⇧E` 呼出记账无卡顿；图表数据与账单明细精确一致 |
| **Phase 3: AI Agent 接入** | 上线自然语言查账与预算问答 | 云端 `LLMProvider`（支持 OpenAI / Gemini / 兼容接口）、`AgentOrchestrator`、4 个只读查询工具、对话 UI 与 Keychain 配置 | 能准确回答「本月剩余预算」「某分类支出汇总」「指定条件账单明细」，无幻觉数字 |
| **Phase 4: 进阶扩展** | 生态打通与 iOS 伴侣端 | 对话式确认记账（`propose_record_expense`）、可选本地 MCP Server 暴露、复用 `BudgetPulseCore` 开发 iOS 伴侣端与桌面 Widget | macOS 与 iOS 双端账单与预算实时同步；支持外部 Agent 查询预算 |
