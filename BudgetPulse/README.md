# BudgetPulse

macOS 原生「本月额外开支」记账与实时剩余预算管理工具，按 `../design_doc.md` 的功能设计实现。

- 应用包：`dist/BudgetPulse.app`（ad-hoc 签名，可直接双击运行）
- 应用图标：由 `../flow_money_gold_coin_v1_1797399356382.jpg` 生成多尺寸 `AppIcon.icns`
- 技术栈：Swift 6（Swift 5 语言模式）· SwiftUI · Core Data（CloudKit 兼容模型）· Swift Charts · Keychain · Carbon 全局热键 · Network.framework
- 系统要求：macOS 14+

## 快速开始

```bash
# 已构建好的应用（位于本项目根目录）
open dist/BudgetPulse.app

# 重新构建（Release）并组装 .app / 生成图标 / ad-hoc 签名
./Scripts/build_app.sh release

# 仅编译调试版本
swift build --disable-sandbox
```

> 本机为纯 Command Line Tools 环境（无 Xcode / xcodebuild），构建命令需带 `--disable-sandbox`。

首次启动会自动写入 6 个预置分类、最近 6 个月预算模板与示例账单（约 168 笔），方便直接体验统计与 AI 问答；可在「预算与设置 → 数据与扩展」中清空重置或导入/导出备份。

数据存储位置：`~/Library/Application Support/BudgetPulse/BudgetPulse.sqlite`（SQLite，Local-First）。

## 功能清单（对应设计文档第 3、7 节）

### 1. 随时分类型记录额外开支
- **菜单栏 Popover（320pt）**：点击菜单栏预算展开，顶部剩余预算大号数字 + 进度条 + 今日可用；中部「智能金额框 / 分类图标网格 / 备注 / 记一笔`↵`」；底部今日最近 3 条与「打开主窗口 / 问问 AI」入口。
- **全局快捷键悬浮窗**：默认 `⌘⇧E` 呼出 Spotlight 风格深色毛玻璃输入条（640×192，NSPanel 可覆盖全屏应用），输入实时解析分类 / 金额 / 备注 / 标签 / 相对日期，回车即记、ESC 关闭；可在设置中录制新组合键（需含修饰键，Delete 清除，支持恢复默认）。
- **快捷自然语言解析**：`咖啡 32`、`打车 45.5 加班`、`昨天 聚餐 268 #AA` 等，本地解析不等待网络。
- **分类体系**：预置 餐饮零食 / 交通出行 / 购物娱乐 / 社交聚餐 / 数码订阅 / 其他额外；支持新增、编辑（30 个 SF Symbol + 12 主题色）、上移/下移排序、归档/恢复；有历史账单的分类禁止删除并提示改用归档。
- **记录字段**：金额（`Decimal` 精确存储，禁止浮点）、分类、发生时间、备注、标签（`#标签`）、是否计入预算（默认开启）。

### 2. 实时展示剩余预算
- **菜单栏常驻显示**：图标 + 文本，随每笔录入即时刷新；阈值变色：剩余 > 30% 绿色、10%～30% 琥珀色、< 10% / 超支红色（超支显示负数）。
- **四种显示模式**（设置 → 通用与快捷键，含菜单栏效果预览）：仅图标 / 剩余金额 / 剩余百分比 / 今日可用额度。
- **自然月预算**：每月 1 号 00:00 自动切换月份并沿用上月模板（总预算 + 分类子预算）；不结转余额。应用内 30 秒时钟 + `NSCalendarDayChanged` 跨日通知驱动刷新。
- **分类子预算**：可为任意分类设置月度上限，超支时在弹窗 / 概览 / 设置中局部高亮。
- **动态日均可用**：`今日可用 = 本月剩余预算 ÷ 本月剩余天数（含今日）`，实时重算。

### 3. 统计分析（Swift Charts）
- 时间范围切换：本月 / 近 3 月 / 全年。
- **预算燃尽图**：按日累计实际支出（Area/Line）+ 理想匀速基准（虚线）+ 今日标记 + 悬停 Tooltip。
- **分类占比环形图**：点击扇区下钻，展示该分类在本范围内的明细账单与合计。
- **每日 / 每周 / 每月柱状图**：按范围自动切换粒度，周末柱体以金色标识。
- **近 6 个月趋势**：实际支出柱 + 预算上限线 + 达成率表。
- **大额 Top 5** 与 **高频分类** 卡片。
- **导出**：CSV（UTF-8 BOM，Excel 可直接打开）与 JSON 完整备份；支持 JSON 导入恢复、追加示例数据、清空重置。

### 4. AI Agent（Tool Calling）
- **通道 A：内置 AI 财务助手**：聊天界面 + 快捷提问 Chips + 流式输出 + 工具调用过程记录 + 内联结构化卡片（预算进度、账单列表、分类占比、月度对比、待确认记账草稿）。
- 支持预设：DeepSeek / OpenAI / Gemini（OpenAI 兼容端点）/ Ollama 本地模型 / 自定义 OpenAI 兼容网关；可配置 Base URL、模型名称与 API Key；API Key 仅保存在 macOS Keychain；提供连接测试。
- **5 个工具**：`get_budget_status`、`query_expenses`、`get_category_breakdown`、`compare_monthly_spending`、`propose_record_expense`。记账草稿**必须由用户点击「确认记账」**才写入账本。
- **离线规则引擎**：未配置 API Key 时默认启用，无需联网即可回答预算 / 分类占比 / 月度对比 / 明细查询，并能生成待确认记账草稿。
- **通道 B：本地 MCP Server（Streamable HTTP）**：设置中一键开启（默认端口 8765），仅监听 `127.0.0.1`，暴露只读查询与草稿工具给外部 Agent：
  ```bash
  curl -s -X POST http://127.0.0.1:8765/mcp -H 'Content-Type: application/json' \
    -d '{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}'
  curl -s -X POST http://127.0.0.1:8765/mcp -H 'Content-Type: application/json' \
    -d '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"get_budget_status","arguments":{}}}'
  ```

### 5. 账号云同步（Web 端 / iPhone）
- 设置 →「数据与扩展 → 账号云同步（Web 端 / iPhone）」中使用**与 Web 版相同的邮箱验证码**登录（新邮箱验证通过后自动建号，无需密码），即可与 `https://budgetpulse.app.workbuddy.host` 及 iPhone 主屏幕 PWA 共享同一份账本。
- **原生直连云服务**：`CloudAPI` 以 `URLSession` 直连 WorkBuddy 云服务（`/.cloud/auth/v1/*` 认证、`/.cloud/database/rest/*` 数据库），协议与 Web 端 SDK 完全一致，不依赖浏览器。
- **首次同步策略**：云端已有账单/预算时以云端为准覆盖本地（覆盖前自动把原本地账本导出为 `同步前本地备份-时间.json` 存于应用支持目录）；云端为空时把本地账本上传到云端。本地与云端同名的分类自动重绑定为云端分类 ID，避免重复。
- **增量双向同步**：每 3 秒轮询云端账本修订号 `bp_rev_stamp()`，云端有变化才拉取全量账本；本地写入（记账 / 预算 / 分类 / 导入 / 重置 / 清空）后 0.35 秒防抖推送。两侧状态与「上次同步基线」做三方合并：仅一侧变化直接采用；两侧同时修改按修改时间较新者生效；删除与修改冲突时保留修改；同月预算两侧同时新建时云端优先（保留 Web 端分类子预算，本地预算记录以隐藏 JSON 字段原样保存并回传）。
- **Local-First**：离线可正常记账，恢复网络后自动合并；登录会话保存在应用支持目录的私有文件（0600 权限），令牌临期自动续期，失效时提示重新登录。「退出登录」仅清除凭据，本地账本保留。
- 设置 →「通用与快捷键」中的 iCloud（CloudKit）开关为实验性预留能力，与账号云同步相互独立。

## 界面结构

- 主窗口 `NavigationSplitView`：自定义侧边栏（品牌区、工作台分组：本月概览 / 账单明细 / 统计分析 / AI 财务助手；配置：预算与设置；底部分预算迷你卡）+ 详情区。
- 本月概览：四张 KPI 卡片（剩余预算 / 已支出 / 今日可用 / 今日与本周支出）、示例数据提示条、燃尽图、分类子预算进度列表、最近账单、分类占比。
- 账单明细：搜索、分类筛选、时间范围、金额区间、仅计入预算筛选；按日分组列表、悬停编辑/删除、新增/编辑 Sheet、删除确认、导出 CSV / 备份 JSON。
- 统计分析：见上。
- 预算与设置四个标签页：预算与分类（月份切换、总预算与分类子预算保存、沿用上月模板/以本月覆盖、分类管理）、通用与快捷键（菜单栏模式预览、热键录制、预警规则、iCloud 同步开关说明、关于）、AI 助手（配置、测试连接、离线兜底、工具集说明）、数据与扩展（账号云同步：邮箱验证码登录/同步状态/立即同步/退出登录、导出/导入/示例数据/清空重置、本地 MCP、存储信息）。

## 工程结构

```
BudgetPulse/
├── Package.swift
├── Scripts/build_app.sh          # 构建、图标生成、组装 .app、ad-hoc 签名
├── Sources/BudgetPulse/
│   ├── App/                      # BudgetPulseApp、AppDelegate、AppModel、Theme、BrandAssets、BPState、SelfTest、UIProbe、CloudSyncE2E
│   ├── Models/                   # Category / Expense / MonthlyBudget（Core Data NSManagedObject）、BudgetSummary 等 DTO
│   ├── Data/                     # ModelContainerFactory（代码声明模型 + 旧库迁移预处理）、LedgerRepository、SampleData、CloudSyncLocalStore（快照投影/应用/备份）
│   ├── Services/                 # BudgetService、AnalyticsService、QuickInputParser、ExportService、DateHelpers、HotkeyManager、CloudSyncModels/API/Service
│   ├── Agent/                    # LLMProvider、OpenAICompatibleProvider、AgentOrchestrator、LedgerTools、LLMConfig、KeychainHelper、MCPServer
│   ├── Views/                    # MenuBar / QuickPanel / Main / Dashboard / Transactions / Analytics / AgentChat / Settings
│   └── Resources/AppIcon.jpg     # 图标源（同时打包供界面使用）
├── Build/                        # 生成的 AppIcon.iconset / AppIcon.icns
└── dist/BudgetPulse.app          # 最终应用
```

## 实现说明（与设计文档的对应与偏差）

1. **SwiftData → Core Data（代码声明模型）**：本机只有 Command Line Tools，缺少 Xcode 内置的 `SwiftDataMacros` / `SwiftUIMacros` 宏插件，`@Model` 与 `@Query` 无法编译。因此持久层改用同一套 Apple 原生 Core Data 栈，以 `NSManagedObjectModel` 代码声明 4 个实体，字段与设计文档的 SwiftData 模型一一对应，并保留全部 CloudKit 兼容约束：
   - 无唯一约束（同月重复预算按 `updatedAt` 去重合并）；
   - 所有属性可空（Scalar 属性均显式赋值）；金额使用 `decimalAttributeType`（`NSDecimalNumber` 存储、`Decimal` 计算属性）；
   - 关系全部可选、无 Transformable（标签以 `\u{1F}` 分隔字符串存储）。
   - 开启 iCloud 同步时尝试 `NSPersistentCloudKitContainer`（容器 `iCloud.com.budgetpulse.app`）；示例包为 ad-hoc 签名、不含 CloudKit entitlement，会自动回退本地 SQLite（应用内已有说明）。
2. **KeyboardShortcuts → Carbon 热键**：第三方库依赖 `@State` / `@Preview` 宏，同样无法在无 Xcode 环境编译；改为直接调用 Carbon `RegisterEventHotKey` 实现全局热键与自研录制控件，行为一致（默认 ⌘⇧E、可自定义、清除、恢复默认、无需辅助功能权限）。
3. **`@State` → `@BPState`**：SwiftUI 的 `@State` 宏依赖插件，使用 `StateObject + ObservableObject` 实现等价的本地状态包装器（支持 `$binding` 投影与闭包内赋值），其余 `@StateObject/@Published/@AppStorage/@Environment/@FocusState/@Observable` 均为原生能力。
4. **AI 接口协议**：统一采用 OpenAI 兼容的 `POST /chat/completions` 流式 SSE（含增量 `tool_calls` 聚合与降级为非流式），Gemini 通过其 OpenAI 兼容端点接入，Ollama 走本地 `/v1`。
5. **账号云同步与旧库迁移**：`CloudSyncService` 以「基线 / 本地 / 云端」三方合并驱动双向同步，云端表为 `bp_categories` / `bp_expenses` / `bp_budgets`；本地新增可选字段 `Category.updatedAt`、`Expense.updatedAt`、`MonthlyBudget.categoryLimitsRaw` 用于冲突比较与保留 Web 端分类子预算。旧版本曾用 `NSPersistentCloudKitContainer` 打开本地库，遗留了空的持久化历史表（`ACHANGE` / `ATRANSACTION` / `ATRANSACTIONSTRING`），会导致新增字段的 Core Data 轻量迁移报 `SELECT MAX(Z_PK) FROM (null)`；`ModelContainerFactory` 在打开存储前检测模型哈希变化并在历史表均为空时先清理这三张空表，再交由 Core Data 完成标准轻量迁移（账本数据不受影响）。
6. **诊断模式**（开发验证用，不影响正常使用，且不会读写用户真实账本）：
   - `BudgetPulse --selftest`：在独立内存数据库中跑 87 项断言（仓库、预算计算、跨月模板、自然语言解析、统计、导出/导入、分类保护、5 个工具、离线 Agent 草稿确认流程、云同步时间解析/图标映射/三方合并/快照往返）。
   - `BudgetPulse --uiprobe`：离屏挂载 18 个主要视图（含 5 种 AI 卡片、各设置页、弹窗与悬浮窗）完成布局，确认无运行时崩溃。
   - `BudgetPulse --storecheck [BP_STORE_URL=副本路径]`：打开持久化存储并输出记录数，可配合数据库副本验证模型迁移。
   - `BudgetPulse --cloudsync-e2e <email> <verificationId> <isExisting> <code>`：以内存账本与临时基线真实登录云端测试账号，端到端验证首次同步、双向增删改、预算子项保留、同名分类冲突、会话恢复与退出登录（49 项断言）。
   - 环境变量 `BP_APPSUPPORT_DIR` 可将应用支持目录重定向到临时目录（隔离会话、基线与备份文件）。

## 已知限制

- 应用为 ad-hoc 签名，未做 Apple 公证；首次在别的 Mac 打开可能需在「系统设置 → 隐私与安全性」中允许。iCloud 云同步需使用带 CloudKit entitlement 的开发者证书重新签名后才会真正同步（当前自动回退本地存储）；跨 Web / iPhone 同步请使用「账号云同步」，不依赖 iCloud 权限。
- 本地端仅支持月度总预算的编辑，Web 端设置的分类子预算会原样保存在本地并回传云端（不在本地界面展示，也不会被本地修改覆盖）。
- 示例数据仅在首次启动写入；真实记账请自行在设置中「清空重置」后开始。
- 菜单栏与悬浮窗的视觉效果（配色、阈值变色）已按设计实现，但当前构建环境没有屏幕录制权限，未能自动截图回归；已通过界面冒烟测试与逻辑自检验证。
