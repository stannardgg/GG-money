// BudgetPulse 云端接入层：通过 WorkBuddy Cloud SDK 使用真实 Auth 与 Database（PostgreSQL + RLS）。
// 所有账本读写均以当前登录会话身份发出；owner_id 由数据库默认值 auth.uid() 填充并由 RLS 强制隔离。

export class ApiError extends Error {
  constructor(message, status = 500, kind = 'unknown') {
    super(message);
    this.status = status;
    this.kind = kind;
  }
}

let _cloud = null;

export function initCloud() {
  if (_cloud) return true;
  const cfg = window.BP_PUBLIC_CONFIG;
  const lib = window.WorkBuddyCloud;
  if (!cfg || !lib || typeof lib.createWorkBuddyCloud !== 'function') return false;
  _cloud = lib.createWorkBuddyCloud({
    endpoint: cfg.endpoint,
    oauthRelayBaseUrl: cfg.oauthRelayBaseUrl,
    publishableKey: cfg.publishableKey,
  });
  return true;
}

function requireCloud() {
  if (!_cloud && !initCloud()) {
    throw new ApiError('云服务组件尚未加载完成，请检查网络后刷新页面重试', 0, 'network');
  }
  return _cloud;
}

// ---------- 常量与基础工具 ----------
const ICONS = ['food', 'transport', 'shopping', 'social', 'digital', 'other',
  'coffee', 'home', 'health', 'gift', 'travel', 'book'];
const DEFAULT_CATEGORIES = [
  ['餐饮零食', 'food', '#FF9500'],
  ['交通出行', 'transport', '#0A84FF'],
  ['购物娱乐', 'shopping', '#FF375F'],
  ['社交聚餐', 'social', '#BF5AF2'],
  ['数码订阅', 'digital', '#5E5CE6'],
  ['其他额外', 'other', '#8E8E93'],
];
const PALETTE = ['#FF9500', '#0A84FF', '#FF375F', '#BF5AF2', '#5E5CE6', '#8E8E93', '#34C759', '#FFD60A', '#64D2FF'];

const nowIso = () => new Date().toISOString();
function uuid() {
  if (globalThis.crypto && typeof globalThis.crypto.randomUUID === 'function') return globalThis.crypto.randomUUID();
  return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (c) => {
    const r = (Math.random() * 16) | 0;
    return (c === 'x' ? r : (r & 0x3) | 0x8).toString(16);
  });
}
function sanitizeText(v, max) {
  if (typeof v !== 'string') return '';
  return v.replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F]/g, '').trim().slice(0, max);
}
function sanitizeTags(v) {
  if (!Array.isArray(v)) return [];
  const out = [];
  for (const t of v.slice(0, 20)) {
    const s = sanitizeText(String(t), 24).replace(/^#+/, '');
    if (s && !out.includes(s)) out.push(s);
  }
  return out;
}
function isMonthKey(v) { return typeof v === 'string' && /^\d{4}-(0[1-9]|1[0-2])$/.test(v); }
function shiftMonthKey(monthKey, delta) {
  const [y, m] = monthKey.split('-').map(Number);
  const total = y * 12 + (m - 1) + delta;
  return `${Math.floor(total / 12)}-${String(((total % 12) + 12) % 12 + 1).padStart(2, '0')}`;
}
function daysInMonth(monthKey) {
  const [y, m] = monthKey.split('-').map(Number);
  return new Date(Date.UTC(y, m, 0)).getUTCDate();
}
function shanghaiParts(date = new Date()) {
  const fmt = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Shanghai', year: 'numeric', month: '2-digit', day: '2-digit',
    hour: '2-digit', minute: '2-digit', hour12: false,
  });
  const out = {};
  for (const p of fmt.formatToParts(date)) if (p.type !== 'literal') out[p.type] = p.value;
  return {
    year: Number(out.year), month: Number(out.month), day: Number(out.day),
    hour: out.hour === '24' ? 0 : Number(out.hour),
  };
}

// ---------- 错误归一化 ----------
function authError(error, context = 'otp') {
  if (error instanceof ApiError) return error;
  const kind = error?.kind;
  const raw = String(error?.message || '');
  if (kind === 'network' || kind === 'backend-unavailable') {
    return new ApiError('网络连接失败，请检查网络后重试', 0, kind === 'network' ? 'network' : 'backend-unavailable');
  }
  if (kind === 'rate-limited' || error?.status === 429) {
    return new ApiError('操作过于频繁，请稍后再试', 429, 'rate-limited');
  }
  if (kind === 'unauthenticated' || kind === 'invalid_grant') {
    return new ApiError(context === 'login' ? '邮箱或密码不正确' : '验证码错误或已过期，请重新获取', 401, 'unauthenticated');
  }
  if (kind === 'permission-denied' || error?.status === 403) {
    return new ApiError(raw && /[\u4e00-\u9fa5]/.test(raw) ? raw : '当前操作未被允许，请确认登录状态或联系应用管理员', 403, 'permission-denied');
  }
  if (kind === 'invalid-request' || error?.status === 400) {
    return new ApiError(raw && /[\u4e00-\u9fa5]/.test(raw) ? raw : (raw || '请求信息不合法，请检查后重试'), 400, 'invalid-request');
  }
  return new ApiError(raw && /[\u4e00-\u9fa5]/.test(raw) ? raw : (raw || '服务暂时不可用，请稍后重试'), error?.status || 500, kind || 'unknown');
}

function dbError(error, fallback = '操作失败', duplicateMessage = null) {
  if (error instanceof ApiError) return error;
  const code = error?.code;
  const raw = String(error?.message || '');
  if (code === '23505') return new ApiError(duplicateMessage || '数据已存在，请刷新后重试', 409, 'conflict');
  if (code === '42501' || code === '42P01' || code === 'PGRST202' || code === 'PGRST301' || code === 'PGRST205') {
    return new ApiError('云端数据访问失败，请稍后重试', 500, 'backend');
  }
  if (/JWT|not authenticated|unauthorized|401/i.test(raw)) {
    return new ApiError('登录状态已失效，请重新登录', 401, 'unauthenticated');
  }
  if (!code && /fetch|network|load failed|failed to fetch|timeout|aborted|econn/i.test(raw)) {
    return new ApiError('网络连接失败，请检查网络后重试', 0, 'network');
  }
  if (/JWT|not authenticated|unauthorized/i.test(raw)) {
    return new ApiError('登录状态已失效，请重新登录', 401, 'unauthenticated');
  }
  return new ApiError(raw || fallback, 500, 'unknown');
}

async function run(query, fallback, duplicateMessage = null) {
  let res;
  try { res = await query; } catch (err) { throw dbError(err, fallback, duplicateMessage); }
  if (res && res.error) throw dbError(res.error, fallback, duplicateMessage);
  return res ? res.data : null;
}

// ---------- 映射 ----------
function toCategory(row) {
  return {
    id: row.id,
    name: row.name,
    icon: ICONS.includes(row.icon) ? row.icon : 'other',
    colorHex: /^#[0-9a-fA-F]{6}$/.test(row.color_hex || '') ? row.color_hex : '#8E8E93',
    sortOrder: Number.isFinite(Number(row.sort_order)) ? Number(row.sort_order) : 0,
    isArchived: !!row.is_archived,
    updatedAt: row.updated_at,
  };
}
function toExpense(row) {
  return {
    id: row.id,
    amountCents: Number(row.amount_cents) || 0,
    categoryId: row.category_id || null,
    occurredAt: row.occurred_at,
    note: row.note || '',
    tags: Array.isArray(row.tags) ? row.tags : [],
    countsTowardBudget: row.counts_toward_budget !== false,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
  };
}
function normalizeLimits(obj) {
  const out = {};
  if (obj && typeof obj === 'object') {
    for (const [k, v] of Object.entries(obj)) {
      const n = Number(v);
      if (Number.isFinite(n) && n > 0) out[k] = Math.round(n);
    }
  }
  return out;
}
function toBudget(row) {
  return {
    totalLimitCents: Math.max(0, Number(row.total_limit_cents) || 0),
    categoryLimits: normalizeLimits(row.category_limits),
    updatedAt: row.updated_at,
  };
}
function clampStartDay(v, fallback = 1) {
  const n = Number(v);
  return Number.isInteger(n) && n >= 1 && n <= 31 ? n : fallback;
}
function toSettings(row) {
  return { monthStartDay: clampStartDay(row?.month_start_day, 1) };
}

// ---------- 认证 ----------
async function currentAuthUser(session) {
  const c = requireCloud();
  let current = session;
  if (!current) {
    let sessionRes;
    try { sessionRes = await c.auth.getSession(); } catch (err) { throw authError(err, 'session'); }
    if (sessionRes.error) throw authError(sessionRes.error, 'session');
    current = sessionRes.data;
    if (!current) return null;
  }
  let info = current.user || {};
  try {
    const me = await c.auth.getUser();
    if (!me.error && me.data) info = { ...info, ...me.data };
  } catch { /* 使用会话中的用户信息兜底 */ }
  const raw = info.raw || {};
  const email = info.email || raw.email || '';
  const name = info.name || raw.name || (email ? email.split('@')[0] : '用户');
  const id = info.id || raw.sub || raw.uid || '';
  if (!id && !email) return null;
  return { id: String(id || email), email, name };
}

export async function restoreUser() {
  const c = requireCloud();
  let res;
  try { res = await c.auth.getSession(); } catch (err) { throw authError(err, 'session'); }
  if (res.error) {
    if (res.error.kind === 'unauthenticated' || res.error.kind === 'invalid_grant') return null;
    throw authError(res.error, 'session');
  }
  if (!res.data) return null;
  return currentAuthUser(res.data);
}

export async function signInWithPassword(email, password) {
  const c = requireCloud();
  const res = await c.auth.signInWithPassword({ email, password });
  if (res.error) throw authError(res.error, 'login');
  const user = await currentAuthUser();
  if (!user) throw new ApiError('登录失败，请重试', 401, 'unauthenticated');
  return { user };
}

export async function sendEmailCode(email) {
  const c = requireCloud();
  const res = await c.auth.sendOtp({ email });
  if (res.error) throw authError(res.error, 'otp');
  return { verificationId: res.data.verificationId, isExistingUser: res.data.isExistingUser === true };
}

export async function verifyEmailCode({ email, verificationId, isExistingUser, token, password }) {
  const c = requireCloud();
  const params = { email, verificationId, isExistingUser: !!isExistingUser, token };
  if (!isExistingUser && password) params.password = password;
  const res = await c.auth.verifyOtp(params);
  if (res.error) throw authError(res.error, 'otp');
  const user = await currentAuthUser();
  if (!user) throw new ApiError('登录状态未能建立，请重试', 401, 'unauthenticated');
  return { user, isNewUser: !isExistingUser };
}

export async function logout() {
  const c = requireCloud();
  try { await c.auth.signOut(); } catch { /* 本地会话会在 SDK 内部清除 */ }
  return { ok: true };
}

export function onAuthChange(callback) {
  try {
    const c = requireCloud();
    return c.auth.onAuthStateChange((event, session) => callback(event, session));
  } catch { return () => {}; }
}

// ---------- 同步戳（每用户账本修订号：任何插入/更新/删除都会由触发器递增） ----------
export async function getSyncStamp() {
  const c = requireCloud();
  const res = await c.database.rpc('bp_rev_stamp');
  if (res?.error) throw dbError(res.error, '同步状态失败');
  let data = res?.data;
  if (Array.isArray(data)) data = data[0];
  if (data && typeof data === 'object') {
    return 'rev:' + String(data.bp_rev_stamp ?? data.rev ?? JSON.stringify(data));
  }
  return 'rev:' + String(data ?? 0);
}
async function getSyncStampSafe() {
  try { return await getSyncStamp(); } catch { return null; }
}

// ---------- 初始化默认分类 ----------
async function seedDefaultCategories() {
  const c = requireCloud();
  const rows = DEFAULT_CATEGORIES.map(([name, icon, colorHex], i) => ({
    id: uuid(), name, icon, color_hex: colorHex, sort_order: i, is_archived: false,
  }));
  const res = await c.database.from('bp_categories').insert(rows);
  if (res?.error) {
    // 并发初始化时唯一索引冲突：说明其他端已写入，读取即可
    if (res.error.code === '23505') return;
    throw dbError(res.error, '初始化分类失败');
  }
}

async function upsertBudgetRow(month, budget) {
  const c = requireCloud();
  const payload = {
    month,
    total_limit_cents: budget.totalLimitCents,
    category_limits: budget.categoryLimits,
    updated_at: budget.updatedAt || nowIso(),
  };
  const res = await c.database.from('bp_budgets')
    .upsert(payload, { onConflict: 'owner_id,month' })
    .select();
  if (res?.error) throw dbError(res.error, '保存预算失败');
  if (!Array.isArray(res.data) || !res.data.length) throw new ApiError('保存预算失败，请重试', 500, 'backend');
  return toBudget(res.data[0]);
}

// ---------- 读取完整账本 ----------
export async function fetchState(month) {
  const c = requireCloud();
  // 先取修订号再读数据：期间发生的任何写入都会让下次轮询的修订号更新，不会漏掉变更
  const stamp = await getSyncStampSafe();
  const [catRows, expRows, budgetRows, settingRows] = await Promise.all([
    run(c.database.from('bp_categories').select('*').order('sort_order', { ascending: true }), '加载分类失败'),
    run(c.database.from('bp_expenses').select('*').order('occurred_at', { ascending: false }), '加载账单失败'),
    run(c.database.from('bp_budgets').select('*'), '加载预算失败'),
    run(c.database.from('bp_settings').select('*').limit(1), '加载设置失败'),
  ]);
  let categories = (catRows || []).map(toCategory);
  const expenses = (expRows || []).map(toExpense);
  const budgets = {};
  for (const row of budgetRows || []) {
    if (isMonthKey(row.month)) budgets[row.month] = toBudget(row);
  }
  const settings = settingRows && settingRows.length ? toSettings(settingRows[0]) : { monthStartDay: 1 };

  if (!categories.length) {
    await seedDefaultCategories();
    const rows = await run(c.database.from('bp_categories').select('*').order('sort_order', { ascending: true }), '加载分类失败');
    categories = (rows || []).map(toCategory);
  }

  // 新月自动沿用最近一个月的预算模板（总预算 + 分类子预算）
  if (isMonthKey(month) && !budgets[month]) {
    const prevKeys = Object.keys(budgets).filter((k) => k < month).sort();
    if (prevKeys.length) {
      const prev = budgets[prevKeys[prevKeys.length - 1]];
      const carried = {
        totalLimitCents: prev.totalLimitCents,
        categoryLimits: { ...prev.categoryLimits },
        updatedAt: nowIso(),
      };
      budgets[month] = await upsertBudgetRow(month, carried);
    }
  }

  return { categories, expenses, budgets, settings, stamp, serverTime: nowIso() };
}

// ---------- 用户设置（每月起始日，多端同步） ----------
export async function putSettings(body) {
  const day = Number(body?.monthStartDay);
  if (!Number.isInteger(day) || day < 1 || day > 31) {
    throw new ApiError('每月起始日应为 1–31 号', 400, 'invalid-request');
  }
  const c = requireCloud();
  const row = { month_start_day: day, updated_at: nowIso() };
  const res = await c.database.from('bp_settings').upsert(row, { onConflict: 'owner_id' }).select();
  if (res?.error) throw dbError(res.error, '保存每月起始日失败');
  if (!Array.isArray(res.data) || !res.data.length) throw new ApiError('保存每月起始日失败，请重试', 500, 'backend');
  return { settings: toSettings(res.data[0]) };
}

// ---------- 账单 ----------
function expenseCore(body) {
  const amountCents = Number(body.amountCents);
  if (!Number.isInteger(amountCents) || amountCents < 1 || amountCents > 100000000000) {
    throw new ApiError('金额不合法', 400, 'invalid-request');
  }
  const occurred = new Date(body.occurredAt);
  if (Number.isNaN(occurred.getTime())) throw new ApiError('发生时间不合法', 400, 'invalid-request');
  return {
    amount_cents: amountCents,
    category_id: typeof body.categoryId === 'string' && body.categoryId ? body.categoryId : null,
    occurred_at: occurred.toISOString(),
    note: sanitizeText(body.note ?? '', 200),
    tags: sanitizeTags(body.tags),
    counts_toward_budget: body.countsTowardBudget !== false,
  };
}

export async function saveExpense(body) {
  const c = requireCloud();
  const core = expenseCore(body);
  if (typeof body.id === 'string' && body.id) {
    const data = await run(
      c.database.from('bp_expenses').update({ ...core, updated_at: nowIso() }).eq('id', body.id).select(),
      '保存账单失败'
    );
    if (!Array.isArray(data) || !data.length) throw new ApiError('账单不存在或已被删除', 404, 'not-found');
    return { expense: toExpense(data[0]) };
  }
  const id = uuid();
  const data = await run(
    c.database.from('bp_expenses').insert({ id, ...core }).select(),
    '保存账单失败'
  );
  if (!Array.isArray(data) || !data.length) throw new ApiError('保存账单失败，请重试', 500, 'backend');
  return { expense: toExpense(data[0]) };
}

export async function deleteExpense(id) {
  const c = requireCloud();
  const data = await run(c.database.from('bp_expenses').delete().eq('id', id).select(), '删除账单失败');
  if (!Array.isArray(data) || !data.length) throw new ApiError('账单不存在或已被删除', 404, 'not-found');
  return { ok: true };
}

// ---------- 分类 ----------
export async function createCategory(body) {
  const c = requireCloud();
  const name = sanitizeText(body.name ?? '', 20);
  if (!name) throw new ApiError('分类名称不能为空', 400, 'invalid-request');
  const lastRows = await run(
    c.database.from('bp_categories').select('sort_order').order('sort_order', { ascending: false }).limit(1),
    '创建分类失败'
  );
  const sortOrder = (Array.isArray(lastRows) && lastRows.length ? Number(lastRows[0].sort_order) || 0 : -1) + 1;
  const row = {
    id: uuid(),
    name,
    icon: ICONS.includes(body.icon) ? body.icon : 'other',
    color_hex: /^#[0-9a-fA-F]{6}$/.test(body.colorHex || '') ? body.colorHex : '#8E8E93',
    sort_order: sortOrder,
    is_archived: false,
  };
  const data = await run(
    c.database.from('bp_categories').insert(row).select(),
    '创建分类失败',
    '分类名称已存在'
  );
  if (!Array.isArray(data) || !data.length) throw new ApiError('创建分类失败，请重试', 500, 'backend');
  return { category: toCategory(data[0]) };
}

export async function updateCategory(id, body) {
  const c = requireCloud();
  const patch = { updated_at: nowIso() };
  if (body.name !== undefined) {
    const name = sanitizeText(String(body.name), 20);
    if (!name) throw new ApiError('分类名称不能为空', 400, 'invalid-request');
    patch.name = name;
  }
  if (body.icon !== undefined && ICONS.includes(body.icon)) patch.icon = body.icon;
  if (body.colorHex !== undefined && /^#[0-9a-fA-F]{6}$/.test(body.colorHex)) patch.color_hex = body.colorHex;
  if (body.isArchived !== undefined) patch.is_archived = !!body.isArchived;
  const data = await run(
    c.database.from('bp_categories').update(patch).eq('id', id).select(),
    '更新分类失败',
    '分类名称已存在'
  );
  if (!Array.isArray(data) || !data.length) throw new ApiError('分类不存在', 404, 'not-found');
  return { category: toCategory(data[0]) };
}

export async function reorderCategories(ids) {
  const c = requireCloud();
  if (!Array.isArray(ids) || !ids.length) throw new ApiError('缺少分类顺序', 400, 'invalid-request');
  const rows = await run(c.database.from('bp_categories').select('id, sort_order'), '调整分类顺序失败');
  const all = (rows || []).sort((a, b) => (Number(a.sort_order) || 0) - (Number(b.sort_order) || 0));
  const known = new Set(all.map((r) => r.id));
  if (!ids.every((id) => known.has(id))) throw new ApiError('分类不存在', 400, 'invalid-request');
  const ordered = [...ids, ...all.filter((r) => !ids.includes(r.id)).map((r) => r.id)];
  const now = nowIso();
  for (let i = 0; i < ordered.length; i += 1) {
    const current = all.find((r) => r.id === ordered[i]);
    if (current && Number(current.sort_order) === i) continue;
    const data = await run(
      c.database.from('bp_categories').update({ sort_order: i, updated_at: now }).eq('id', ordered[i]).select(),
      '调整分类顺序失败'
    );
    if (!Array.isArray(data) || !data.length) throw new ApiError('分类不存在', 404, 'not-found');
  }
  return { ok: true };
}

export async function deleteCategory(id) {
  const c = requireCloud();
  let countRes;
  try {
    countRes = await c.database.from('bp_expenses').select('id', { count: 'exact', head: true }).eq('category_id', id);
  } catch (err) { throw dbError(err, '删除分类失败'); }
  if (countRes?.error) throw dbError(countRes.error, '删除分类失败');
  const usedCount = Number(countRes?.count ?? 0);
  if (usedCount > 0) throw new ApiError('该分类已有历史账单，不能删除，请改为归档', 409, 'conflict');

  const deleted = await run(c.database.from('bp_categories').delete().eq('id', id).select(), '删除分类失败');
  if (!Array.isArray(deleted) || !deleted.length) throw new ApiError('分类不存在', 404, 'not-found');

  const budgetRows = await run(c.database.from('bp_budgets').select('*'), '删除分类失败');
  for (const row of budgetRows || []) {
    const limits = normalizeLimits(row.category_limits);
    if (!(id in limits)) continue;
    delete limits[id];
    await run(
      c.database.from('bp_budgets').update({ category_limits: limits, updated_at: nowIso() }).eq('month', row.month).select(),
      '删除分类失败'
    );
  }
  return { ok: true };
}

// ---------- 预算 ----------
export async function putBudget(month, body) {
  if (!isMonthKey(month)) throw new ApiError('月份格式应为 YYYY-MM', 400, 'invalid-request');
  const total = Number(body.totalLimitCents ?? 0);
  if (!Number.isInteger(total) || total < 0 || total > 100000000000) {
    throw new ApiError('总预算不合法', 400, 'invalid-request');
  }
  const c = requireCloud();
  const catRows = await run(c.database.from('bp_categories').select('id'), '保存预算失败');
  const known = new Set((catRows || []).map((r) => r.id));
  const categoryLimits = {};
  if (body.categoryLimits && typeof body.categoryLimits === 'object') {
    for (const [cid, val] of Object.entries(body.categoryLimits)) {
      if (!known.has(cid)) continue;
      const n = Number(val);
      if (!Number.isInteger(n) || n < 0 || n > 100000000000) throw new ApiError('分类预算不合法', 400, 'invalid-request');
      if (n > 0) categoryLimits[cid] = n;
    }
  }
  const budget = await upsertBudgetRow(month, { totalLimitCents: total, categoryLimits, updatedAt: nowIso() });
  return { budget };
}

// ---------- 重置 ----------
export async function resetAll() {
  const c = requireCloud();
  await run(c.database.from('bp_expenses').delete().neq('id', ''), '清空账单失败');
  await run(c.database.from('bp_budgets').delete().neq('month', ''), '清空预算失败');
  await run(c.database.from('bp_categories').delete().neq('id', ''), '清空分类失败');
  await seedDefaultCategories();
  return { ok: true };
}

// ---------- 示例数据（与原 macOS / 服务端相同的确定性生成逻辑） ----------
const SAMPLE_PLAN = [
  { category: '餐饮零食', notes: ['咖啡'], min: 2800, max: 3800, tags: ['日常'] },
  { category: '餐饮零食', notes: ['外卖午餐'], min: 3200, max: 4800, tags: [] },
  { category: '餐饮零食', notes: ['奶茶'], min: 1600, max: 2400, tags: ['冲动消费'] },
  { category: '交通出行', notes: ['打车'], min: 2400, max: 4600, tags: ['可报销'] },
  { category: '数码订阅', notes: ['iCloud 订阅'], min: 2100, max: 2100, tags: ['固定订阅'] },
  { category: '餐饮零食', notes: ['便利店零食'], min: 1200, max: 2800, tags: [] },
  { category: '购物娱乐', notes: ['日用品补货'], min: 4500, max: 11000, tags: [] },
  { category: '餐饮零食', notes: ['早餐'], min: 1000, max: 1800, tags: [] },
  { category: '交通出行', notes: ['地铁'], min: 400, max: 800, tags: [] },
  { category: '社交聚餐', notes: ['朋友聚餐'], min: 16000, max: 26800, tags: ['社交'] },
  { category: '餐饮零食', notes: ['水果'], min: 2000, max: 3400, tags: [] },
  { category: '数码订阅', notes: ['视频会员续费'], min: 2500, max: 2500, tags: ['固定订阅'] },
  { category: '购物娱乐', notes: ['电影票'], min: 4500, max: 6800, tags: ['周末'] },
  { category: '餐饮零食', notes: ['外卖晚餐'], min: 3400, max: 5600, tags: [] },
  { category: '交通出行', notes: ['共享单车'], min: 200, max: 500, tags: [] },
  { category: '其他额外', notes: ['冲动消费'], min: 5900, max: 19900, tags: ['冲动消费'] },
  { category: '购物娱乐', notes: ['换季衣服'], min: 19900, max: 39900, tags: [] },
  { category: '餐饮零食', notes: ['咖啡'], min: 2800, max: 3800, tags: ['日常'] },
  { category: '社交聚餐', notes: ['火锅'], min: 18800, max: 29800, tags: ['社交'] },
  { category: '交通出行', notes: ['高铁票'], min: 16500, max: 24500, tags: ['出行'] },
  { category: '数码订阅', notes: ['AI 工具订阅'], min: 14500, max: 14500, tags: ['固定订阅'] },
  { category: '其他额外', notes: ['临时买书'], min: 4200, max: 8800, tags: ['学习'] },
  { category: '餐饮零食', notes: ['下午茶'], min: 2200, max: 3600, tags: [] },
  { category: '购物娱乐', notes: ['游戏充值'], min: 6800, max: 12800, tags: ['娱乐'] },
  { category: '购物娱乐', notes: ['数码配件'], min: 9900, max: 25900, tags: [] },
  { category: '其他额外', notes: ['人情礼金'], min: 20000, max: 30000, tags: ['人情'] },
  { category: '交通出行', notes: ['打车'], min: 2600, max: 5200, tags: ['可报销'] },
  { category: '餐饮零食', notes: ['周末早午餐'], min: 4500, max: 7800, tags: ['周末'] },
];
const MONTHLY_TOTALS = [360000, 380000, 420000, 350000, 390000, 400000];
const SAMPLE_CAT_LIMITS = { 餐饮零食: 120000, 交通出行: 50000, 购物娱乐: 80000, 社交聚餐: 120000, 数码订阅: 30000, 其他额外: 40000 };

function generateSampleMonth(monthKey, maxDay, catByName) {
  const [year, month] = monthKey.split('-').map(Number);
  const MASK = (1n << 64n) - 1n;
  const A = 6364136223846793005n;
  const C = 1442695040888963407n;
  let seed = (BigInt(year * 100 + month) * A + C) & MASK;
  const next = () => {
    seed = (seed * A + C) & MASK;
    return Number(seed >> 33n);
  };
  const entries = [];
  const count = SAMPLE_PLAN.length;
  SAMPLE_PLAN.forEach((slot, index) => {
    const base = ((index + 1) / (count + 1)) * maxDay;
    const jitter = ((next() % 1000) / 1000 - 0.5) * 1.2;
    const day = Math.min(maxDay, Math.max(1, Math.round(base + jitter)));
    const span = slot.max - slot.min;
    const cents = slot.min + (next() % (span + 1));
    const note = slot.notes[next() % slot.notes.length];
    const hour = 8 + (next() % 14);
    const minute = next() % 60;
    const occurred = new Date(`${monthKey}-${String(day).padStart(2, '0')}T${String(hour).padStart(2, '0')}:${String(minute).padStart(2, '0')}:00+08:00`);
    entries.push({
      id: uuid(),
      amount_cents: cents,
      category_id: catByName.get(slot.category)?.id ?? null,
      occurred_at: occurred.toISOString(),
      note,
      tags: [...slot.tags],
      counts_toward_budget: true,
    });
  });
  return entries;
}

async function insertChunks(table, rows, onConflict = undefined) {
  const c = requireCloud();
  const chunkSize = 80;
  for (let i = 0; i < rows.length; i += chunkSize) {
    const chunk = rows.slice(i, i + chunkSize);
    const query = onConflict
      ? c.database.from(table).upsert(chunk, { onConflict })
      : c.database.from(table).insert(chunk);
    const res = await query;
    if (res?.error) throw dbError(res.error, '写入云端数据失败');
  }
}

export async function loadSample() {
  const c = requireCloud();
  const catRows = await run(c.database.from('bp_categories').select('*'), '载入示例数据失败');
  const catByName = new Map((catRows || []).map((row) => [row.name, toCategory(row)]));
  let nextSort = (catRows || []).reduce((m, r) => Math.max(m, Number(r.sort_order) || 0), -1) + 1;
  const newCats = [];
  for (const [name, icon, colorHex] of DEFAULT_CATEGORIES) {
    if (!catByName.has(name)) {
      const cat = { id: uuid(), name, icon, color_hex: colorHex, sort_order: nextSort++, is_archived: false };
      newCats.push(cat);
      catByName.set(name, toCategory(cat));
    }
  }
  if (newCats.length) {
    const res = await c.database.from('bp_categories').insert(newCats);
    if (res?.error && res.error.code !== '23505') throw dbError(res.error, '载入示例数据失败');
  }

  const now = shanghaiParts();
  const currentKey = `${now.year}-${String(now.month).padStart(2, '0')}`;
  const allEntries = [];
  const budgetRows = [];
  for (let offset = -5; offset <= 0; offset += 1) {
    const key = shiftMonthKey(currentKey, offset);
    const categoryLimits = {};
    for (const [name, cents] of Object.entries(SAMPLE_CAT_LIMITS)) {
      const cat = catByName.get(name);
      if (cat) categoryLimits[cat.id] = cents;
    }
    const maxDay = offset === 0 ? now.day : daysInMonth(key);
    const entries = generateSampleMonth(key, maxDay, catByName);
    allEntries.push(...entries);
    budgetRows.push({
      month: key,
      total_limit_cents: MONTHLY_TOTALS[offset + 5] ?? 400000,
      category_limits: categoryLimits,
      updated_at: nowIso(),
    });
  }
  await insertChunks('bp_expenses', allEntries);
  for (const row of budgetRows) {
    const res = await c.database.from('bp_budgets').upsert(row, { onConflict: 'owner_id,month' });
    if (res?.error) throw dbError(res.error, '写入示例预算失败');
  }
  return { added: allEntries.length };
}

// ---------- 导入（兼容 Web v2 与 macOS v1 备份） ----------
function parseExpenseRaw(raw) {
  if (!raw || typeof raw !== 'object') return null;
  const occurredRaw = raw.occurredAt || raw.occurred_at;
  const occurred = new Date(occurredRaw);
  if (Number.isNaN(occurred.getTime())) return null;
  if (typeof raw.amountCents === 'number') {
    if (!Number.isInteger(raw.amountCents) || raw.amountCents <= 0) return null;
    return {
      legacyId: typeof raw.id === 'string' && raw.id ? raw.id : uuid(),
      amount_cents: raw.amountCents,
      categoryRef: typeof raw.categoryId === 'string' && raw.categoryId ? raw.categoryId : null,
      categoryName: typeof raw.categoryName === 'string' && raw.categoryName ? raw.categoryName : null,
      occurred_at: occurred.toISOString(),
      note: sanitizeText(raw.note ?? '', 200),
      tags: sanitizeTags(raw.tags),
      counts_toward_budget: raw.countsTowardBudget !== false,
      created_at: typeof raw.createdAt === 'string' ? raw.createdAt : nowIso(),
    };
  }
  if (raw.amount !== undefined) {
    const amountStr = String(raw.amount);
    if (!/^\d+(\.\d{1,2})?$/.test(amountStr)) return null;
    const cents = Math.round(Number(amountStr) * 100);
    if (!(cents > 0)) return null;
    return {
      legacyId: typeof raw.id === 'string' && raw.id ? raw.id : uuid(),
      amount_cents: cents,
      categoryRef: null,
      categoryName: typeof raw.category === 'string' && raw.category ? raw.category : '未分类',
      occurred_at: occurred.toISOString(),
      note: sanitizeText(raw.note ?? '', 200),
      tags: sanitizeTags(raw.tags),
      counts_toward_budget: raw.counts_toward_budget !== false,
      created_at: typeof raw.created_at === 'string' ? raw.created_at : nowIso(),
    };
  }
  return null;
}

export async function importData(mode, payload) {
  if (!payload || typeof payload !== 'object') throw new ApiError('备份文件内容不合法', 400, 'invalid-request');
  const replace = mode === 'replace';
  const c = requireCloud();
  const catRows = await run(c.database.from('bp_categories').select('*'), '导入失败');
  const cats = (catRows || []).map(toCategory);
  const catByName = new Map(cats.map((cat) => [cat.name, cat]));
  const catById = new Map(cats.map((cat) => [cat.id, cat]));
  const idMap = new Map(); // 备份中的分类 id -> 当前账号分类 id
  let nextSort = cats.reduce((m, cat) => Math.max(m, cat.sortOrder), -1) + 1;

  const ensureCategory = async (name) => {
    const clean = sanitizeText(String(name || '未分类'), 20) || '未分类';
    if (catByName.has(clean)) return catByName.get(clean);
    const cat = {
      id: uuid(), name: clean, icon: 'other',
      color_hex: PALETTE[catById.size % PALETTE.length],
      sort_order: nextSort++, is_archived: false,
    };
    const res = await c.database.from('bp_categories').insert(cat).select();
    if (res?.error) throw dbError(res.error, '导入分类失败');
    const mapped = toCategory(res.data[0]);
    catByName.set(clean, mapped);
    catById.set(mapped.id, mapped);
    return mapped;
  };

  if (Array.isArray(payload.categories)) {
    for (const raw of payload.categories) {
      if (!raw || typeof raw !== 'object') continue;
      const name = sanitizeText(String(raw.name || ''), 20);
      if (!name) continue;
      const existing = catByName.get(name);
      if (existing) {
        if (typeof raw.id === 'string' && raw.id) idMap.set(raw.id, existing.id);
        continue;
      }
      const created = await ensureCategory(name);
      if (typeof raw.id === 'string' && raw.id) idMap.set(raw.id, created.id);
      const patch = {};
      if (ICONS.includes(raw.icon) && raw.icon !== created.icon) patch.icon = raw.icon;
      if (/^#[0-9a-fA-F]{6}$/.test(raw.colorHex || '') && raw.colorHex !== created.colorHex) patch.color_hex = raw.colorHex;
      if (raw.isArchived && !created.isArchived) patch.is_archived = true;
      if (Object.keys(patch).length) {
        const res = await c.database.from('bp_categories').update({ ...patch, updated_at: nowIso() }).eq('id', created.id).select();
        if (res?.error) throw dbError(res.error, '导入分类失败');
        // 分类曾因备份携带而被创建，甚至已追加到上方 map；idMap 已指向当前 id
      }
    }
  }

  if (replace) {
    await run(c.database.from('bp_expenses').delete().neq('id', ''), '清空账单失败');
    await run(c.database.from('bp_budgets').delete().neq('month', ''), '清空预算失败');
  }

  let imported = 0;
  const expenseMap = new Map();
  if (Array.isArray(payload.expenses)) {
    for (const raw of payload.expenses) {
      const parsed = parseExpenseRaw(raw);
      if (!parsed) continue;
      let categoryId = null;
      if (parsed.categoryRef && catById.has(parsed.categoryRef)) categoryId = parsed.categoryRef;
      else if (parsed.categoryRef && idMap.has(parsed.categoryRef)) categoryId = idMap.get(parsed.categoryRef);
      else if (parsed.categoryName) categoryId = (await ensureCategory(parsed.categoryName)).id;
      const id = replace ? uuid() : parsed.legacyId;
      expenseMap.set(id, {
        id,
        amount_cents: parsed.amount_cents,
        category_id: categoryId,
        occurred_at: parsed.occurred_at,
        note: parsed.note,
        tags: parsed.tags,
        counts_toward_budget: parsed.counts_toward_budget,
        created_at: parsed.created_at,
        updated_at: nowIso(),
      });
      imported += 1;
    }
  }
  if (expenseMap.size) await insertChunks('bp_expenses', [...expenseMap.values()], 'id');

  if (Array.isArray(payload.budgets)) {
    const budgetMap = new Map();
    for (const b of payload.budgets) {
      if (!b || typeof b !== 'object') continue;
      const month = b.month || b.monthKey;
      if (!isMonthKey(month)) continue;
      let total = null;
      if (typeof b.totalLimitCents === 'number') total = Math.max(0, Math.round(b.totalLimitCents));
      else if (b.total_limit !== undefined && /^\d+(\.\d{1,2})?$/.test(String(b.total_limit))) total = Math.round(Number(b.total_limit) * 100);
      if (total === null) continue;
      const categoryLimits = {};
      if (b.categoryLimits && typeof b.categoryLimits === 'object') {
        for (const [oldId, val] of Object.entries(b.categoryLimits)) {
          const mappedId = catById.has(oldId) ? oldId : idMap.get(oldId);
          if (mappedId && Number.isInteger(val) && val > 0) categoryLimits[mappedId] = val;
        }
      }
      budgetMap.set(month, {
        month,
        total_limit_cents: total,
        category_limits: categoryLimits,
        updated_at: nowIso(),
      });
    }
    for (const row of budgetMap.values()) {
      const res = await c.database.from('bp_budgets').upsert(row, { onConflict: 'owner_id,month' });
      if (res?.error) throw dbError(res.error, '导入预算失败');
    }
  }
  return { imported, mode: replace ? 'replace' : 'merge' };
}

// ---------- 兼容原有 REST 风格调用路径的路由 ----------
export async function cloudApi(method, path, body = null) {
  const url = new URL(path, 'http://local.invalid');
  const p = url.pathname;
  if (method === 'GET' && p === '/api/state') return fetchState(url.searchParams.get('month'));
  if (method === 'POST' && p === '/api/expenses') return saveExpense(body || {});
  let m = p.match(/^\/api\/expenses\/([^/]+)$/);
  if (method === 'DELETE' && m) return deleteExpense(decodeURIComponent(m[1]));
  if (method === 'POST' && p === '/api/categories') return createCategory(body || {});
  if (method === 'POST' && p === '/api/categories/reorder') return reorderCategories(body?.ids);
  m = p.match(/^\/api\/categories\/([^/]+)$/);
  if (method === 'PATCH' && m) return updateCategory(decodeURIComponent(m[1]), body || {});
  if (method === 'DELETE' && m) return deleteCategory(decodeURIComponent(m[1]));
  m = p.match(/^\/api\/budgets\/(\d{4}-\d{2})$/);
  if (method === 'PUT' && m) return putBudget(m[1], body || {});
  if (method === 'PUT' && p === '/api/settings') return putSettings(body || {});
  if (method === 'POST' && p === '/api/sample') return loadSample();
  if (method === 'POST' && p === '/api/reset') return resetAll();
  if (method === 'POST' && p === '/api/import') return importData(body?.mode === 'replace' ? 'replace' : 'merge', body?.payload);
  if (method === 'POST' && p === '/api/logout') return logout();
  if (method === 'GET' && p === '/api/me') {
    const user = await restoreUser();
    if (!user) throw new ApiError('请先登录', 401, 'unauthenticated');
    return { user };
  }
  throw new ApiError('接口不存在', 404, 'not-found');
}
