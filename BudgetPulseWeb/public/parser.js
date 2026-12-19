// 快捷自然语言解析与金额工具（移植自 macOS 版 QuickInputParser）
const FULLWIDTH = '０１２３４５６７８９．＋－　';
const HALFWIDTH = '0123456789.+- ';

const BUILTIN_ALIASES = {
  '餐饮零食': ['餐饮零食', '餐饮', '零食', '外卖', '吃饭', '早饭', '早餐', '午饭', '午餐', '晚饭', '晚餐', '夜宵', '咖啡', '奶茶', '喝的', '小吃', '水果'],
  '交通出行': ['交通出行', '交通', '打车', '滴滴', '地铁', '公交', '高铁', '火车', '机票', '加油', '停车', '过路费', '共享单车'],
  '购物娱乐': ['购物娱乐', '购物', '娱乐', '淘宝', '京东', '拼多多', '衣服', '电影', '游戏', '演唱会', '门票', '数码', '家电'],
  '社交聚餐': ['社交聚餐', '聚餐', '社交', '请客', '朋友', '火锅', '烧烤', '聚会', '约会', '团建'],
  '数码订阅': ['数码订阅', '订阅', '会员', '软件', 'iCloud', 'App Store', '配件', '充电器', '耳机', '云服务', '续费'],
  '其他额外': ['其他额外', '其他', '其它', '杂项', '意外', '临时'],
};

export function aliasesFor(category) {
  const list = BUILTIN_ALIASES[category.name] || [];
  return [...new Set([category.name, ...list])];
}

/** 金额字符串 → 整数分；非法输入返回 null。绝不使用浮点累加 */
export function parseAmountToCents(raw) {
  let s = String(raw ?? '').trim().replace(/[,，\s]/g, '').replace(/^[¥￥]/, '');
  s = s.replace(new RegExp(`[${FULLWIDTH.slice(0, 11)}]`, 'g'), (ch) => HALFWIDTH[FULLWIDTH.indexOf(ch)]);
  if (!s) return null;
  if (s.startsWith('.')) s = `0${s}`;
  if (!/^\d{1,9}(\.\d{1,2})?$/.test(s)) return null;
  const [whole, frac = ''] = s.split('.');
  const cents = Number(whole) * 100 + Number((frac + '00').slice(0, 2));
  if (!Number.isSafeInteger(cents) || cents <= 0) return null;
  return cents;
}

export function centsToInput(cents) {
  if (!cents) return '';
  const whole = Math.floor(cents / 100);
  const frac = cents % 100;
  return frac ? `${whole}.${String(frac).padStart(2, '0')}` : String(whole);
}

/**
 * 解析「昨天 咖啡 32 #日常」这类快捷文本。
 * @returns {{amountCents:number, categoryId:string|null, categoryName:string|null, note:string,
 *   tags:string[], occurredAt:string, dayOffset:number, dateLabel:string, matchedKeyword:string|null}|null}
 */
export function parseQuick(raw, categories, now = new Date()) {
  let text = String(raw ?? '');
  for (const ch of text) {
    const idx = FULLWIDTH.indexOf(ch);
    if (idx >= 0) text = text.replace(ch, HALFWIDTH[idx]);
  }
  text = text.trim();
  if (!text) return null;

  // 1. #标签
  const tags = [];
  text = text.replace(/#([^\s#]+)/g, (_, tag) => {
    const clean = tag.replace(/[，,。.、:：;；]+$/, '');
    if (clean) tags.push(clean.slice(0, 24));
    return ' ';
  });

  // 2. 相对日期
  let dayOffset = 0;
  let dateLabel = '今天';
  for (const [token, offset] of [['大前天', -3], ['前天', -2], ['昨天', -1], ['今天', 0]]) {
    if (text.includes(token)) {
      text = text.replace(token, ' ');
      dayOffset = offset;
      dateLabel = token;
      break;
    }
  }

  // 3. 金额：优先带货币符号/单位，否则取最大数字
  let amountStr = null;
  const anchored = text.match(/(?:¥|￥|RMB|rmb)\s*(\d+(?:\.\d{1,2})?)/)
    || text.match(/(\d+(?:\.\d{1,2})?)\s*(?:元|块|块钱|RMB|rmb)/);
  if (anchored) {
    amountStr = anchored[1];
    text = text.replace(anchored[0], ' ');
  } else {
    let best = null;
    for (const m of text.matchAll(/\d+(?:\.\d{1,2})?/g)) {
      const value = Number(m[0]);
      if (value > 0 && (!best || value >= best.value)) best = { value, raw: m[0], index: m.index, length: m[0].length };
    }
    if (!best) return null;
    amountStr = best.raw;
    text = `${text.slice(0, best.index)} ${text.slice(best.index + best.length)}`;
  }
  const amountCents = parseAmountToCents(amountStr);
  if (!amountCents) return null;

  // 4. 分类关键词，最长匹配优先
  const active = categories.filter((c) => !c.isArchived).sort((a, b) => a.sortOrder - b.sortOrder);
  let matchedCategory = null;
  let matchedKeyword = null;
  let bestLen = 0;
  for (const category of active) {
    for (const kw of aliasesFor(category)) {
      if (!kw) continue;
      const kwLen = Array.from(kw).length;
      if (kwLen <= bestLen) continue;
      const idx = text.toLowerCase().indexOf(kw.toLowerCase());
      if (idx >= 0) {
        matchedCategory = category;
        matchedKeyword = text.slice(idx, idx + kw.length);
        bestLen = kwLen;
      }
    }
  }
  if (matchedKeyword) {
    const idx = text.toLowerCase().indexOf(matchedKeyword.toLowerCase());
    text = `${text.slice(0, idx)} ${text.slice(idx + matchedKeyword.length)}`;
  }

  // 5. 备注（若去掉分类关键词后没有剩余文字，则用匹配到的关键词作为备注，标题更直观）
  let note = text.replace(/\s+/g, ' ')
    .replace(/^[\s，,。.、:：;；\-—~]+|[\s，,。.、:：;；\-—~]+$/g, '')
    .slice(0, 60);
  if (!note && matchedKeyword) note = matchedKeyword;

  const occurred = new Date(now.getTime());
  occurred.setDate(occurred.getDate() + dayOffset);
  return {
    amountCents,
    categoryId: matchedCategory?.id ?? null,
    categoryName: matchedCategory?.name ?? null,
    note,
    tags,
    occurredAt: occurred.toISOString(),
    dayOffset,
    dateLabel,
    matchedKeyword,
  };
}
