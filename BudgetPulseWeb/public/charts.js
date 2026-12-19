// 轻量 SVG 图表：燃尽图 / 分类环形图 / 分桶柱状图 / 近 6 月趋势
// 所有金额单位为「分」（整数），只做显示换算。
const W = 640;
const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;').replace(/>/g, '&gt;');

function niceMax(v) {
  if (!(v > 0)) return 100;
  const pow = Math.pow(10, Math.floor(Math.log10(v)));
  const n = v / pow;
  const step = n <= 1 ? 1 : n <= 2 ? 2 : n <= 2.5 ? 2.5 : n <= 5 ? 5 : 10;
  return step * pow;
}
function yuan(cents) {
  const y = cents / 100;
  return y.toLocaleString('zh-CN', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
}
function compact(cents) {
  const y = cents / 100;
  if (y >= 10000) return `¥${(y / 10000).toFixed(y >= 100000 ? 0 : 1).replace(/\.0$/, '')}万`;
  if (y >= 1000) return `¥${(y / 1000).toFixed(1).replace(/\.0$/, '')}k`;
  return `¥${Math.round(y)}`;
}
const tip = (text) => `data-tip="${esc(text)}"`;

/** 预算燃尽图：实际累计支出面积线 vs 理想匀速基准线 */
export function burndownSVG(points) {
  const H = 224;
  const padL = 46, padR = 16, padT = 16, padB = 28;
  const iw = W - padL - padR, ih = H - padT - padB;
  const maxActual = Math.max(0, ...points.map((p) => p.actual ?? 0));
  const maxIdeal = Math.max(0, ...points.map((p) => p.ideal ?? 0));
  const yMax = niceMax(Math.max(maxActual, maxIdeal, 1) * 1.06);
  const n = points.length;
  const x = (i) => padL + (n <= 1 ? 0 : (iw * i) / (n - 1));
  const y = (v) => padT + ih - (v / yMax) * ih;

  let grid = '';
  for (let t = 0; t <= 2; t += 1) {
    const val = (yMax * t) / 2;
    const yy = y(val);
    grid += `<line x1="${padL}" x2="${W - padR}" y1="${yy.toFixed(1)}" y2="${yy.toFixed(1)}" class="c-grid"/>`
      + `<text x="${padL - 8}" y="${(yy + 4).toFixed(1)}" text-anchor="end" class="c-axis">${compact(val)}</text>`;
  }

  const idealPath = points.map((p, i) => `${i ? 'L' : 'M'}${x(i).toFixed(1)} ${y(p.ideal).toFixed(1)}`).join(' ');
  let lastIdx = -1;
  points.forEach((p, i) => { if (p.actual !== null && p.actual !== undefined) lastIdx = i; });
  let actualPath = '';
  let areaPath = '';
  if (lastIdx >= 0) {
    actualPath = points.slice(0, lastIdx + 1).map((p, i) => `${i ? 'L' : 'M'}${x(i).toFixed(1)} ${y(p.actual).toFixed(1)}`).join(' ');
    areaPath = `${actualPath} L${x(lastIdx).toFixed(1)} ${(padT + ih).toFixed(1)} L${x(0).toFixed(1)} ${(padT + ih).toFixed(1)} Z`;
  }
  const tickIdx = [...new Set([0, Math.floor((n - 1) / 2), n - 1])];
  const xLabels = tickIdx.map((i) => `<text x="${x(i).toFixed(1)}" y="${H - 8}" text-anchor="middle" class="c-axis">${points[i].day}日</text>`).join('');
  const hovers = points.map((p, i) => {
    if (p.actual === null || p.actual === undefined) return '';
    const label = p.dateLabel ? `${p.dateLabel}${p.offset ? `（第 ${p.offset} 天）` : ''}` : `第 ${p.day} 天`;
    return `<circle cx="${x(i).toFixed(1)}" cy="${y(p.actual).toFixed(1)}" r="12" fill="transparent" ${tip(`${label} · 已花 ¥${yuan(p.actual)} · 理想 ¥${yuan(p.ideal)}`)}/>`;
  }).join('');
  const todayDot = lastIdx >= 0
    ? `<circle cx="${x(lastIdx).toFixed(1)}" cy="${y(points[lastIdx].actual).toFixed(1)}" r="4.5" class="c-dot"/>`
    : '';
  return `<svg viewBox="0 0 ${W} ${H}" class="chart" role="img" aria-label="预算燃尽图">${grid}<path d="${areaPath}" class="c-area"/><path d="${idealPath}" class="c-ideal"/><path d="${actualPath}" class="c-line"/>${todayDot}${xLabels}${hovers}</svg>`;
}

/** 分类占比环形图 */
export function donutSVG(items, totalCents) {
  const size = 200, r = 72, sw = 22, c = 2 * Math.PI * r;
  const cx = size / 2;
  let offset = 0;
  let segs = '';
  for (const item of items) {
    const share = Math.max(0, Math.min(1, item.share || 0));
    if (share <= 0) continue;
    const len = share * c;
    segs += `<circle cx="${cx}" cy="${cx}" r="${r}" fill="none" stroke="${esc(item.colorHex || '#8E8E93')}" stroke-width="${sw}" `
      + `stroke-dasharray="${Math.max(len - 2, 0).toFixed(2)} ${(c - Math.max(len - 2, 0)).toFixed(2)}" stroke-dashoffset="${(-offset).toFixed(2)}" `
      + `transform="rotate(-90 ${cx} ${cx})" ${tip(`${item.name} · ¥${yuan(item.amountCents)} · ${(share * 100).toFixed(1)}%`)}/>`;
    offset += len;
  }
  if (!segs) {
    segs = `<circle cx="${cx}" cy="${cx}" r="${r}" fill="none" class="c-track" stroke-width="${sw}"/>`;
  }
  return `<svg viewBox="0 0 ${size} ${size}" class="donut" role="img" aria-label="分类占比">${segs}`
    + `<text x="${cx}" y="${cx - 8}" text-anchor="middle" class="d-label">已支出</text>`
    + `<text x="${cx}" y="${cx + 15}" text-anchor="middle" class="d-value">${totalCents > 0 ? '¥' + compact(totalCents).slice(1) : '¥0'}</text></svg>`;
}

/** 分桶柱状图（本月按日 / 近 3 月按周 / 全年按月） */
export function barsSVG(buckets) {
  const H = 208;
  const padL = 46, padR = 12, padT = 16, padB = 28;
  const iw = W - padL - padR, ih = H - padT - padB;
  const n = Math.max(buckets.length, 1);
  const yMax = niceMax(Math.max(1, ...buckets.map((b) => b.amount)) * 1.08);
  const y = (v) => padT + ih - (v / yMax) * ih;
  let grid = '';
  for (let t = 0; t <= 2; t += 1) {
    const val = (yMax * t) / 2;
    const yy = y(val);
    grid += `<line x1="${padL}" x2="${W - padR}" y1="${yy.toFixed(1)}" y2="${yy.toFixed(1)}" class="c-grid"/>`
      + `<text x="${padL - 8}" y="${(yy + 4).toFixed(1)}" text-anchor="end" class="c-axis">${compact(val)}</text>`;
  }
  const slot = iw / n;
  const bw = Math.max(4, Math.min(26, slot * 0.62));
  const labelEvery = Math.max(1, Math.ceil(n / 10));
  let bars = '';
  let labels = '';
  buckets.forEach((b, i) => {
    const cx = padL + slot * i + slot / 2;
    const top = y(b.amount);
    const h = Math.max(0, padT + ih - top);
    if (b.amount > 0) {
      bars += `<rect x="${(cx - bw / 2).toFixed(1)}" y="${top.toFixed(1)}" width="${bw.toFixed(1)}" height="${Math.max(h, 2).toFixed(1)}" rx="${Math.min(4, bw / 2).toFixed(1)}" class="bar ${b.isWeekend ? 'bar-gold' : ''}"/>`;
    }
    bars += `<rect x="${(padL + slot * i).toFixed(1)}" y="${padT}" width="${slot.toFixed(1)}" height="${ih}" fill="transparent" ${tip(`${b.fullLabel || b.label} · ¥${yuan(b.amount)} · ${b.count || 0} 笔`)}/>`;
    if (i % labelEvery === 0 || i === n - 1) {
      labels += `<text x="${cx.toFixed(1)}" y="${H - 8}" text-anchor="middle" class="c-axis">${esc(b.label)}</text>`;
    }
  });
  return `<svg viewBox="0 0 ${W} ${H}" class="chart" role="img" aria-label="支出分布柱状图">${grid}${bars}${labels}</svg>`;
}

/** 近 6 月支出 vs 预算趋势 */
export function trendSVG(points) {
  const H = 212;
  const padL = 46, padR = 14, padT = 18, padB = 28;
  const iw = W - padL - padR, ih = H - padT - padB;
  const vals = points.flatMap((p) => [p.spent, p.limit ?? 0]);
  const yMax = niceMax(Math.max(1, ...vals) * 1.1);
  const y = (v) => padT + ih - (v / yMax) * ih;
  const n = Math.max(points.length, 1);
  const slot = iw / n;
  const bw = Math.min(34, slot * 0.46);
  let grid = '';
  for (let t = 0; t <= 2; t += 1) {
    const val = (yMax * t) / 2;
    const yy = y(val);
    grid += `<line x1="${padL}" x2="${W - padR}" y1="${yy.toFixed(1)}" y2="${yy.toFixed(1)}" class="c-grid"/>`
      + `<text x="${padL - 8}" y="${(yy + 4).toFixed(1)}" text-anchor="end" class="c-axis">${compact(val)}</text>`;
  }
  let bars = '';
  let labels = '';
  let limitPath = '';
  let limitDots = '';
  let limitStarted = false;
  points.forEach((p, i) => {
    const cx = padL + slot * i + slot / 2;
    const top = y(p.spent);
    const base = padT + ih;
    const h = Math.max(0, base - top);
    bars += `<rect x="${(cx - bw / 2).toFixed(1)}" y="${top.toFixed(1)}" width="${bw.toFixed(1)}" height="${Math.max(h, 2).toFixed(1)}" rx="4" class="bar ${p.over ? 'bar-red' : 'bar-gold'}"/>`;
    bars += `<rect x="${(padL + slot * i).toFixed(1)}" y="${padT}" width="${slot.toFixed(1)}" height="${ih}" fill="transparent" ${tip(`${p.label} · 支出 ¥${yuan(p.spent)}${p.limit ? ` · 预算 ¥${yuan(p.limit)}` : ''}${p.rate != null ? ` · 达成 ${p.rate.toFixed(0)}%` : ''}`)}/>`;
    labels += `<text x="${cx.toFixed(1)}" y="${H - 8}" text-anchor="middle" class="c-axis">${esc(p.label)}</text>`;
    if (p.limit != null) {
      const ly = y(p.limit);
      limitPath += `${limitStarted ? 'L' : 'M'}${cx.toFixed(1)} ${ly.toFixed(1)} `;
      limitDots += `<circle cx="${cx.toFixed(1)}" cy="${ly.toFixed(1)}" r="3" class="c-dot-soft"/>`;
      limitStarted = true;
    }
  });
  return `<svg viewBox="0 0 ${W} ${H}" class="chart" role="img" aria-label="近 6 个月支出趋势">${grid}${bars}`
    + `<path d="${limitPath}" class="c-ideal"/>${limitDots}${labels}</svg>`;
}
