import { parseQuick, parseAmountToCents, centsToInput } from './parser.js';
import { burndownSVG, donutSVG, barsSVG, trendSVG } from './charts.js';
import {
  initCloud, cloudApi, restoreUser, sendEmailCode, verifyEmailCode, logout as cloudLogout,
  onAuthChange, getSyncStamp,
} from './cloud.js';

// ============ 基础工具 ============
const $ = (sel, root = document) => root.querySelector(sel);
const $$ = (sel, root = document) => [...root.querySelectorAll(sel)];
const sum = (arr) => arr.reduce((a, b) => a + b, 0);
const pad2 = (n) => String(n).padStart(2, '0');
const esc = (s) => String(s ?? '').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;').replace(/'/g, '&#39;');

const ICON_PATHS = {
  food: '<path d="M7 3v7M5 3v4a2 2 0 0 0 4 0V3M7 10v11M17 3c-1.5 1.5-2 3.5-2 5s.6 2.5 2 2.5V21"/>',
  transport: '<path d="M5 13l1.7-4.5A2 2 0 0 1 8.6 7h6.8a2 2 0 0 1 1.9 1.5L19 13v4h-2.5M7.5 17H5v-4h14M7 13h10"/><circle cx="7.7" cy="17" r="1.5"/><circle cx="16.3" cy="17" r="1.5"/>',
  shopping: '<path d="M6 8h12l1 12H5L6 8zM9 8V6a3 3 0 0 1 6 0v2"/>',
  social: '<circle cx="9" cy="8" r="3"/><path d="M3.5 20a5.5 5.5 0 0 1 11 0M16 5.5a3 3 0 0 1 0 5.8M17.5 14.5a5.5 5.5 0 0 1 3 5.5"/>',
  digital: '<rect x="4" y="5" width="16" height="10" rx="1.5"/><path d="M2.5 18h19"/>',
  other: '<circle cx="6" cy="12" r="1.3"/><circle cx="12" cy="12" r="1.3"/><circle cx="18" cy="12" r="1.3"/>',
  coffee: '<path d="M4 9h12v5a5 5 0 0 1-5 5H9a5 5 0 0 1-5-5V9zM16 10h1.5a2.5 2.5 0 0 1 0 5H16M7 3.5c0 1 .8 1 .8 2M11 3.5c0 1 .8 1 .8 2"/>',
  home: '<path d="M3.5 11L12 4l8.5 7M6 9.5V20h12V9.5M10 20v-5h4v5"/>',
  health: '<path d="M12 20s-7.5-4.6-7.5-10A4.3 4.3 0 0 1 12 7.3 4.3 4.3 0 0 1 19.5 10c0 5.4-7.5 10-7.5 10z"/>',
  gift: '<rect x="3.5" y="8" width="17" height="4"/><path d="M5 12v8h14v-8M12 8v12M12 8c-1.5-3-5-3.5-5-1.5S10 8 12 8zM12 8c1.5-3 5-3.5 5-1.5S14 8 12 8z"/>',
  travel: '<path d="M21 3L3 10.5l6 2.2L11.2 19l3-4.3L19 12 21 3z"/>',
  book: '<path d="M4 5.5A2.5 2.5 0 0 1 6.5 3H20v15H6.5A2.5 2.5 0 0 0 4 20.5v-15zM4 20.5A2.5 2.5 0 0 1 6.5 18H20v3H6.5A2.5 2.5 0 0 1 4 20.5z"/>',
  plus: '<path d="M12 5v14M5 12h14"/>',
  close: '<path d="M6 6l12 12M18 6L6 18"/>',
  trash: '<path d="M4 7h16M9 7V4.5h6V7M6.5 7l.8 13h9.4l.8-13M10 11v5.5M14 11v5.5"/>',
  edit: '<path d="M4 20h4L19.5 8.5a2.1 2.1 0 0 0-3-3L5 17v3zM14.5 7.5l2 2"/>',
  up: '<path d="M12 19V5M6 11l6-6 6 6"/>',
  down: '<path d="M12 5v14M6 13l6 6 6-6"/>',
  check: '<path d="M5 12.5l4.5 4.5L19 7.5"/>',
  download: '<path d="M12 4v11M7.5 11L12 15.5 16.5 11M4.5 19.5h15"/>',
  upload: '<path d="M12 16V5M7.5 9L12 4.5 16.5 9M4.5 19.5h15"/>',
  spark: '<path d="M12 3l1.9 5.4L19 10l-5.1 1.6L12 17l-1.9-5.4L5 10l5.1-1.6L12 3z"/>',
  logout: '<path d="M10 4H5v16h5M15 8l4 4-4 4M19 12H9"/>',
  chevronL: '<path d="M14.5 5L7.5 12l7 7"/>',
  chevronR: '<path d="M9.5 5l7 7-7 7"/>',
  calendar: '<rect x="3.5" y="5" width="17" height="15.5" rx="2.5"/><path d="M3.5 10h17M8 3v4M16 3v4"/>',
  archive: '<rect x="3.5" y="4" width="17" height="4.5" rx="1.2"/><path d="M5 8.5V20h14V8.5M10 12.5h4"/>',
  wallet: '<path d="M4 7.5A2.5 2.5 0 0 1 6.5 5H18v3M4 7.5V18a2 2 0 0 0 2 2h14V9H6.5A2.5 2.5 0 0 1 4 7.5zM16 14h2"/>',
  refresh: '<path d="M20 11a8 8 0 0 0-14.3-4.3L4 8M4 4v4h4M4 13a8 8 0 0 0 14.3 4.3L20 16M20 20v-4h-4"/>',
};
const CAT_ICONS = ['food', 'transport', 'shopping', 'social', 'digital', 'other', 'coffee', 'home', 'health', 'gift', 'travel', 'book'];
const COLOR_PALETTE = ['#FF9500', '#0A84FF', '#FF375F', '#BF5AF2', '#5E5CE6', '#8E8E93', '#34C759', '#FFD60A', '#64D2FF', '#FF6B3D', '#40C8E0', '#A2845E'];
const icon = (name, cls = 'ic') => `<svg viewBox="0 0 24 24" class="${cls}" aria-hidden="true">${ICON_PATHS[name] || ICON_PATHS.other}</svg>`;

function hexToRgba(hex, alpha) {
  const m = /^#?([0-9a-f]{6})$/i.exec(hex || '');
  if (!m) return `rgba(142,142,147,${alpha})`;
  const n = parseInt(m[1], 16);
  return `rgba(${(n >> 16) & 255},${(n >> 8) & 255},${n & 255},${alpha})`;
}
function catIcon(cat, size = '') {
  const c = cat || { icon: 'other', colorHex: '#8E8E93' };
  return `<span class="cat-ic ${size}" style="background:${hexToRgba(c.colorHex, 0.16)};color:${esc(c.colorHex)}">${icon(c.icon || 'other')}</span>`;
}
function avatar(name) {
  return `<div class="avatar">${esc((name || '?').trim().slice(0, 1).toUpperCase() || '?')}</div>`;
}

// 金额显示（单位：分）
function fmt(cents, { symbol = true, decimals = 'auto', sign = false } = {}) {
  const neg = cents < 0;
  const abs = Math.abs(cents);
  const whole = Math.floor(abs / 100);
  const frac = abs % 100;
  const useDecimals = decimals === 'always' || (decimals === 'auto' && frac !== 0);
  const body = `${whole.toLocaleString('en-US')}${useDecimals ? `.${pad2(frac)}` : ''}`;
  return `${sign && neg ? '-' : ''}${symbol ? '¥' : ''}${body}`;
}
function heroMoney(cents) {
  const neg = cents < 0;
  const abs = Math.abs(cents);
  const whole = Math.floor(abs / 100);
  const frac = abs % 100;
  return `<small>${neg ? '-¥' : '¥'}</small>${whole.toLocaleString('en-US')}${frac ? `<span style="font-size:.58em;opacity:.8">.${pad2(frac)}</span>` : ''}`;
}
function parseBudgetCents(raw) {
  const s = String(raw ?? '').trim().replace(/[,，¥￥\s]/g, '');
  if (!s) return 0;
  if (!/^\d{1,8}(\.\d{1,2})?$/.test(s)) return null;
  const [whole, frac = ''] = s.split('.');
  return Number(whole) * 100 + Number((frac + '00').slice(0, 2));
}

// 日期工具（本地时区；预算月度按「每月起始日」切分，当月天数不足时自动取月末日）
function clampStartDay(v) {
  const n = Number(v);
  return Number.isInteger(n) && n >= 1 && n <= 31 ? n : 1;
}
function startDay() { return clampStartDay(state.monthStartDay); }
function startOfLocalDay(d) { return new Date(d.getFullYear(), d.getMonth(), d.getDate()); }
function shiftMonthKey(key, delta) {
  const [y, m] = key.split('-').map(Number);
  const total = y * 12 + (m - 1) + delta;
  return `${Math.floor(total / 12)}-${pad2(((total % 12) + 12) % 12 + 1)}`;
}
function cycleStartDate(year, month, day = startDay()) {
  const maxDay = new Date(year, month, 0).getDate();
  return new Date(year, month - 1, Math.min(clampStartDay(day), maxDay));
}
function monthKeyAt(date, day = startDay()) {
  const d = date instanceof Date ? date : new Date(date);
  const y = d.getFullYear();
  const m = d.getMonth() + 1;
  const sd = clampStartDay(day);
  const base = `${y}-${pad2(m)}`;
  if (sd === 1) return base;
  return d >= cycleStartDate(y, m, sd) ? base : shiftMonthKey(base, -1);
}
function currentMonthKey() { return monthKeyAt(new Date()); }
function monthKeyOfIso(iso) { return monthKeyAt(new Date(iso)); }
function cycleInterval(key, day = startDay()) {
  const [y, m] = key.split('-').map(Number);
  const [ny, nm] = shiftMonthKey(key, 1).split('-').map(Number);
  const sd = clampStartDay(day);
  return { start: cycleStartDate(y, m, sd), end: cycleStartDate(ny, nm, sd) };
}
function daysInMonthKey(key) {
  const { start, end } = cycleInterval(key);
  return Math.max(1, Math.round((end - start) / 86400000));
}
function monthTitle(key) { const [y, m] = key.split('-').map(Number); return `${y}年${m}月`; }
function cycleRangeText(key, day = startDay()) {
  const { start, end } = cycleInterval(key, day);
  const endIncl = new Date(end);
  endIncl.setDate(endIncl.getDate() - 1);
  return `${start.getMonth() + 1}月${start.getDate()}日 – ${endIncl.getMonth() + 1}月${endIncl.getDate()}日`;
}
function monthLabel(key) { return startDay() === 1 ? monthTitle(key) : cycleRangeText(key); }
function monthShort(key) {
  if (startDay() === 1) return `${Number(key.split('-')[1])}月`;
  const { start, end } = cycleInterval(key);
  const endIncl = new Date(end);
  endIncl.setDate(endIncl.getDate() - 1);
  return `${start.getMonth() + 1}/${start.getDate()}–${endIncl.getMonth() + 1}/${endIncl.getDate()}`;
}
function dayKeyOfDate(d) { return `${d.getFullYear()}-${pad2(d.getMonth() + 1)}-${pad2(d.getDate())}`; }
function dayKeyOfIso(iso) { return dayKeyOfDate(new Date(iso)); }
function dayHeadLabel(dayKey) {
  const [y, m, d] = dayKey.split('-').map(Number);
  const dt = new Date(y, m - 1, d);
  const w = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'][dt.getDay()];
  const today = dayKeyOfDate(new Date());
  return `${dayKey === today ? '今天 · ' : ''}${m}月${d}日 ${w}`;
}
function timeLabel(iso) { const d = new Date(iso); return `${pad2(d.getHours())}:${pad2(d.getMinutes())}`; }
function isoFromDateInput(dateStr, timeSource = new Date()) {
  const [y, m, d] = dateStr.split('-').map(Number);
  return new Date(y, m - 1, d, timeSource.getHours(), timeSource.getMinutes(), timeSource.getSeconds()).toISOString();
}
function startOfWeek(d) {
  const x = new Date(d.getFullYear(), d.getMonth(), d.getDate());
  const offset = (x.getDay() + 6) % 7;
  x.setDate(x.getDate() - offset);
  return x;
}

// ============ 状态 ============
const state = {
  user: null,
  stamp: null,
  categories: [],
  expenses: [],
  budgets: {},
  monthStartDay: 1,
  route: 'dashboard',
  analyticsRange: 'month',
  settingsMonth: null,
  filters: { q: '', categoryId: 'all', range: 'all', countedOnly: false },
  modal: null,
  sync: 'ok',
  installPrompt: null,
};
let authPending = null; // { email, verificationId, isExistingUser }
let authCooldownUntil = 0;
let authCooldownTimer = null;

const catById = (id) => state.categories.find((c) => c.id === id) || null;

// ============ 业务计算 ============
function budgetOf(mk) { return state.budgets[mk] || { totalLimitCents: 0, categoryLimits: {}, updatedAt: null }; }
function countedExpensesInMonth(mk) {
  return state.expenses.filter((e) => e.countsTowardBudget && monthKeyOfIso(e.occurredAt) === mk);
}
function statusOf(limit, spent) {
  if (!(limit > 0)) return spent > 0 ? 'over' : 'unset';
  const remaining = limit - spent;
  if (remaining < 0) return 'over';
  const ratio = remaining / limit;
  if (ratio > 0.30) return 'healthy';
  if (ratio >= 0.10) return 'warning';
  return 'danger';
}
const STATUS_TEXT = { healthy: '预算健康', warning: '注意节奏', danger: '接近上限', over: '已超支', unset: '未设预算' };

function monthSummary(mk) {
  const now = new Date();
  const budget = budgetOf(mk);
  const monthExpenses = state.expenses.filter((e) => monthKeyOfIso(e.occurredAt) === mk);
  const counted = monthExpenses.filter((e) => e.countsTowardBudget);
  const spent = sum(counted.map((e) => e.amountCents));
  const total = budget.totalLimitCents;
  const remaining = total - spent;
  const dim = daysInMonthKey(mk);
  const interval = cycleInterval(mk);
  const todayStart = startOfLocalDay(now);
  let daysLeft;
  if (todayStart < interval.start) daysLeft = dim;
  else if (todayStart >= interval.end) daysLeft = 0;
  else {
    const elapsed = Math.round((todayStart - interval.start) / 86400000);
    daysLeft = Math.max(dim - elapsed, 1);
  }
  const todayKey = dayKeyOfDate(now);
  const todaySpent = sum(counted.filter((e) => dayKeyOfIso(e.occurredAt) === todayKey).map((e) => e.amountCents));
  const weekStart = startOfWeek(now);
  const weekEnd = new Date(weekStart); weekEnd.setDate(weekEnd.getDate() + 7);
  const weekSpent = sum(counted.filter((e) => { const d = new Date(e.occurredAt); return d >= weekStart && d < weekEnd; }).map((e) => e.amountCents));
  return {
    budget, monthExpenses, counted, spent, total, remaining, dim, daysLeft, todaySpent, weekSpent,
    pct: total > 0 ? Math.min(100, Math.max(0, (spent / total) * 100)) : 0,
    usedPct: total > 0 ? Math.round((spent / total) * 100) : 0,
    status: statusOf(total, spent),
  };
}

function categorySpending(mk) {
  const counted = countedExpensesInMonth(mk);
  const total = sum(counted.map((e) => e.amountCents));
  const byCat = new Map();
  let uncat = 0, uncatCount = 0;
  for (const e of counted) {
    const cat = e.categoryId ? catById(e.categoryId) : null;
    if (cat) {
      const cur = byCat.get(cat.id) || { amountCents: 0, count: 0 };
      cur.amountCents += e.amountCents; cur.count += 1;
      byCat.set(cat.id, cur);
    } else { uncat += e.amountCents; uncatCount += 1; }
  }
  const items = [];
  for (const c of [...state.categories].sort((a, b) => a.sortOrder - b.sortOrder)) {
    const v = byCat.get(c.id);
    if (v && v.amountCents > 0) {
      items.push({ id: c.id, name: c.name, icon: c.icon, colorHex: c.colorHex, amountCents: v.amountCents, count: v.count, share: total > 0 ? v.amountCents / total : 0 });
    }
  }
  if (uncat > 0) items.push({ id: 'uncat', name: '未分类', icon: 'other', colorHex: '#8E8E93', amountCents: uncat, count: uncatCount, share: total > 0 ? uncat / total : 0 });
  items.sort((a, b) => b.amountCents - a.amountCents);
  return { total, items };
}

function burndownPoints(mk) {
  const budget = budgetOf(mk);
  const interval = cycleInterval(mk);
  const dim = daysInMonthKey(mk);
  const total = budget.totalLimitCents;
  const daily = new Array(dim).fill(0);
  for (const e of countedExpensesInMonth(mk)) {
    const d = new Date(e.occurredAt);
    const offset = Math.round((startOfLocalDay(d) - interval.start) / 86400000);
    if (offset >= 0 && offset < dim) daily[offset] += e.amountCents;
  }
  const todayStart = startOfLocalDay(new Date());
  let lastVisible = -1;
  if (todayStart >= interval.end) lastVisible = dim - 1;
  else if (todayStart >= interval.start) lastVisible = Math.min(dim - 1, Math.round((todayStart - interval.start) / 86400000));
  const points = [];
  let cumulative = 0;
  for (let i = 0; i < dim; i += 1) {
    if (i <= lastVisible) cumulative += daily[i];
    const dt = new Date(interval.start);
    dt.setDate(dt.getDate() + i);
    points.push({
      day: dt.getDate(),
      offset: i + 1,
      dateLabel: `${dt.getMonth() + 1}月${dt.getDate()}日`,
      actual: i <= lastVisible ? cumulative : null,
      ideal: Math.round((total * (i + 1)) / dim),
    });
  }
  return points;
}

function analyticsBounds(range) {
  const now = new Date();
  const curKey = currentMonthKey();
  const end = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1);
  if (range === 'month') {
    const interval = cycleInterval(curKey);
    return { start: interval.start, end: new Date(Math.min(interval.end.getTime(), end.getTime())) };
  }
  if (range === '3m') {
    const { start } = cycleInterval(shiftMonthKey(curKey, -2));
    return { start, end };
  }
  return { start: new Date(now.getFullYear(), 0, 1), end };
}
function analyticsExpenses(range) {
  const { start, end } = analyticsBounds(range);
  return state.expenses.filter((e) => {
    if (!e.countsTowardBudget) return false;
    const d = new Date(e.occurredAt);
    return d >= start && d < end;
  });
}
function analyticsBreakdown(range) {
  const list = analyticsExpenses(range);
  const total = sum(list.map((e) => e.amountCents));
  const byCat = new Map();
  let uncat = 0, uncatCount = 0;
  for (const e of list) {
    const cat = e.categoryId ? catById(e.categoryId) : null;
    if (cat) {
      const cur = byCat.get(cat.id) || { amountCents: 0, count: 0 };
      cur.amountCents += e.amountCents; cur.count += 1;
      byCat.set(cat.id, cur);
    } else { uncat += e.amountCents; uncatCount += 1; }
  }
  const items = [];
  for (const c of [...state.categories].sort((a, b) => a.sortOrder - b.sortOrder)) {
    const v = byCat.get(c.id);
    if (v && v.amountCents > 0) items.push({ id: c.id, name: c.name, icon: c.icon, colorHex: c.colorHex, amountCents: v.amountCents, count: v.count, share: total > 0 ? v.amountCents / total : 0 });
  }
  if (uncat > 0) items.push({ id: 'uncat', name: '未分类', icon: 'other', colorHex: '#8E8E93', amountCents: uncat, count: uncatCount, share: total > 0 ? uncat / total : 0 });
  items.sort((a, b) => b.amountCents - a.amountCents);
  return { total, items, list };
}
function analyticsBuckets(range) {
  const now = new Date();
  const list = analyticsExpenses(range);
  if (range === 'month') {
    const curKey = currentMonthKey();
    const interval = cycleInterval(curKey);
    const dim = daysInMonthKey(curKey);
    const todayStart = startOfLocalDay(now);
    const lastOffset = Math.max(0, Math.min(dim - 1, Math.round((todayStart - interval.start) / 86400000)));
    const daily = Array.from({ length: lastOffset + 1 }, () => ({ amount: 0, count: 0 }));
    for (const e of list) {
      const d = new Date(e.occurredAt);
      const offset = Math.round((startOfLocalDay(d) - interval.start) / 86400000);
      if (offset >= 0 && offset <= lastOffset) { daily[offset].amount += e.amountCents; daily[offset].count += 1; }
    }
    return daily.map((v, i) => {
      const dt = new Date(interval.start);
      dt.setDate(dt.getDate() + i);
      const wd = dt.getDay();
      return { label: String(dt.getDate()), fullLabel: `${dt.getMonth() + 1}月${dt.getDate()}日`, amount: v.amount, count: v.count, isWeekend: wd === 0 || wd === 6 };
    });
  }
  if (range === '3m') {
    const { start, end } = analyticsBounds(range);
    const cursor = startOfWeek(start);
    const out = [];
    let guard = 0;
    while (cursor < end && guard < 40) {
      guard += 1;
      const weekEnd = new Date(cursor); weekEnd.setDate(weekEnd.getDate() + 7);
      const inWeek = list.filter((e) => { const d = new Date(e.occurredAt); return d >= cursor && d < weekEnd; });
      out.push({
        label: `${cursor.getMonth() + 1}/${cursor.getDate()}`,
        fullLabel: `${cursor.getMonth() + 1}月${cursor.getDate()}日当周`,
        amount: sum(inWeek.map((e) => e.amountCents)),
        count: inWeek.length,
        isWeekend: false,
      });
      cursor.setDate(cursor.getDate() + 7);
    }
    return out;
  }
  const year = now.getFullYear();
  const out = [];
  for (let m = 1; m <= 12; m += 1) {
    const inMonth = list.filter((e) => { const d = new Date(e.occurredAt); return d.getFullYear() === year && d.getMonth() === m - 1; });
    out.push({ label: `${m}月`, fullLabel: `${year}年${m}月`, amount: sum(inMonth.map((e) => e.amountCents)), count: inMonth.length, isWeekend: false });
  }
  return out;
}
function monthlyTrend() {
  const curKey = currentMonthKey();
  const out = [];
  for (let offset = -5; offset <= 0; offset += 1) {
    const key = shiftMonthKey(curKey, offset);
    const spent = sum(countedExpensesInMonth(key).map((e) => e.amountCents));
    const limitCents = budgetOf(key).totalLimitCents;
    const limit = limitCents > 0 ? limitCents : null;
    out.push({ label: monthShort(key), spent, limit, rate: limit ? (spent / limit) * 100 : null, over: !!limit && spent > limit });
  }
  return out;
}

// ============ API / 云端同步 ============
class ApiError extends Error {
  constructor(message, status) { super(message); this.status = status; }
}
function setSync(v) {
  state.sync = v;
  const pill = $('#sync-pill');
  const text = $('#sync-text');
  if (!pill || !text) return;
  pill.dataset.state = v;
  text.textContent = v === 'ok' ? '已同步' : v === 'syncing' ? '同步中…' : '离线 · 重连中';
}
// 所有业务读写经 cloud.js 直连云服务（PostgreSQL + RLS），不再经过自建后端接口
async function api(method, path, body, { silent = false } = {}) {
  if (!silent) setSync('syncing');
  try {
    const data = await cloudApi(method, path, body);
    if (!silent) setSync('ok');
    return data;
  } catch (err) {
    const status = err && typeof err.status === 'number' ? err.status : 0;
    if (status === 401) {
      if (state.user) handleSignedOut();
      throw new ApiError(err.message || '请先登录', 401);
    }
    if (!silent) setSync(status === 0 ? 'offline' : 'ok');
    throw new ApiError(err && err.message ? err.message : '请求失败，请稍后重试', status);
  }
}
function applyState(data) {
  if (data.user) state.user = data.user;
  if (typeof data.stamp === 'string') state.stamp = data.stamp;
  state.categories = Array.isArray(data.categories) ? data.categories : [];
  state.expenses = Array.isArray(data.expenses) ? data.expenses : [];
  state.budgets = data.budgets && typeof data.budgets === 'object' ? data.budgets : {};
  const nextStartDay = clampStartDay(data.settings?.monthStartDay ?? state.monthStartDay);
  const startDayChanged = nextStartDay !== state.monthStartDay;
  state.monthStartDay = nextStartDay;
  if (startDayChanged && state.user) state.settingsMonth = currentMonthKey();
}
async function refreshState({ silent = true, month = null } = {}) {
  const targetMonth = month || (state.route === 'settings' ? state.settingsMonth : currentMonthKey());
  const prevStartDay = state.monthStartDay;
  const data = await api('GET', `/api/state?month=${encodeURIComponent(targetMonth)}`, null, { silent: true });
  applyState(data);
  // 起始日发生变化后周期 key 可能改变，按新周期再拉取一次以触发新周期预算模板沿用
  if (state.monthStartDay !== prevStartDay) {
    const nextMonth = state.route === 'settings' ? state.settingsMonth : currentMonthKey();
    if (nextMonth !== targetMonth) {
      const data2 = await api('GET', `/api/state?month=${encodeURIComponent(nextMonth)}`, null, { silent: true });
      applyState(data2);
    }
  }
  rerenderView();
}
let refreshTimer = null;
let refreshing = false;
let pendingRefresh = false;
function scheduleRefresh() {
  clearTimeout(refreshTimer);
  refreshTimer = setTimeout(async () => {
    if (!state.user) return;
    if (refreshing) { pendingRefresh = true; return; }
    refreshing = true;
    try { await refreshState({ silent: true }); }
    catch (err) { if (err.status === 401) handleSignedOut(); /* 离线时静默，等待下一轮同步 */ }
    finally {
      refreshing = false;
      if (pendingRefresh) { pendingRefresh = false; scheduleRefresh(); }
    }
  }, 80);
}
// 多端实时同步：每 2.5 秒调用一次轻量同步戳 RPC，发现其他设备的写入后才拉取全量账本
let syncTimer = null;
let syncBusy = false;
const SYNC_INTERVAL = 2500;
async function syncTick() {
  if (!state.user || syncBusy || document.visibilityState === 'hidden') return;
  syncBusy = true;
  try {
    const stamp = await getSyncStamp();
    if (!state.user) return;
    if (stamp && stamp !== state.stamp) await refreshState({ silent: true });
    if (state.sync === 'offline') setSync('ok');
  } catch (err) {
    if (err && err.status === 401) handleSignedOut();
    else if (err && (err.status === 0 || err.kind === 'network' || err.kind === 'backend-unavailable')) setSync('offline');
  } finally {
    syncBusy = false;
  }
}
function startSync() {
  stopSync();
  syncTimer = setInterval(() => { syncTick(); }, SYNC_INTERVAL);
}
function stopSync() {
  if (syncTimer) { clearInterval(syncTimer); syncTimer = null; }
}

// ============ Toast / 弹窗工具 ============
function toast(msg, type = 'info') {
  const root = $('#toast-root');
  const el = document.createElement('div');
  el.className = `toast ${type}`;
  el.textContent = msg;
  root.appendChild(el);
  setTimeout(() => { el.style.opacity = '0'; el.style.transition = 'opacity .25s'; setTimeout(() => el.remove(), 260); }, 2600);
}
function closeModal() { state.modal = null; renderModal(); }
function openConfirm({ title, message, confirmText = '确认', danger = false, onConfirm }) {
  state.modal = { type: 'confirm', title, message, confirmText, danger, onConfirm };
  renderModal();
}
function renderModal() {
  const root = $('#modal-root');
  const m = state.modal;
  if (!m) { root.innerHTML = ''; return; }
  if (m.type === 'confirm') {
    root.innerHTML = `<div class="modal-backdrop" data-action="close-modal">
      <div class="modal narrow" role="dialog" aria-modal="true">
        <div class="modal-head"><h2>${esc(m.title)}</h2><button class="icon-btn" data-action="close-modal" aria-label="关闭">${icon('close')}</button></div>
        <div class="muted" style="font-size:13.5px;line-height:1.7">${esc(m.message)}</div>
        <div class="modal-actions">
          <button class="btn btn-ghost" data-action="close-modal">取消</button>
          <button class="btn ${m.danger ? 'btn-danger' : 'btn-gold'}" data-action="confirm-yes">${esc(m.confirmText)}</button>
        </div>
      </div>
    </div>`;
    return;
  }
  if (m.type === 'expense') {
    const editing = !!m.id;
    const e = editing ? state.expenses.find((x) => x.id === m.id) : null;
    const initialAmount = m.amountStr ?? (e ? centsToInput(e.amountCents) : '');
    const selectedCat = m.categoryId !== undefined ? m.categoryId : (e ? (e.categoryId || '') : '');
    const dateStr = m.dateStr ?? (e ? dayKeyOfIso(e.occurredAt) : dayKeyOfDate(new Date()));
    const cats = state.categories.filter((c) => !c.isArchived || c.id === selectedCat).sort((a, b) => a.sortOrder - b.sortOrder);
    root.innerHTML = `<div class="modal-backdrop" data-action="close-modal">
      <div class="modal" role="dialog" aria-modal="true" aria-label="${editing ? '编辑账单' : '记一笔'}">
        <div class="modal-head"><h2>${editing ? '编辑账单' : '记一笔'}</h2><button class="icon-btn" data-action="close-modal" aria-label="关闭">${icon('close')}</button></div>
        <form class="form-stack" data-form="expense" data-id="${editing ? esc(m.id) : ''}" autocomplete="off">
          <div class="amount-field"><span class="cur">¥</span><input id="ex-amount" name="amount" inputmode="decimal" placeholder="0.00" value="${esc(initialAmount)}" autocomplete="off" aria-label="金额"></div>
          <div class="field">
            <span class="field-label">分类</span>
            <div class="cat-picker" id="ex-cats">
              ${cats.map((c) => `<button type="button" class="cat-pick ${String(c.id) === String(selectedCat) ? 'active' : ''}" data-action="pick-cat" data-id="${esc(c.id)}">${catIcon(c)}<span class="cp-name">${esc(c.name)}</span></button>`).join('')}
              <button type="button" class="cat-pick ${selectedCat === '' ? 'active' : ''}" data-action="pick-cat" data-id="">${catIcon({ icon: 'other', colorHex: '#8E8E93' })}<span class="cp-name">未分类</span></button>
            </div>
            <input type="hidden" id="ex-cat" value="${esc(selectedCat)}">
          </div>
          <div class="field">
            <span class="field-label">日期</span>
            <input class="input" type="date" id="ex-date" value="${esc(dateStr)}" style="min-height:40px">
            <div class="date-chips">
              <button type="button" class="chip-btn" data-action="pick-date" data-offset="0">今天</button>
              <button type="button" class="chip-btn" data-action="pick-date" data-offset="-1">昨天</button>
              <button type="button" class="chip-btn" data-action="pick-date" data-offset="-2">前天</button>
            </div>
          </div>
          <label class="field"><span class="field-label">备注</span><input class="input" id="ex-note" maxlength="200" placeholder="写点什么（选填）" value="${esc(m.note ?? e?.note ?? '')}" autocomplete="off"></label>
          <label class="field"><span class="field-label">标签</span><input class="input" id="ex-tags" placeholder="#日常 #可报销" value="${esc(m.tags ?? (e?.tags || []).map((t) => `#${t}`).join(' '))}" autocomplete="off"></label>
          <div class="switch-row">
            <div><div class="sr-text">计入本月预算</div><div class="sr-sub">关闭后仅记录，不扣减剩余预算</div></div>
            <label class="switch"><input type="checkbox" id="ex-counted" ${(m.counts ?? e?.countsTowardBudget ?? true) ? 'checked' : ''}><i></i></label>
          </div>
          <div class="form-error" id="ex-error"></div>
        </form>
        <div class="modal-actions">
          ${editing ? `<button type="button" class="btn btn-danger" data-action="delete-expense" data-id="${esc(m.id)}" aria-label="删除账单" style="flex:0 0 46px;padding:0">${icon('trash')}</button>` : ''}
          <button type="button" class="btn btn-ghost" data-action="close-modal">取消</button>
          <button type="button" class="btn btn-gold" data-action="save-expense">保存</button>
        </div>
      </div>
    </div>`;
    return;
  }
  if (m.type === 'category') {
    const editing = !!m.id;
    const c = editing ? catById(m.id) : null;
    const name = c?.name || '';
    const iconVal = c?.icon || 'food';
    const colorVal = c?.colorHex || COLOR_PALETTE[0];
    root.innerHTML = `<div class="modal-backdrop" data-action="close-modal">
      <div class="modal" role="dialog" aria-modal="true" aria-label="${editing ? '编辑分类' : '新建分类'}">
        <div class="modal-head"><h2>${editing ? '编辑分类' : '新建分类'}</h2><button class="icon-btn" data-action="close-modal" aria-label="关闭">${icon('close')}</button></div>
        <form class="form-stack" data-form="category" data-id="${editing ? esc(m.id) : ''}" autocomplete="off">
          <label class="field"><span class="field-label">名称</span><input class="input" id="cat-name" maxlength="20" placeholder="例如 宠物 / 健身" value="${esc(name)}"></label>
          <div class="field">
            <span class="field-label">图标</span>
            <div class="icon-picker" id="cat-icons">
              ${CAT_ICONS.map((ic) => `<button type="button" class="icon-pick ${ic === iconVal ? 'active' : ''}" data-action="pick-icon" data-icon="${ic}" aria-label="${ic}">${icon(ic)}</button>`).join('')}
            </div>
            <input type="hidden" id="cat-icon" value="${esc(iconVal)}">
          </div>
          <div class="field">
            <span class="field-label">颜色</span>
            <div class="color-picker" id="cat-colors">
              ${COLOR_PALETTE.map((col) => `<button type="button" class="color-pick ${col === colorVal ? 'active' : ''}" data-action="pick-color" data-color="${col}" style="background:${col}" aria-label="${col}"></button>`).join('')}
            </div>
            <input type="hidden" id="cat-color" value="${esc(colorVal)}">
          </div>
          <div class="form-error" id="cat-error"></div>
        </form>
        <div class="modal-actions">
          <button type="button" class="btn btn-ghost" data-action="close-modal">取消</button>
          <button type="button" class="btn btn-gold" data-action="save-category">保存</button>
        </div>
      </div>
    </div>`;
    return;
  }
}

// ============ 登录 / 注册（WorkBuddy 云服务邮箱验证码） ============
const OTP_COOLDOWN = 60;
function authCooldownLeft() {
  return Math.max(0, Math.ceil((authCooldownUntil - Date.now()) / 1000));
}
function syncAuthControls() {
  const btn = $('#auth-send');
  const submit = $('#auth-submit');
  const codeEl = $('#auth-code');
  const hint = $('#auth-hint');
  const left = authCooldownLeft();
  if (codeEl) codeEl.disabled = !authPending;
  if (submit) {
    submit.disabled = !authPending;
    submit.textContent = authPending ? '验证并进入' : '请先获取验证码';
  }
  if (authPending && hint) hint.textContent = `验证码已发送至 ${authPending.email}，请查收邮箱（含垃圾邮件箱），验证码在有效期内仅可使用一次。`;
  if (!authPending && hint) hint.textContent = '输入邮箱后获取验证码：新邮箱验证通过即自动创建账号，无需设置密码。';
  if (btn) {
    if (left > 0) { btn.disabled = true; btn.dataset.busy = '1'; btn.textContent = `${left}s 后重发`; }
    else if (btn.dataset.busy !== '1') { btn.disabled = false; btn.textContent = authPending ? '重新获取' : '获取验证码'; }
  }
}
function startAuthCooldown() {
  clearInterval(authCooldownTimer);
  authCooldownTimer = setInterval(() => {
    const btn = $('#auth-send');
    if (!btn) { clearInterval(authCooldownTimer); authCooldownTimer = null; return; }
    const left = authCooldownLeft();
    if (left <= 0) {
      clearInterval(authCooldownTimer);
      authCooldownTimer = null;
      btn.dataset.busy = '';
      syncAuthControls();
      return;
    }
    btn.disabled = true;
    btn.textContent = `${left}s 后重发`;
  }, 500);
}
function resetAuthFlow() {
  authPending = null;
  authCooldownUntil = 0;
  clearInterval(authCooldownTimer);
  authCooldownTimer = null;
}
function renderAuth(message = '') {
  const authView = $('#auth-view');
  const lastEmail = state.lastAuthEmail || '';
  authView.innerHTML = `<div class="auth-card card">
    <div class="auth-brand">
      <img src="/icons/icon-192.png" alt="BudgetPulse">
      <h1>BudgetPulse</h1>
      <p>额外开支 · 实时剩余预算 · 多端同步</p>
    </div>
    <form class="form-stack" data-form="auth" autocomplete="on" novalidate>
      <label class="field"><span class="field-label">邮箱</span>
        <input class="input" type="email" name="email" id="auth-email" required autocomplete="email" inputmode="email" placeholder="name@example.com" value="${esc(lastEmail)}">
      </label>
      <div class="field">
        <span class="field-label">邮箱验证码</span>
        <div class="code-row">
          <input class="input" name="code" id="auth-code" inputmode="numeric" autocomplete="one-time-code" placeholder="输入邮件中的验证码" aria-label="邮箱验证码" ${authPending ? '' : 'disabled'}>
          <button class="btn btn-ghost" type="button" id="auth-send" data-action="send-code">获取验证码</button>
        </div>
        <div class="field-hint" id="auth-hint"></div>
      </div>
      <div class="form-error" id="auth-error">${esc(message)}</div>
      <button class="btn btn-gold btn-block" type="submit" id="auth-submit" style="min-height:46px">请先获取验证码</button>
    </form>
    <div class="auth-foot">登录即用：未注册邮箱验证通过后自动创建账号，已注册邮箱直接登录。<br>同一账号在 Mac 浏览器、iPhone 主屏幕与平板间实时同步；账本保存在 WorkBuddy 云服务数据库，按账号隔离。</div>
  </div>`;
  syncAuthControls();
}
function showAuth(message = '') {
  $('#app-view').hidden = true;
  $('#auth-view').hidden = false;
  renderAuth(message);
}
function handleSignedOut() {
  state.user = null;
  state.stamp = null;
  state.categories = [];
  state.expenses = [];
  state.budgets = {};
  stopSync();
  clearTimeout(refreshTimer);
  closeModal();
  showAuth();
}

async function handleSendCode() {
  const emailInput = $('#auth-email');
  const errorEl = $('#auth-error');
  const btn = $('#auth-send');
  const email = (emailInput?.value || '').trim();
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
    if (errorEl) errorEl.textContent = '请输入正确的邮箱地址';
    emailInput?.focus();
    return;
  }
  if (btn && btn.dataset.busy === '1') return;
  if (errorEl) errorEl.textContent = '';
  if (btn) { btn.dataset.busy = '1'; btn.disabled = true; btn.textContent = '发送中…'; }
  try {
    const res = await sendEmailCode(email);
    state.lastAuthEmail = email;
    authPending = { email, verificationId: res.verificationId, isExistingUser: res.isExistingUser };
    authCooldownUntil = Date.now() + OTP_COOLDOWN * 1000;
    const codeEl = $('#auth-code');
    const submit = $('#auth-submit');
    if (codeEl) codeEl.disabled = false;
    if (submit) { submit.disabled = false; submit.textContent = '验证并进入'; }
    syncAuthControls();
    startAuthCooldown();
    if (codeEl) codeEl.focus();
  } catch (err) {
    if (errorEl) errorEl.textContent = err.message || '验证码发送失败，请稍后重试';
    if (btn) { btn.dataset.busy = ''; if (authCooldownLeft() <= 0) { btn.disabled = false; btn.textContent = authPending ? '重新获取' : '获取验证码'; } }
  }
}

// ============ 视图 ============
function txRow(e) {
  const cat = e.categoryId ? catById(e.categoryId) : null;
  const title = e.note || cat?.name || '未分类';
  const tags = (e.tags || []).map((t) => `<span class="tag">#${esc(t)}</span>`).join('');
  return `<button class="tx-row" data-action="edit-expense" data-id="${esc(e.id)}">
    ${catIcon(cat)}
    <div class="tx-main">
      <div class="tx-title">${esc(title)}</div>
      <div class="tx-sub"><span>${esc(cat?.name || '未分类')}</span><span>·</span><span>${timeLabel(e.occurredAt)}</span>${tags}${e.countsTowardBudget ? '' : '<span class="tag">不计入预算</span>'}</div>
    </div>
    <div class="tx-amount ${e.countsTowardBudget ? '' : 'excluded'}">${fmt(e.amountCents)}</div>
  </button>`;
}

function renderDashboard() {
  const mk = currentMonthKey();
  const s = monthSummary(mk);
  const hasBudget = s.total > 0;
  const budget = s.budget;
  const recent = [...state.expenses].sort((a, b) => b.occurredAt.localeCompare(a.occurredAt)).slice(0, 5);
  const breakdown = categorySpending(mk);
  const points = burndownPoints(mk);
  const activeCats = state.categories.filter((c) => !c.isArchived).sort((a, b) => a.sortOrder - b.sortOrder);
  const subBudgets = activeCats.map((c) => {
    const limit = budget.categoryLimits[c.id] || 0;
    if (!limit) return null;
    const spent = sum(countedExpensesInMonth(mk).filter((e) => e.categoryId === c.id).map((e) => e.amountCents));
    return { cat: c, limit, spent };
  }).filter(Boolean);

  const subHtml = subBudgets.length ? `<div class="sub-budget">${subBudgets.map(({ cat, limit, spent }) => {
    const over = spent > limit;
    const pct = Math.min(100, (spent / limit) * 100);
    return `<div class="sb-item ${over ? 'over' : ''}">
      <div class="sb-top">${catIcon(cat, 'sm')}<span class="sb-name">${esc(cat.name)}</span><span class="sb-num"><b>${fmt(spent)}</b> / ${fmt(limit)}${over ? ` · 超 ${fmt(spent - limit)}` : ''}</span></div>
      <div class="progress sm ${over ? 'over' : pct > 80 ? 'warning' : 'gold'}"><i style="width:${pct}%"></i></div>
    </div>`;
  }).join('')}</div>` : `<div class="empty" style="padding:18px 8px">还没有分类子预算。可在「预算与设置」里为餐饮、交通等高频分类单独设上限。</div>`;

  const recentHtml = recent.length ? `<div class="list">${recent.map(txRow).join('')}</div>` : `<div class="empty"><div class="empty-ic">${icon('wallet')}</div>还没有账单，试试上面的「智能速记」或点「记一笔」。</div>`;

  const legendHtml = breakdown.items.length ? `<div class="legend">${breakdown.items.map((it) => `<button class="legend-row" data-action="drill-category" data-id="${esc(it.id)}">
      <span class="legend-dot" style="background:${esc(it.colorHex)}"></span>
      <span class="legend-name">${esc(it.name)}</span>
      <span class="legend-val">${fmt(it.amountCents)}</span>
      <span class="legend-pct">${(it.share * 100).toFixed(0)}%</span>
    </button>`).join('')}</div>` : `<div class="empty" style="padding:14px 8px">本月还没有计入预算的支出</div>`;

  const statusBadgeClass = { healthy: 'ok', warning: 'warn', danger: 'danger', over: 'danger', unset: '' }[s.status];

  return `<div class="dash">
    <section class="hero ${s.status}">
      <div class="hero-top">
        <div>
          <div class="hero-label">${monthLabel(mk)} · 剩余预算</div>
          <div class="hero-number">${hasBudget ? heroMoney(s.remaining) : '未设置'}</div>
          <div class="small muted">${hasBudget ? `${STATUS_TEXT[s.status]} · 已用 ${s.usedPct}%${s.remaining < 0 ? ` · 超支 ${fmt(-s.remaining)}` : ''}` : '设置本月总预算后，这里会实时显示剩余额度与支出进度'}</div>
        </div>
        <span class="badge ${statusBadgeClass}">${STATUS_TEXT[s.status]}</span>
      </div>
      <div class="progress ${s.status === 'unset' ? '' : s.status}"><i style="width:${s.pct}%"></i></div>
      <div class="hero-stats">
        <div class="hstat"><div class="hs-label">本月预算</div><div class="hs-value">${hasBudget ? fmt(s.total) : '—'}</div></div>
        <div class="hstat"><div class="hs-label">已支出</div><div class="hs-value">${fmt(s.spent)}</div></div>
        <div class="hstat"><div class="hs-label">本月剩余</div><div class="hs-value">${s.daysLeft} 天</div></div>
      </div>
      ${hasBudget ? '' : `<div class="hero-actions"><button class="btn btn-gold btn-sm" data-nav="settings">去设置本月预算</button></div>`}
    </section>

    <div class="card quick-card">
      <form class="quick-form" data-form="quick" autocomplete="off">
        <input id="quick-input" class="input" name="text" placeholder="试试：咖啡 32  /  昨天 聚餐 268 #AA" enterkeyhint="done" autocomplete="off" aria-label="智能速记">
        <button class="btn btn-gold" type="submit">${icon('spark')}记下</button>
      </form>
      <div class="quick-hint">本地即时解析金额、分类、#标签与「昨天 / 前天 / 大前天」，例如 <code>打车 45.5 加班 #可报销</code></div>
    </div>

    <div class="kpi-row">
      <div class="card kpi"><div class="k-label">今日支出</div><div class="k-value">${fmt(s.todaySpent)}</div><div class="k-sub">计入预算的今日账单</div></div>
      <div class="card kpi"><div class="k-label">本周支出</div><div class="k-value">${fmt(s.weekSpent)}</div><div class="k-sub">周一至今</div></div>
      <div class="card kpi"><div class="k-label">本月已记</div><div class="k-value">${s.counted.length} 笔</div><div class="k-sub">${s.monthExpenses.length - s.counted.length ? `另有 ${s.monthExpenses.length - s.counted.length} 笔不计入预算` : '全部计入预算'}</div></div>
    </div>

    <div class="grid-2">
      <div class="stack">
        <div class="card">
          <div class="card-head"><h3 class="card-title">预算燃尽图 <span class="sub">${monthLabel(mk)}</span></h3></div>
          ${hasBudget || s.spent > 0 ? burndownSVG(points) : `<div class="empty">设置本月预算后，就能看到实际支出与理想节奏的对比。</div>`}
          <div class="row small muted" style="gap:16px;margin-top:6px;padding:0 4px">
            <span class="row" style="gap:6px"><i class="legend-dot" style="background:var(--gold)"></i>实际累计支出</span>
            <span class="row" style="gap:6px"><i class="legend-dot" style="background:#70788c"></i>理想匀速基准</span>
          </div>
        </div>
        <div class="card">
          <div class="card-head"><h3 class="card-title">分类子预算</h3><button class="link-btn" data-nav="settings">管理</button></div>
          ${subHtml}
        </div>
      </div>
      <div class="stack">
        <div class="card">
          <div class="card-head"><h3 class="card-title">最近账单</h3><button class="link-btn" data-nav="transactions">查看全部</button></div>
          ${recentHtml}
        </div>
        <div class="card">
          <div class="card-head"><h3 class="card-title">分类占比 <span class="sub">${monthLabel(mk)}</span></h3></div>
          <div class="donut-wrap">${donutSVG(breakdown.items, breakdown.total)}${legendHtml}</div>
        </div>
      </div>
    </div>
  </div>`;
}

function filteredTransactions() {
  const f = state.filters;
  const curKey = currentMonthKey();
  const now = new Date();
  const start3 = shiftMonthKey(curKey, -2);
  let list = [...state.expenses];
  if (f.categoryId === 'uncat') list = list.filter((e) => !e.categoryId || !catById(e.categoryId));
  else if (f.categoryId !== 'all') list = list.filter((e) => e.categoryId === f.categoryId);
  if (f.range === 'month') list = list.filter((e) => monthKeyOfIso(e.occurredAt) === curKey);
  else if (f.range === '3m') list = list.filter((e) => monthKeyOfIso(e.occurredAt) >= start3);
  else if (f.range === 'year') list = list.filter((e) => new Date(e.occurredAt).getFullYear() === now.getFullYear());
  if (f.countedOnly) list = list.filter((e) => e.countsTowardBudget);
  const q = f.q.trim().toLowerCase();
  if (q) {
    list = list.filter((e) => {
      const cat = e.categoryId ? catById(e.categoryId) : null;
      return [e.note || '', cat?.name || '', ...(e.tags || [])].join(' ').toLowerCase().includes(q);
    });
  }
  list.sort((a, b) => b.occurredAt.localeCompare(a.occurredAt));
  return list;
}
function txListHTML(list) {
  if (!list.length) return `<div class="empty"><div class="empty-ic">${icon('wallet')}</div>没有符合条件的账单</div>`;
  const groups = new Map();
  for (const e of list) {
    const key = dayKeyOfIso(e.occurredAt);
    if (!groups.has(key)) groups.set(key, []);
    groups.get(key).push(e);
  }
  return [...groups.entries()].map(([dayKey, items]) => {
    const total = sum(items.map((e) => e.amountCents));
    return `<div class="day-group">
      <div class="day-head"><b>${dayHeadLabel(dayKey)}</b><span class="dh-total">${items.length} 笔 · ${fmt(total)}</span></div>
      <div class="list">${items.map(txRow).join('')}</div>
    </div>`;
  }).join('');
}
function txSummaryText(list) {
  const counted = list.filter((e) => e.countsTowardBudget);
  return `共 ${list.length} 笔 · 合计 ${fmt(sum(list.map((e) => e.amountCents)))}（计入预算 ${fmt(sum(counted.map((e) => e.amountCents)))}）`;
}
function renderTransactions() {
  const f = state.filters;
  const list = filteredTransactions();
  const cats = [...state.categories].sort((a, b) => a.sortOrder - b.sortOrder);
  return `<div>
    <div class="card" style="margin-bottom:14px">
      <div class="filters">
        <input class="input" id="f-q" placeholder="搜索备注、分类或 #标签" value="${esc(f.q)}" autocomplete="off" aria-label="搜索账单">
        <select class="select" id="f-cat" aria-label="按分类筛选">
          <option value="all" ${f.categoryId === 'all' ? 'selected' : ''}>全部分类</option>
          ${cats.map((c) => `<option value="${esc(c.id)}" ${f.categoryId === c.id ? 'selected' : ''}>${esc(c.name)}${c.isArchived ? '（已归档）' : ''}</option>`).join('')}
          <option value="uncat" ${f.categoryId === 'uncat' ? 'selected' : ''}>未分类</option>
        </select>
        <select class="select" id="f-range" aria-label="时间范围">
          <option value="all" ${f.range === 'all' ? 'selected' : ''}>全部时间</option>
          <option value="month" ${f.range === 'month' ? 'selected' : ''}>本月</option>
          <option value="3m" ${f.range === '3m' ? 'selected' : ''}>近 3 个月</option>
          <option value="year" ${f.range === 'year' ? 'selected' : ''}>今年</option>
        </select>
        <label class="check"><input type="checkbox" id="f-counted" ${f.countedOnly ? 'checked' : ''}>仅计入预算</label>
      </div>
      <div class="row-between" style="margin-top:12px;flex-wrap:wrap;gap:8px">
        <span class="small muted" id="tx-summary">${txSummaryText(list)}</span>
        <button class="btn btn-sm btn-ghost" data-action="export-csv">${icon('download', 'ic ic-sm')}导出 CSV</button>
      </div>
    </div>
    <div class="card" id="tx-list-card">${txListHTML(list)}</div>
  </div>`;
}

function renderAnalytics() {
  const range = state.analyticsRange;
  const rangeLabel = range === 'month'
    ? (startDay() === 1 ? '本月' : `本月（${cycleRangeText(currentMonthKey())}）`)
    : ({ '3m': '近 3 个月', year: '今年' }[range]);
  const { total, items, list } = analyticsBreakdown(range);
  const buckets = analyticsBuckets(range);
  const trend = monthlyTrend();
  const top5 = [...list].sort((a, b) => b.amountCents - a.amountCents).slice(0, 5);
  const freqMap = new Map();
  for (const e of list) {
    const cat = e.categoryId ? catById(e.categoryId) : null;
    const key = cat ? cat.id : 'uncat';
    if (!freqMap.has(key)) freqMap.set(key, { name: cat?.name || '未分类', icon: cat?.icon || 'other', colorHex: cat?.colorHex || '#8E8E93', count: 0, amountCents: 0 });
    const cur = freqMap.get(key);
    cur.count += 1; cur.amountCents += e.amountCents;
  }
  const frequent = [...freqMap.values()].sort((a, b) => b.count - a.count).slice(0, 4);
  const mk = currentMonthKey();
  const s = monthSummary(mk);
  const hasBurn = s.total > 0 || s.spent > 0;

  const donutLegend = items.length ? `<div class="legend">${items.map((it) => `<button class="legend-row" data-action="drill-category" data-id="${esc(it.id)}">
      <span class="legend-dot" style="background:${esc(it.colorHex)}"></span>
      <span class="legend-name">${esc(it.name)}</span>
      <span class="legend-val">${fmt(it.amountCents)}</span>
      <span class="legend-pct">${(it.share * 100).toFixed(1)}%</span>
    </button>`).join('')}</div>` : `<div class="empty" style="padding:14px 8px">${rangeLabel}还没有计入预算的支出</div>`;

  const topHtml = top5.length ? `<div class="top-list">${top5.map((e, i) => {
    const cat = e.categoryId ? catById(e.categoryId) : null;
    return `<button class="top-item" data-action="edit-expense" data-id="${esc(e.id)}">
      <span class="top-rank">${i + 1}</span>
      ${catIcon(cat, 'sm')}
      <div class="tx-main"><div class="tx-title">${esc(e.note || cat?.name || '未分类')}</div><div class="tx-sub"><span>${esc(cat?.name || '未分类')}</span><span>·</span><span>${dayKeyOfIso(e.occurredAt).slice(5).replace('-', '/')} ${timeLabel(e.occurredAt)}</span></div></div>
      <span class="tx-amount">${fmt(e.amountCents)}</span>
    </button>`;
  }).join('')}</div>` : `<div class="empty">暂无数据</div>`;

  const trendRows = trend.map((p) => `<div class="trend-row">
      <span>${esc(p.label)}</span>
      <div class="progress sm ${p.over ? 'over' : 'gold'}"><i style="width:${p.rate != null ? Math.min(100, p.rate) : 0}%"></i></div>
      <span class="tv">${fmt(p.spent)}${p.limit ? ` / ${fmt(p.limit)}` : ''}</span>
      <span style="text-align:right;color:${p.over ? 'var(--red)' : 'var(--muted)'}">${p.rate != null ? `${p.rate.toFixed(0)}%` : '—'}</span>
    </div>`).join('');

  const bucketTitle = { month: '每日支出', '3m': '每周支出', year: '每月支出' }[range];

  return `<div class="dash">
    <div class="analytics-head">
      <div class="seg" role="tablist">
        <button data-action="range" data-range="month" class="${range === 'month' ? 'active' : ''}">本月</button>
        <button data-action="range" data-range="3m" class="${range === '3m' ? 'active' : ''}">近 3 月</button>
        <button data-action="range" data-range="year" class="${range === 'year' ? 'active' : ''}">全年</button>
      </div>
      <span class="small muted">${rangeLabel}共 ${list.length} 笔 · 合计 <b class="gold tnum">${fmt(total)}</b></span>
    </div>

    <div class="card">
      <div class="card-head"><h3 class="card-title">预算燃尽图 <span class="sub">${monthLabel(mk)}</span></h3>
        <span class="small muted">${hasBurn && s.total > 0 ? `已花 ${fmt(s.spent)} / 预算 ${fmt(s.total)}` : ''}</span></div>
      ${hasBurn ? burndownSVG(burndownPoints(mk)) : `<div class="empty">设置本月预算并记下第一笔后，这里会显示实际支出与理想节奏的对比。</div>`}
    </div>

    <div class="two-col">
      <div class="card">
        <div class="card-head"><h3 class="card-title">分类占比 <span class="sub">${rangeLabel}</span></h3></div>
        <div class="donut-wrap">${donutSVG(items, total)}${donutLegend}</div>
      </div>
      <div class="card">
        <div class="card-head"><h3 class="card-title">大额支出 Top 5 <span class="sub">${rangeLabel}</span></h3></div>
        ${topHtml}
        <div class="card-head" style="margin:16px 0 8px"><h3 class="card-title" style="font-size:13px;color:var(--muted)">高频分类</h3></div>
        ${frequent.length ? `<div class="pill-list">${frequent.map((f) => `<span class="freq-chip">${catIcon(f, 'sm')}${esc(f.name)}<b>${f.count} 笔</b><span class="dim">${fmt(f.amountCents)}</span></span>`).join('')}</div>` : '<div class="small dim">暂无数据</div>'}
      </div>
    </div>

    <div class="card">
      <div class="card-head"><h3 class="card-title">${bucketTitle} <span class="sub">${rangeLabel}</span></h3><span class="small dim">${range === 'month' ? '金色柱为周末' : ''}</span></div>
      ${list.length ? barsSVG(buckets) : `<div class="empty">${rangeLabel}还没有计入预算的支出</div>`}
    </div>

    <div class="card">
      <div class="card-head"><h3 class="card-title">近 6 个月趋势 <span class="sub">支出 vs 预算上限</span></h3></div>
      ${trendSVG(trend)}
      <div class="trend-table">${trendRows}</div>
    </div>
  </div>`;
}

function renderSettings() {
  const sm = state.settingsMonth || currentMonthKey();
  const budget = budgetOf(sm);
  const activeCats = state.categories.filter((c) => !c.isArchived).sort((a, b) => a.sortOrder - b.sortOrder);
  const sortedCats = [...state.categories].sort((a, b) => a.sortOrder - b.sortOrder);
  const countByCat = new Map();
  for (const e of state.expenses) if (e.categoryId) countByCat.set(e.categoryId, (countByCat.get(e.categoryId) || 0) + 1);
  const isCurrent = sm === currentMonthKey();

  const startDayOptions = Array.from({ length: 31 }, (_, i) => i + 1)
    .map((d) => `<option value="${d}" ${d === startDay() ? 'selected' : ''}>每月 ${d} 号</option>`).join('');

  const budgetForm = `<div class="card">
    <div class="card-head">
      <div>
        <h3 class="section-title" style="margin:0">月度预算</h3>
        <div class="small muted" style="margin-top:3px">${monthTitle(sm)} · 周期 ${cycleRangeText(sm)}（每月 ${startDay()} 号起）</div>
      </div>
      <div class="month-switch">
        <button class="icon-btn" data-action="settings-month" data-delta="-1" aria-label="上个月">${icon('chevronL')}</button>
        <span class="ms-label">${monthTitle(sm)}</span>
        <button class="icon-btn" data-action="settings-month" data-delta="1" aria-label="下个月">${icon('chevronR')}</button>
      </div>
    </div>
    <div class="start-day-row">
      <label class="start-day-field" for="start-day-select">
        <span class="field-label">每月起始日</span>
        <select class="select" id="start-day-select" aria-label="每月起始日">${startDayOptions}</select>
      </label>
      <div class="small muted start-day-hint">从每月所选日期 00:00 进入新预算周期；当月天数不足时自动取该月最后一天。修改后会保存到账号并同步所有设备，各视图按新起始日重新统计。</div>
    </div>
    <form data-form="budget" data-month="${esc(sm)}" autocomplete="off">
      <label class="field"><span class="field-label">本期总预算（元）</span>
        <input class="input" id="budget-total" inputmode="decimal" placeholder="例如 4000" value="${centsToInput(budget.totalLimitCents)}">
      </label>
      <div class="field-label" style="margin:14px 2px 0">分类子预算（选填，留空表示不限制）</div>
      <div class="budget-grid">
        ${activeCats.map((c) => `<div class="budget-cat">${catIcon(c, 'sm')}<span class="bc-name">${esc(c.name)}</span><input class="input" name="cat:${esc(c.id)}" inputmode="decimal" placeholder="不限" value="${centsToInput(budget.categoryLimits[c.id] || 0)}" aria-label="${esc(c.name)}预算"></div>`).join('')}
      </div>
      <div class="form-error" id="budget-error" style="margin-top:8px"></div>
      <button class="btn btn-gold btn-block" type="submit" style="margin-top:10px">保存 ${esc(monthTitle(sm))} 预算</button>
      <div class="hint-box" style="margin-top:10px">${isCurrent ? `按每月 ${startDay()} 日 00:00 切分预算周期并自动进入新周期，新周期沿用上一个周期的预算模板（总预算与分类子预算）。` : `正在编辑非当前周期（${monthTitle(sm)} · ${cycleRangeText(sm)}）；保存后仅影响该周期。`} 剩余预算 = 总预算 − 当期计入预算的支出。</div>
    </form>
  </div>`;

  const catRows = sortedCats.map((c, index) => {
    const count = countByCat.get(c.id) || 0;
    return `<div class="cat-row">
      ${catIcon(c)}
      <div class="cr-main">
        <div class="cr-name">${esc(c.name)}${c.isArchived ? '<span class="badge">已归档</span>' : ''}</div>
        <div class="cr-sub">${count} 笔历史账单${count > 0 && c.isArchived ? ' · 归档后仍保留统计' : ''}</div>
      </div>
      <div class="cr-actions">
        <button class="btn btn-icon btn-ghost" data-action="cat-move" data-id="${esc(c.id)}" data-dir="-1" ${index === 0 ? 'disabled' : ''} aria-label="上移">${icon('up', 'ic ic-sm')}</button>
        <button class="btn btn-icon btn-ghost" data-action="cat-move" data-id="${esc(c.id)}" data-dir="1" ${index === sortedCats.length - 1 ? 'disabled' : ''} aria-label="下移">${icon('down', 'ic ic-sm')}</button>
        <button class="btn btn-icon btn-ghost" data-action="cat-edit" data-id="${esc(c.id)}" aria-label="编辑分类">${icon('edit', 'ic ic-sm')}</button>
        <button class="btn btn-icon btn-ghost" data-action="cat-archive" data-id="${esc(c.id)}" aria-label="${c.isArchived ? '恢复分类' : '归档分类'}" title="${c.isArchived ? '恢复' : '归档'}">${icon('archive', 'ic ic-sm')}</button>
        <button class="btn btn-icon btn-ghost" data-action="cat-delete" data-id="${esc(c.id)}" ${count > 0 ? 'disabled title="该分类已有历史账单，请改为归档"' : ''} aria-label="删除分类">${icon('trash', 'ic ic-sm')}</button>
      </div>
    </div>`;
  }).join('');

  return `<div class="settings-grid">
    ${budgetForm}
    <div class="card">
      <div class="card-head"><h3 class="section-title" style="margin:0">分类管理</h3><button class="btn btn-sm" data-action="cat-add">${icon('plus', 'ic ic-sm')}新建分类</button></div>
      ${catRows || '<div class="empty">还没有分类</div>'}
      <div class="hint-box" style="margin-top:10px">已有历史账单的分类不能删除，只能归档；归档后不再出现在记账选择里，但历史统计保留。</div>
    </div>

    <div class="card">
      <div class="card-head"><h3 class="section-title" style="margin:0">数据与备份</h3></div>
      <div class="row wrap small muted" style="gap:14px;margin-bottom:12px">
        <label class="check"><input type="radio" name="importMode" value="merge" checked>合并导入（同 id 覆盖）</label>
        <label class="check"><input type="radio" name="importMode" value="replace">覆盖导入（先清空账单与预算）</label>
      </div>
      <div class="data-actions">
        <button class="btn btn-sm" data-action="export-csv">${icon('download', 'ic ic-sm')}导出 CSV</button>
        <button class="btn btn-sm" data-action="export-json">${icon('download', 'ic ic-sm')}导出 JSON 备份</button>
        <button class="btn btn-sm" data-action="import-pick">${icon('upload', 'ic ic-sm')}导入备份</button>
        <button class="btn btn-sm" data-action="sample">载入示例数据</button>
        <button class="btn btn-sm btn-danger" data-action="reset-confirm">${icon('trash', 'ic ic-sm')}清空重置</button>
      </div>
      <input type="file" id="import-file" accept=".json,application/json" hidden>
      <div class="hint-box" style="margin-top:12px">已存 ${state.expenses.length} 笔账单 · ${sortedCats.length} 个分类。数据保存在 WorkBuddy 云服务数据库（PostgreSQL + 行级权限 RLS），按账号隔离。导入同时兼容本 Web 端 JSON 备份与 macOS 版导出的 JSON（分类按名称匹配或自动新建）。</div>
    </div>

    <div class="card">
      <div class="card-head"><h3 class="section-title" style="margin:0">安装到桌面 / 手机</h3></div>
      <div class="row-between wrap" style="gap:12px">
        <div class="small muted" style="line-height:1.8">
          <b class="gold">iPhone / iPad：</b>Safari 打开本页 → 底部「分享」→「添加到主屏幕」，即可像 App 一样全屏使用。<br>
          <b class="gold">Mac / 电脑：</b>Chrome / Edge 地址栏右侧「安装」图标，或 Safari 菜单「文件 → 添加到程序坞」。
        </div>
        ${state.installPrompt ? `<button class="btn btn-gold btn-sm" data-action="install-app">立即安装</button>` : ''}
      </div>
    </div>

    <div class="card">
      <div class="card-head"><h3 class="section-title" style="margin:0">账户</h3></div>
      <div class="row-between wrap">
        <div class="account-row">${avatar(state.user?.name || state.user?.email || '')}<div><div style="font-weight:600">${esc(state.user?.name || '用户')}</div><div class="small muted">${esc(state.user?.email || '')}</div></div></div>
        <button class="btn btn-sm btn-ghost" data-action="logout">${icon('logout', 'ic ic-sm')}退出登录</button>
      </div>
      <div class="hint-box" style="margin-top:12px">同一账号在 Mac 与 iPhone 上登录后，任意一端记账、修改预算或分类，其他端通过云端同步戳在数秒内自动更新；离线时仍可查看已加载的数据，恢复网络后自动追平。</div>
    </div>
  </div>`;
}

// ============ 渲染调度 ============
const ROUTE_TITLES = { dashboard: '本月概览', transactions: '账单明细', analytics: '统计分析', settings: '预算与设置' };

function renderView() {
  const view = $('#view');
  if (!view || !state.user) return;
  if (state.route === 'dashboard') view.innerHTML = renderDashboard();
  else if (state.route === 'transactions') view.innerHTML = renderTransactions();
  else if (state.route === 'analytics') view.innerHTML = renderAnalytics();
  else if (state.route === 'settings') view.innerHTML = renderSettings();
  $$('[data-nav]').forEach((b) => b.classList.toggle('active', b.dataset.nav === state.route));
  const titleEl = $('#topbar-title');
  if (titleEl) titleEl.textContent = ROUTE_TITLES[state.route] || 'BudgetPulse';
  updateShell();
}
function updateShell() {
  const mini = $('#side-mini');
  const userEl = $('#side-user');
  if (mini) {
    const mk = currentMonthKey();
    const s = monthSummary(mk);
    const has = s.total > 0;
    mini.innerHTML = `<div class="sm-label">${monthLabel(mk)} · 剩余预算</div>
      <div class="sm-value">${has ? fmt(s.remaining, { sign: true }) : '未设预算'}</div>
      <div class="progress sm ${has ? s.status : ''}"><i style="width:${has ? s.pct : 0}%"></i></div>
      <div class="sm-meta"><span>已用 ${has ? s.usedPct : 0}%</span><span>${s.daysLeft > 0 ? `剩余 ${s.daysLeft} 天` : '本期已结束'}</span></div>`;
  }
  if (userEl && state.user) {
    userEl.innerHTML = `${avatar(state.user.name || state.user.email || '')}
      <div style="min-width:0"><div class="su-name">${esc(state.user.name || '用户')}</div><div class="small dim" style="max-width:140px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${esc(state.user.email || '')}</div></div>`;
  }
}
function rerenderView() {
  const ae = document.activeElement;
  const focusId = ae && (ae.tagName === 'INPUT' || ae.tagName === 'TEXTAREA') ? ae.id : null;
  const selStart = focusId && ae.setSelectionRange ? (() => { try { return ae.selectionStart; } catch { return null; } })() : null;
  renderView();
  if (focusId) {
    const el = document.getElementById(focusId);
    if (el) {
      el.focus({ preventScroll: true });
      if (selStart != null && el.setSelectionRange) { try { el.setSelectionRange(selStart, selStart); } catch { /* date input 不支持 */ } }
    }
  }
}
function go(route) {
  if (!ROUTE_TITLES[route]) route = 'dashboard';
  state.route = route;
  try { history.replaceState(null, '', `#${route}`); } catch { /* ignore */ }
  renderView();
  window.scrollTo({ top: 0, behavior: 'auto' });
}

// ============ 弹窗打开 ============
function openExpenseModal(id = null) {
  state.modal = { type: 'expense', id };
  renderModal();
  setTimeout(() => { const el = $('#ex-amount'); if (el && !('ontouchstart' in window)) el.focus(); }, 60);
}
function openCategoryModal(id = null) {
  state.modal = { type: 'category', id };
  renderModal();
  setTimeout(() => { const el = $('#cat-name'); if (el && !('ontouchstart' in window)) el.focus(); }, 60);
}

// ============ 事件处理 ============
async function handleQuickSubmit(form) {
  const input = form.querySelector('input[name="text"]');
  const raw = input.value;
  if (!raw.trim()) return;
  const parsed = parseQuick(raw, state.categories, new Date());
  if (!parsed) { toast('没能识别金额，试试「咖啡 32」或「打车 45.5 加班」', 'error'); return; }
  try {
    await api('POST', '/api/expenses', {
      amountCents: parsed.amountCents,
      categoryId: parsed.categoryId,
      occurredAt: parsed.occurredAt,
      note: parsed.note,
      tags: parsed.tags,
      countsTowardBudget: true,
    });
    input.value = '';
    toast(`已记一笔：${parsed.categoryName || '未分类'} ${fmt(parsed.amountCents)}${parsed.note ? ` · ${parsed.note}` : ''}`, 'success');
    await refreshState();
  } catch (err) { toast(err.message, 'error'); }
}

async function handleExpenseSubmit(form) {
  const errorEl = $('#ex-error');
  const amountCents = parseAmountToCents(form.querySelector('#ex-amount').value);
  if (!amountCents) { if (errorEl) errorEl.textContent = '请输入正确的金额（大于 0，最多两位小数）'; return; }
  const dateVal = form.querySelector('#ex-date').value;
  if (!/^\d{4}-\d{2}-\d{2}$/.test(dateVal)) { if (errorEl) errorEl.textContent = '请选择日期'; return; }
  const editingId = form.dataset.id || null;
  const original = editingId ? state.expenses.find((e) => e.id === editingId) : null;
  const timeSource = original ? new Date(original.occurredAt) : new Date();
  const categoryId = form.querySelector('#ex-cat').value || null;
  const note = form.querySelector('#ex-note').value.trim();
  const tags = [...new Set(form.querySelector('#ex-tags').value.split(/[\s,，、#]+/).map((s) => s.trim()).filter(Boolean))].slice(0, 20);
  const countsTowardBudget = form.querySelector('#ex-counted').checked;
  const payload = { amountCents, categoryId, occurredAt: isoFromDateInput(dateVal, timeSource), note, tags, countsTowardBudget };
  if (editingId) payload.id = editingId;
  try {
    await api('POST', '/api/expenses', payload);
    closeModal();
    toast(editingId ? '已更新账单' : '已记一笔', 'success');
    await refreshState();
  } catch (err) { if (errorEl) errorEl.textContent = err.message; else toast(err.message, 'error'); }
}

async function handleBudgetSubmit(form) {
  const month = form.dataset.month;
  const errorEl = $('#budget-error');
  const total = parseBudgetCents($('#budget-total').value);
  if (total === null) { errorEl.textContent = '总预算格式不正确（例如 4000 或 4000.50）'; return; }
  const categoryLimits = {};
  for (const input of $$('input[name^="cat:"]', form)) {
    const cid = input.name.slice(4);
    const v = parseBudgetCents(input.value);
    if (v === null) { errorEl.textContent = '分类预算格式不正确'; return; }
    if (v > 0) categoryLimits[cid] = v;
  }
  try {
    await api('PUT', `/api/budgets/${encodeURIComponent(month)}`, { totalLimitCents: total, categoryLimits });
    toast(`${monthTitle(month)} 预算已保存${startDay() === 1 ? '' : `（周期 ${cycleRangeText(month)}）`}`, 'success');
    await refreshState({ silent: true, month });
  } catch (err) { errorEl.textContent = err.message; }
}

async function handleCategorySubmit(form) {
  const errorEl = $('#cat-error');
  const name = $('#cat-name').value.trim();
  if (!name) { errorEl.textContent = '分类名称不能为空'; return; }
  const payload = { name, icon: $('#cat-icon').value, colorHex: $('#cat-color').value };
  const editingId = form.dataset.id || null;
  try {
    if (editingId) await api('PATCH', `/api/categories/${encodeURIComponent(editingId)}`, payload);
    else await api('POST', '/api/categories', payload);
    closeModal();
    toast(editingId ? '分类已更新' : '分类已创建', 'success');
    await refreshState();
  } catch (err) { errorEl.textContent = err.message; }
}

async function handleAuthSubmit(form) {
  const errorEl = $('#auth-error');
  const emailInput = form.querySelector('#auth-email');
  const codeInput = form.querySelector('#auth-code');
  const btn = $('#auth-submit');
  const email = (emailInput?.value || '').trim();
  const code = (codeInput?.value || '').trim();
  if (errorEl) errorEl.textContent = '';
  if (!authPending || authPending.email !== email) {
    if (errorEl) errorEl.textContent = '请先为当前邮箱获取验证码';
    return;
  }
  if (!code) {
    if (errorEl) errorEl.textContent = '请输入邮件中的验证码';
    codeInput?.focus();
    return;
  }
  if (btn) { btn.disabled = true; btn.textContent = '验证中…'; }
  try {
    const res = await verifyEmailCode({
      email: authPending.email,
      verificationId: authPending.verificationId,
      isExistingUser: authPending.isExistingUser,
      token: code,
    });
    resetAuthFlow();
    state.user = res.user;
    await enterApp();
    toast(res.isNewUser ? '账号已创建，开始记账吧' : '登录成功', 'success');
  } catch (err) {
    if (errorEl) errorEl.textContent = err.message || '验证失败，请重试';
    if (btn) { btn.disabled = false; btn.textContent = '验证并进入'; }
  }
}

async function handleImportFile(file) {
  if (!file) return;
  let payload;
  try {
    payload = JSON.parse(await file.text());
  } catch { toast('无法解析该文件，请选择 JSON 备份文件', 'error'); return; }
  const modeEl = document.querySelector('input[name="importMode"]:checked');
  const mode = modeEl ? modeEl.value : 'merge';
  openConfirm({
    title: '导入备份',
    message: mode === 'replace'
      ? '覆盖导入会先清空当前账号的全部账单与预算，再导入所选文件，操作不可撤销。确定继续？'
      : '合并导入会把文件中的账单与预算合并到当前账号（相同 id 覆盖）。确定继续？',
    confirmText: '开始导入',
    danger: mode === 'replace',
    onConfirm: async () => {
      const res = await api('POST', '/api/import', { mode, payload });
      closeModal();
      toast(`已导入 ${res.imported} 笔账单`, 'success');
      await refreshState();
    },
  });
}

// ============ 导出（浏览器端生成文件，数据源为当前账号的云端账本） ============
function csvEscape(field) {
  const s = String(field ?? '');
  return /[",\n\r]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
}
function exportStamp() {
  const d = new Date();
  return `${d.getFullYear()}${pad2(d.getMonth() + 1)}${pad2(d.getDate())}`;
}
function downloadFile(filename, mime, content) {
  const blob = new Blob([content], { type: mime });
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = filename;
  a.style.display = 'none';
  document.body.appendChild(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 2000);
}
function buildCsvText() {
  const catName = new Map(state.categories.map((c) => [c.id, c.name]));
  const sorted = [...state.expenses].sort((a, b) => a.occurredAt.localeCompare(b.occurredAt));
  const fmtParts = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Shanghai', year: 'numeric', month: '2-digit', day: '2-digit',
    hour: '2-digit', minute: '2-digit', hour12: false,
  });
  const lines = ['日期,时间,分类,金额,备注,标签,计入预算'];
  for (const e of sorted) {
    const parts = fmtParts.formatToParts(new Date(e.occurredAt)).reduce((acc, p) => (p.type !== 'literal' ? { ...acc, [p.type]: p.value } : acc), {});
    lines.push([
      `${parts.year}-${parts.month}-${parts.day}`,
      `${parts.hour === '24' ? '00' : parts.hour}:${parts.minute}`,
      e.categoryId ? (catName.get(e.categoryId) || '未分类') : '未分类',
      (e.amountCents / 100).toFixed(2),
      e.note || '',
      (e.tags || []).map((t) => `#${t}`).join(' '),
      e.countsTowardBudget ? '是' : '否',
    ].map(csvEscape).join(','));
  }
  return '\uFEFF' + lines.join('\r\n');
}
function exportCsv() {
  const count = state.expenses.length;
  downloadFile(`budgetpulse-${exportStamp()}.csv`, 'text/csv;charset=utf-8', buildCsvText());
  toast(`已导出 ${count} 笔账单（CSV）`, 'success');
}
function buildBackupPayload() {
  return {
    app: 'BudgetPulse',
    version: 2,
    currency: 'CNY',
    exported_at: new Date().toISOString(),
    categories: [...state.categories].sort((a, b) => a.sortOrder - b.sortOrder),
    expenses: [...state.expenses].sort((a, b) => a.occurredAt.localeCompare(b.occurredAt)),
    budgets: Object.entries(state.budgets).map(([month, b]) => ({ month, ...b })),
  };
}
function exportBackup() {
  const payload = buildBackupPayload();
  downloadFile(`budgetpulse-backup-${exportStamp()}.json`, 'application/json;charset=utf-8', JSON.stringify(payload, null, 2));
  toast(`已导出 JSON 备份（${payload.expenses.length} 笔账单）`, 'success');
}

async function confirmYes() {
  const m = state.modal;
  if (!m || m.type !== 'confirm') return;
  const btn = document.querySelector('[data-action="confirm-yes"]');
  if (btn) { btn.disabled = true; btn.textContent = '处理中…'; }
  try {
    await m.onConfirm();
  } catch (err) {
    toast(err.message || '操作失败', 'error');
    if (state.modal === m) closeModal();
  }
}

async function onClick(e) {
  if (e.target.closest('[data-action="send-code"]')) { await handleSendCode(); return; }

  const navEl = e.target.closest('[data-nav]');
  if (navEl && state.user) { go(navEl.dataset.nav); return; }

  const tipTarget = e.target.closest('[data-tip]');
  if (tipTarget) showChartTip(tipTarget.dataset.tip, e.clientX, e.clientY, true);

  const el = e.target.closest('[data-action]');
  if (!el) return;
  if (el.classList.contains('modal-backdrop') && e.target !== el) return;
  const action = el.dataset.action;

  switch (action) {
    case 'open-add': openExpenseModal(); break;
    case 'close-modal': closeModal(); break;
    case 'edit-expense': openExpenseModal(el.dataset.id); break;
    case 'pick-cat': {
      $$('.cat-pick').forEach((b) => b.classList.toggle('active', b === el));
      const hidden = $('#ex-cat'); if (hidden) hidden.value = el.dataset.id || '';
      break;
    }
    case 'pick-date': {
      const input = $('#ex-date');
      if (input) {
        const d = new Date(); d.setDate(d.getDate() + Number(el.dataset.offset || 0));
        input.value = dayKeyOfDate(d);
      }
      $$('[data-action="pick-date"]').forEach((b) => b.classList.toggle('active', b === el));
      break;
    }
    case 'pick-icon': {
      $$('.icon-pick').forEach((b) => b.classList.toggle('active', b === el));
      const hidden = $('#cat-icon'); if (hidden) hidden.value = el.dataset.icon;
      break;
    }
    case 'pick-color': {
      $$('.color-pick').forEach((b) => b.classList.toggle('active', b === el));
      const hidden = $('#cat-color'); if (hidden) hidden.value = el.dataset.color;
      break;
    }
    case 'save-expense': {
      const form = document.querySelector('form[data-form="expense"]');
      if (form) await handleExpenseSubmit(form);
      break;
    }
    case 'save-category': {
      const form = document.querySelector('form[data-form="category"]');
      if (form) await handleCategorySubmit(form);
      break;
    }
    case 'delete-expense': {
      const id = el.dataset.id;
      openConfirm({
        title: '删除这笔账单？',
        message: '删除后不可恢复，并会实时同步到所有登录设备。',
        confirmText: '删除',
        danger: true,
        onConfirm: async () => {
          await api('DELETE', `/api/expenses/${encodeURIComponent(id)}`);
          closeModal();
          toast('账单已删除', 'success');
          await refreshState();
        },
      });
      break;
    }
    case 'confirm-yes': await confirmYes(); break;
    case 'range': {
      state.analyticsRange = el.dataset.range;
      rerenderView();
      break;
    }
    case 'drill-category': {
      state.filters = { q: '', categoryId: el.dataset.id, range: 'month', countedOnly: true };
      go('transactions');
      break;
    }
    case 'settings-month': {
      const delta = Number(el.dataset.delta || 0);
      state.settingsMonth = shiftMonthKey(state.settingsMonth || currentMonthKey(), delta);
      try { await refreshState({ silent: true, month: state.settingsMonth }); } catch (err) { toast(err.message, 'error'); }
      break;
    }
    case 'cat-add': openCategoryModal(null); break;
    case 'cat-edit': openCategoryModal(el.dataset.id); break;
    case 'cat-move': {
      const sorted = [...state.categories].sort((a, b) => a.sortOrder - b.sortOrder).map((c) => c.id);
      const idx = sorted.indexOf(el.dataset.id);
      const swap = idx + Number(el.dataset.dir || 0);
      if (idx < 0 || swap < 0 || swap >= sorted.length) break;
      [sorted[idx], sorted[swap]] = [sorted[swap], sorted[idx]];
      try { await api('POST', '/api/categories/reorder', { ids: sorted }); await refreshState(); }
      catch (err) { toast(err.message, 'error'); }
      break;
    }
    case 'cat-archive': {
      const cat = catById(el.dataset.id);
      if (!cat) break;
      try {
        await api('PATCH', `/api/categories/${encodeURIComponent(cat.id)}`, { isArchived: !cat.isArchived });
        toast(cat.isArchived ? '分类已恢复' : '分类已归档', 'success');
        await refreshState();
      } catch (err) { toast(err.message, 'error'); }
      break;
    }
    case 'cat-delete': {
      const cat = catById(el.dataset.id);
      if (!cat) break;
      openConfirm({
        title: `删除分类「${cat.name}」？`,
        message: '仅可删除没有历史账单的分类；删除后不可恢复。',
        confirmText: '删除',
        danger: true,
        onConfirm: async () => {
          await api('DELETE', `/api/categories/${encodeURIComponent(cat.id)}`);
          closeModal();
          toast('分类已删除', 'success');
          await refreshState();
        },
      });
      break;
    }
    case 'sample': {
      openConfirm({
        title: '载入示例数据？',
        message: '会向当前账号追加最近 6 个月约 168 笔示例账单，并写入对应月份的预算模板（含分类子预算），方便体验图表与统计。',
        confirmText: '载入示例',
        onConfirm: async () => {
          const res = await api('POST', '/api/sample', {});
          closeModal();
          toast(`已载入 ${res.added} 笔示例账单`, 'success');
          await refreshState();
        },
      });
      break;
    }
    case 'reset-confirm': {
      openConfirm({
        title: '清空并重置？',
        message: '会删除当前账号的全部账单与预算，并把分类恢复为 6 个预置分类；所有设备同步生效，不可恢复。建议先导出 JSON 备份。',
        confirmText: '清空重置',
        danger: true,
        onConfirm: async () => {
          await api('POST', '/api/reset', {});
          closeModal();
          toast('已清空重置', 'success');
          await refreshState();
        },
      });
      break;
    }
    case 'import-pick': { const f = $('#import-file'); if (f) f.click(); break; }
    case 'export-csv': exportCsv(); break;
    case 'export-json': exportBackup(); break;
    case 'install-app': {
      if (state.installPrompt) {
        state.installPrompt.prompt();
        try { await state.installPrompt.userChoice; } catch { /* ignore */ }
        state.installPrompt = null;
        rerenderView();
      }
      break;
    }
    case 'logout': {
      try { await cloudLogout(); } catch { /* 本地会话已清理 */ }
      resetAuthFlow();
      handleSignedOut();
      break;
    }
    default: break;
  }
}

async function onSubmit(e) {
  const form = e.target.closest('form[data-form]');
  if (!form) return;
  e.preventDefault();
  const kind = form.dataset.form;
  if (kind === 'auth') { await handleAuthSubmit(form); return; }
  if (kind === 'quick') { await handleQuickSubmit(form); return; }
  if (kind === 'expense') { await handleExpenseSubmit(form); return; }
  if (kind === 'budget') { await handleBudgetSubmit(form); return; }
  if (kind === 'category') { await handleCategorySubmit(form); return; }
}

function onInput(e) {
  const t = e.target;
  if (t.id === 'f-q') {
    state.filters.q = t.value;
    const list = filteredTransactions();
    const listCard = $('#tx-list-card');
    const summary = $('#tx-summary');
    if (listCard) listCard.innerHTML = txListHTML(list);
    if (summary) summary.textContent = txSummaryText(list);
    return;
  }
  if (t.id === 'auth-email' || t.id === 'auth-code') {
    const errorEl = $('#auth-error');
    if (errorEl && errorEl.textContent) errorEl.textContent = '';
  }
}
async function onChange(e) {
  const t = e.target;
  if (t.id === 'f-cat') { state.filters.categoryId = t.value; rerenderView(); return; }
  if (t.id === 'f-range') { state.filters.range = t.value; rerenderView(); return; }
  if (t.id === 'f-counted') { state.filters.countedOnly = t.checked; rerenderView(); return; }
  if (t.id === 'start-day-select') {
    const day = clampStartDay(Number(t.value));
    if (day === state.monthStartDay) return;
    try {
      await api('PUT', '/api/settings', { monthStartDay: day });
      state.monthStartDay = day;
      state.settingsMonth = currentMonthKey();
      toast(`每月起始日已设为 ${day} 号 · 当前周期 ${cycleRangeText(state.settingsMonth)}`, 'success');
      await refreshState({ silent: true, month: state.settingsMonth });
    } catch (err) {
      toast(err.message || '保存每月起始日失败', 'error');
      rerenderView();
    }
    return;
  }
  if (t.id === 'import-file') {
    const file = t.files && t.files[0];
    t.value = '';
    if (file) await handleImportFile(file);
  }
}

// 图表 Tooltip
let tipTimer = null;
function showChartTip(text, x, y, temporary = false) {
  const tipEl = $('#chart-tip');
  if (!tipEl) return;
  tipEl.textContent = text;
  tipEl.hidden = false;
  const left = Math.min(window.innerWidth - 16, Math.max(16, x));
  const top = Math.max(46, y - 6);
  tipEl.style.left = `${left}px`;
  tipEl.style.top = `${top}px`;
  if (temporary) {
    clearTimeout(tipTimer);
    tipTimer = setTimeout(() => { tipEl.hidden = true; }, 2400);
  }
}
function bindTooltip() {
  const tipEl = $('#chart-tip');
  if (!tipEl) return;
  document.addEventListener('pointerover', (e) => {
    const t = e.target.closest && e.target.closest('[data-tip]');
    if (t && e.pointerType !== 'touch') { clearTimeout(tipTimer); showChartTip(t.dataset.tip, e.clientX, e.clientY); }
  });
  document.addEventListener('pointermove', (e) => {
    if (e.pointerType === 'touch') return;
    const t = e.target.closest && e.target.closest('[data-tip]');
    if (t) showChartTip(t.dataset.tip, e.clientX, e.clientY);
  });
  document.addEventListener('pointerout', (e) => {
    const t = e.target.closest && e.target.closest('[data-tip]');
    if (t && e.pointerType !== 'touch') tipEl.hidden = true;
  });
  window.addEventListener('scroll', () => { tipEl.hidden = true; }, { passive: true });
}

// ============ 应用入口 ============
async function enterApp() {
  $('#auth-view').hidden = true;
  $('#app-view').hidden = false;
  state.settingsMonth = currentMonthKey();
  const hashRoute = (location.hash || '').replace('#', '');
  if (ROUTE_TITLES[hashRoute]) state.route = hashRoute;
  try {
    await refreshState({ silent: true });
    setSync('ok');
  } catch (err) {
    if (err.status === 401) return;
    setSync(err.status === 0 ? 'offline' : 'ok');
    toast(err.message, 'error');
  }
  startSync();
  renderView();
}

async function boot() {
  document.addEventListener('click', (e) => { onClick(e).catch((err) => toast(err.message || '操作失败', 'error')); });
  document.addEventListener('submit', (e) => { onSubmit(e).catch((err) => toast(err.message || '操作失败', 'error')); });
  document.addEventListener('input', onInput);
  document.addEventListener('change', (e) => { onChange(e).catch((err) => toast(err.message || '操作失败', 'error')); });
  bindTooltip();

  window.addEventListener('beforeinstallprompt', (e) => {
    e.preventDefault();
    state.installPrompt = e;
    if (state.user && state.route === 'settings') rerenderView();
  });
  window.addEventListener('appinstalled', () => { state.installPrompt = null; });
  window.addEventListener('online', () => { if (state.user) scheduleRefresh(); });
  document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'visible' && state.user) scheduleRefresh(); });

  if ('serviceWorker' in navigator && (location.protocol === 'https:' || location.hostname === 'localhost' || location.hostname === '127.0.0.1')) {
    navigator.serviceWorker.register('/sw.js').catch(() => {});
  }

  if (!initCloud()) {
    showAuth('云服务组件加载失败，请检查网络后刷新页面重试。');
    return;
  }
  onAuthChange((event) => {
    if (event === 'SIGNED_OUT' && state.user) handleSignedOut();
  });
  try {
    const user = await restoreUser();
    if (user) {
      state.user = user;
      await enterApp();
      return;
    }
  } catch (err) {
    showAuth(err.message || '恢复登录状态失败，请重新登录。');
    return;
  }
  showAuth();
}

boot();
