// 拼假 · 工具包 leave-planner 1.0.0
// 在放假表里找「请最少的假、连休最久」的窗口：请 3 休 13 这一类。只用本机的节假日与调休表，没有联网。
// 打分：连休天数 - 2 × 请假天数（每请 1 天，至少要换回 2 天休息才算划算）；必须包含至少一个法定假日；方案之间不重叠。
// 2027 年放假表一公布（节假日数据自动更新），这里不用改；没公布时只排到今年年底，并如实说一句。
// 用到的能力：calendar。时间一律取 ctx.now。

var I18N = {
  'zh-Hans': {
    plan: '请 %d 休 %d · %s ～ %s', leave: '要请的日子：%s', range: '%s ～ %s', sep: '、', none: '近期没有找到划算的请假方案', yearNote: '%d 年的放假安排还没公布，公布后会自动补上方案',
    heroPlan: '请 %d 休 %d', rowLeave: '要请的日子', rowRest: '连休', rowGain: '多换到', rowGainV: '%d 天休息', gainNote: '请 %d 天，多换来 %d 天休息', others: '其他方案', copy: '复制方案',
    dfmt: '%d月%d日', dfirst: '0', wd: ['周日', '周一', '周二', '周三', '周四', '周五', '周六']
  },
  'zh-Hant': {
    plan: '請 %d 休 %d · %s ～ %s', leave: '要請的日子：%s', range: '%s ～ %s', sep: '、', none: '近期沒有找到划算的請假方案', yearNote: '%d 年的放假安排還沒公布，公布後會自動補上方案',
    heroPlan: '請 %d 休 %d', rowLeave: '要請的日子', rowRest: '連休', rowGain: '多換到', rowGainV: '%d 天休息', gainNote: '請 %d 天，多換來 %d 天休息', others: '其他方案', copy: '複製方案',
    dfmt: '%d月%d日', dfirst: '0', wd: ['週日', '週一', '週二', '週三', '週四', '週五', '週六']
  },
  'en': {
    plan: 'Take %d, get %d off · %s – %s', leave: 'Days to take off: %s', range: '%s – %s', sep: ', ', none: 'No worthwhile leave plan found for now', yearNote: 'The %d holiday schedule isn’t out yet; plans will be added automatically',
    heroPlan: 'Take %d, get %d', rowLeave: 'Days to take off', rowRest: 'Days off in a row', rowGain: 'Extra rest', rowGainV: '%d days', gainNote: 'Take %d days, gain %d days of rest', others: 'Other plans', copy: 'Copy plan',
    dfmt: '%d/%d', dfirst: '0', wd: ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat']
  },
  'ja': {
    plan: '%d 日休んで %d 連休 · %s ～ %s', leave: '休みを取る日：%s', range: '%s ～ %s', sep: '、', none: '今のところお得な休み方は見つかりません', yearNote: '%d 年の祝日予定はまだ未公表です。公表後に自動で追加されます',
    heroPlan: '%d 日休んで %d 連休', rowLeave: '休みを取る日', rowRest: '連休', rowGain: '増える休み', rowGainV: '%d 日', gainNote: '%d 日休んで、休みが %d 日増えます', others: 'ほかのプラン', copy: 'プランをコピー',
    dfmt: '%d月%d日', dfirst: '0', wd: ['日', '月', '火', '水', '木', '金', '土']
  },
  'ko': {
    plan: '%d일 쉬고 %d일 연휴 · %s ~ %s', leave: '휴가 낼 날: %s', range: '%s ~ %s', sep: ', ', none: '지금은 알맞은 휴가 계획이 없어요', yearNote: '%d년 휴일 일정이 아직 발표되지 않았어요. 발표되면 자동으로 추가돼요',
    heroPlan: '%d일 쉬고 %d일 연휴', rowLeave: '휴가 낼 날', rowRest: '연휴', rowGain: '더 쉬는 날', rowGainV: '%d일', gainNote: '%d일 쓰면 %d일을 더 쉬어요', others: '다른 계획', copy: '계획 복사',
    dfmt: '%d월 %d일', dfirst: '0', wd: ['일', '월', '화', '수', '목', '금', '토']
  },
  'de': {
    plan: '%d nehmen, %d frei · %s – %s', leave: 'Urlaubstage: %s', range: '%s – %s', sep: ', ', none: 'Derzeit kein lohnender Brückentag-Plan', yearNote: 'Der Feiertagsplan %d ist noch nicht veröffentlicht; Pläne erscheinen dann automatisch',
    heroPlan: '%d nehmen, %d frei', rowLeave: 'Urlaubstage', rowRest: 'Freie Tage am Stück', rowGain: 'Mehr frei', rowGainV: '%d Tage', gainNote: '%d Tage nehmen, %d Tage mehr frei', others: 'Weitere Pläne', copy: 'Plan kopieren',
    dfmt: '%d.%d.', dfirst: '1', wd: ['So', 'Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa']
  },
  'fr': {
    plan: 'Poser %d, %d de repos · %s – %s', leave: 'Jours à poser : %s', range: '%s – %s', sep: ', ', none: 'Aucun plan de congés intéressant pour le moment', yearNote: 'Le calendrier %d n’est pas encore publié ; les plans s’ajouteront tout seuls',
    heroPlan: 'Poser %d, %d de repos', rowLeave: 'Jours à poser', rowRest: 'Jours de repos d’affilée', rowGain: 'Repos en plus', rowGainV: '%d jours', gainNote: 'Posez %d jours, gagnez %d jours de repos', others: 'Autres plans', copy: 'Copier le plan',
    dfmt: '%d/%d', dfirst: '1', wd: ['dim.', 'lun.', 'mar.', 'mer.', 'jeu.', 'ven.', 'sam.']
  },
  'es': {
    plan: 'Pide %d, descansa %d · %s – %s', leave: 'Días a pedir: %s', range: '%s – %s', sep: ', ', none: 'Por ahora no hay un plan de puentes que compense', yearNote: 'El calendario de %d aún no se ha publicado; los planes se añadirán solos',
    heroPlan: 'Pide %d, descansa %d', rowLeave: 'Días a pedir', rowRest: 'Días libres seguidos', rowGain: 'Descanso extra', rowGainV: '%d días', gainNote: 'Pide %d días y ganas %d días de descanso', others: 'Otros planes', copy: 'Copiar plan',
    dfmt: '%d/%d', dfirst: '1', wd: ['dom', 'lun', 'mar', 'mié', 'jue', 'vie', 'sáb']
  }
};
// 问句里带了节日名，只看包含那个节日的方案（别名 → 放假表里的节日名）
var FILTERS = [['国庆', '国庆节'], ['國慶', '国庆节'], ['五一', '劳动节'], ['劳动', '劳动节'], ['勞動', '劳动节'], ['春节', '春节'], ['春節', '春节'], ['过年', '春节'], ['過年', '春节'],
               ['清明', '清明节'], ['端午', '端午节'], ['中秋', '中秋节'], ['元旦', '元旦']];

function T(ctx) { return I18N[ctx.language] || I18N['en']; }
function sub(str) { var a = Array.prototype.slice.call(arguments, 1), i = 0; return str.replace(/%[ds]/g, function () { return String(a[i++]); }); }
var DAY = 86400000;
function dayAt(L, n) { return L.dayStart + n * DAY + 43200000; }
function fdm(tx, L, withWd) { var a = tx.dfirst === '1' ? [L.day, L.month] : [L.month, L.day]; return sub(tx.dfmt, a[0], a[1]) + (withWd ? ' ' + tx.wd[L.weekday] : ''); }

function maxLeave(ctx) {
  var n = Math.floor(Number(ctx.settings.maxLeave));
  if (!(n >= 1)) return 5;
  return Math.min(n, 15);
}

// 这一年有没有放假数据：元旦一定放假，表里有 1 月 1 日就当整年都有
function covered(ctx, L, y) {
  var off = Math.round((Date.UTC(y, 0, 1) - Date.UTC(L.year, L.month - 1, L.day)) / DAY);
  return ctx.calendar.holiday(dayAt(L, off)) !== null;
}

function plans(ctx, L, filterName) {
  if (!covered(ctx, L, L.year)) return { list: [], nextYear: covered(ctx, L, L.year + 1) };
  var ey = L.year;
  while (ey < L.year + 3 && covered(ctx, L, ey + 1)) ey++;
  var end = Math.round((Date.UTC(ey, 11, 31) - Date.UTC(L.year, L.month - 1, L.day)) / DAY);
  var LO = -10, W = [], names = {};
  for (var i = LO; i <= end; i++) {
    var ms = dayAt(L, i);
    if (ctx.calendar.isWorkday(ms)) W.push(i);
    var h = ctx.calendar.holiday(ms);
    if (h && h.isOff) names[i] = h.name;
  }
  var cap = maxLeave(ctx), cands = [];
  for (var a = 1; a < W.length; a++) {
    if (W[a] < 1) continue;
    for (var k = 1; k <= cap && a + k < W.length; k++) {
      var s = W[a - 1] + 1, e = W[a + k] - 1;
      if (s < 1) continue;
      var hit = false;
      for (var d = s; d <= e; d++) if (names[d] && (!filterName || names[d].indexOf(filterName) >= 0)) { hit = true; break; }
      if (!hit) continue;
      cands.push({ k: k, s: s, e: e, len: e - s + 1, score: (e - s + 1) - 2 * k, a: a });
    }
  }
  cands.sort(function (x, y) { return y.score - x.score || x.k - y.k || x.s - y.s; });
  var picked = [];
  for (var c = 0; c < cands.length && picked.length < 3; c++) {
    var cd = cands[c], clash = false;
    for (var p = 0; p < picked.length; p++) {
      if (filterName ? (picked[p].s === cd.s && picked[p].e === cd.e) : (cd.s <= picked[p].e && picked[p].s <= cd.e)) { clash = true; break; }
    }
    if (!clash) picked.push(cd);
  }
  for (var q = 0; q < picked.length; q++) {
    var pk = picked[q], days = [];
    for (var m = 0; m < pk.k; m++) days.push(W[pk.a + m]);
    pk.leave = days;
  }
  return { list: picked, nextYear: covered(ctx, L, L.year + 1) };
}

// 把请假的日子按连续的天数合并成「9月28日 周一 ～ 9月30日 周三」
function leaveText(tx, L, days) {
  var parts = [], i = 0;
  while (i < days.length) {
    var j = i;
    while (j + 1 < days.length && days[j + 1] === days[j] + 1) j++;
    var s = ctx2(L, days[i]), e = ctx2(L, days[j]);
    parts.push(i === j ? fdm(tx, s, true) : sub(tx.range, fdm(tx, s, true), fdm(tx, e, true)));
    i = j + 1;
  }
  return parts.join(tx.sep);
}
var CTX = null;
function ctx2(L, off) { return CTX.local(dayAt(L, off)); }

function filterOf(query) {
  var q = String(query || '');
  for (var i = 0; i < FILTERS.length; i++) if (q.indexOf(FILTERS[i][0]) >= 0) return FILTERS[i][1];
  return '';
}

function answer(query, ctx) {
  CTX = ctx;
  var tx = T(ctx), L = ctx.local(ctx.now);
  var r = plans(ctx, L, filterOf(query));
  var rows = [];
  if (r.list.length === 0) rows.push({ title: tx.none, detail: '', copy: '', opens: true });
  for (var i = 0; i < r.list.length; i++) {
    var p = r.list[i], s = ctx.local(dayAt(L, p.s)), e = ctx.local(dayAt(L, p.e));
    var title = sub(tx.plan, p.k, p.len, fdm(tx, s, false), fdm(tx, e, false));
    rows.push({ title: title, detail: sub(tx.leave, leaveText(tx, L, p.leave)), copy: title + '，' + sub(tx.leave, leaveText(tx, L, p.leave)), opens: true });
  }
  if (!r.nextYear && rows.length < 3) rows.push({ title: sub(tx.yearNote, L.year + 1), detail: '', copy: '', opens: true });
  return rows;
}

function render(values, ctx) {
  CTX = ctx;
  var tx = T(ctx), L = ctx.local(ctx.now), blocks = [];
  var r = plans(ctx, L, '');
  if (r.list.length === 0) {
    blocks.push({ type: 'hero', text: '—', caption: tx.none, tone: 'muted' });
  } else {
    var p = r.list[0], s = ctx.local(dayAt(L, p.s)), e = ctx.local(dayAt(L, p.e));
    blocks.push({ type: 'hero', text: sub(tx.heroPlan, p.k, p.len), caption: sub(tx.range, fdm(tx, s, true), fdm(tx, e, true)), tone: 'accent' });
    blocks.push({ type: 'note', text: sub(tx.gainNote, p.k, p.len - p.k), tone: 'accent' });
    blocks.push({ type: 'row', label: tx.rowLeave, text: leaveText(tx, L, p.leave) });
    blocks.push({ type: 'row', label: tx.rowRest, text: sub(tx.range, fdm(tx, s, true), fdm(tx, e, true)) });
    blocks.push({ type: 'row', label: tx.rowGain, text: sub(tx.rowGainV, p.len - p.k) });
    if (r.list.length > 1) {
      var items = [];
      for (var i = 1; i < r.list.length; i++) {
        var q = r.list[i];
        items.push(sub(tx.plan, q.k, q.len, fdm(tx, ctx.local(dayAt(L, q.s)), false), fdm(tx, ctx.local(dayAt(L, q.e)), false)));
      }
      blocks.push({ type: 'divider' });
      blocks.push({ type: 'note', text: tx.others });
      blocks.push({ type: 'list', items: items });
    }
    if (!r.nextYear) blocks.push({ type: 'note', text: sub(tx.yearNote, L.year + 1) });
    blocks.push({ type: 'button', action: 'copy', text: tx.copy, payload: sub(tx.plan, p.k, p.len, fdm(tx, s, false), fdm(tx, e, false)) + '，' + sub(tx.leave, leaveText(tx, L, p.leave)) });
    return { title: '', blocks: blocks };
  }
  if (!r.nextYear) blocks.push({ type: 'note', text: sub(tx.yearNote, L.year + 1) });
  return { title: '', blocks: blocks };
}
