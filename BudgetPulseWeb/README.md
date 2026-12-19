# BudgetPulse Web

BudgetPulse 的 Web / PWA 版本：同一套界面在 Mac 浏览器与 iPhone 主屏幕（PWA）使用，账号与账本数据接入 **WorkBuddy 云服务**（托管 Auth + PostgreSQL 数据库），按账号隔离并多端自动同步。

## 技术结构

- **云服务（WorkBuddy Cloud Service，应用 `wbapp_jwqpR9mxtPDdtzRU4simsZ`）**
  - 认证：邮箱验证码（OTP）登录/注册，会话由 SDK 管理并在本地持久化，新邮箱验证通过后自动建号；提供退出登录与登录态失效处理。
  - 数据库（PostgreSQL，Schema `public`）：
    - `bp_categories`：分类（名称、图标、颜色、排序、归档），唯一索引 `(owner_id, lower(name))`
    - `bp_expenses`：账单明细（金额单位为「分」、分类、发生时间、备注、标签数组、是否计入预算）
    - `bp_budgets`：月度预算（主键 `(owner_id, month)`，总额 + 分类子预算 JSONB）
    - `bp_settings`：用户设置（主键 `owner_id`，`month_start_day` 每月预算起始日 1–31，多端同步）
    - 四张业务表均启用行级权限 RLS：`owner_id = auth.uid()`，`owner_id` 默认 `auth.uid()`，客户端不传 `owner_id`。
    - `bp_revisions`：每用户账本修订号（同样受 RLS 保护）；四张业务表上的触发器 `bp_touch_revision()` 在任何 INSERT / UPDATE / DELETE 后递增该修订号，因此删除与设置修改也能被其他设备感知。
    - 函数 `bp_rev_stamp()`：一次 RPC 返回当前用户的修订号，供多端增量探测。
  - 前端接入层：`public/cloud.js`（SDK 封装、校验、映射、导入导出等业务读写），公开配置在 `public/cloud-config.js`。
- `public/`：原生 ES Module 单页应用（无构建步骤）
  - `app.js` 状态与视图、`parser.js` 快捷自然语言解析、`charts.js` 手写 SVG 图表
  - `vendor/workbuddy-cloud-sdk.js`：`@tencent-ai/workbuddy-cloud-sdk@dev` 的全局构建本地副本（`WorkBuddyCloud`）
  - `sw.js` + `manifest.webmanifest`：PWA 外壳离线缓存（`/.cloud/**` 与 `/api/**` 永不拦截），可添加到主屏幕
- `server.mjs`：零依赖 Node 静态服务器，仅托管 `public/` 并提供 `/api/health`；业务数据全部由浏览器经 SDK 直连云服务。
- 金额一律用整数「分」存储与计算，避免浮点误差；预算周期按本地时区与「每月起始日」（默认 1 号，可在「预算与设置」调整并同步各端；当月天数不足时自动取月末日）切分，跨周期自动沿用上个周期预算模板。概览/明细/统计/燃尽图/月度趋势均按当前起始日动态重算。
- 实时同步：各端每 2.5 秒轮询一次 `bp_rev_stamp()`，修订号变化才拉取全量账本与设置并重绘；本地写入成功后立即刷新。读取账本时先取修订号再读数据，避免并发写入造成漏同步。

## 本地运行

```bash
node server.mjs            # 默认 http://0.0.0.0:3000
PORT=8080 node server.mjs  # 指定端口
```

> 云服务要求页面与 `/.cloud/**` 同源，并且 Origin 必须是应用的已发布域名，因此登录、数据读写等云端能力需在已发布域名（如 `https://budgetpulse.app.workbuddy.host/?sharecode=...`）上验证，本机 `localhost` 仅用于查看界面。

## 数据备份

数据持久化在云服务数据库中，不随部署目录变化而丢失。仍建议在「设置 → 数据与备份」定期导出 JSON 备份；导入同时兼容 Web 备份（v2）与 macOS 版导出（v1），分类按 id / 名称映射。
