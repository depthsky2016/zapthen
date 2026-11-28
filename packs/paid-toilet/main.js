// 带薪如厕 · 工具包 paid-toilet 1.0.0
// 点「开始」计时，点「结束」算这一趟按你的时薪赚了多少；今天几次、本月几次、本月累计。金额块都标 sensitive，分享图只露时长和换算。
// 用到的能力：workProfile（时薪取自共用的工作档案）、store（计时起点、今天和本月的累计）。时间一律取 ctx.now。
// store 的键：t0 计时起点(ms) · d 今天「日|次数|秒」 · m 本月「月|次数|秒|金额」 · last 上一趟「秒|金额|ms」 · f 上一趟忘了结束

var I18N = {
  'zh-Hans': {
    need: '先填月薪，才能算每趟赚多少', openSettings: '去填月薪', noTrip: '今天还没开始', lastTrip: '上一趟', running: '带薪中', start: '开始', stop: '结束',
    rowToday: '今天', rowMonth: '本月', rowMonthAmt: '本月累计', rowThis: '这趟赚了', rowSoFar: '这趟已赚', ms: '%d 分 %s 秒', hm: '%d 小时 %d 分', times: '%d 次 · %s',
    worth: '这趟赚的，够买%s', lessThan: '这趟赚的，还买不起一颗糖', forgot: '上一趟忘了点结束，超过 30 分钟，没有计入',
    titleIdle: '带薪如厕：今天 %d 次', titleRun: '带薪中 %s', detailIdle: '本月 %d 次 · 累计 %s · 回车打开开始计时', detailRun: '这趟已赚 %s · 回车打开结束计时', copy: '复制这趟成绩', copyText: '带薪如厕 %s，本月第 %d 次'
  },
  'zh-Hant': {
    need: '先填月薪，才能算每趟賺多少', openSettings: '去填月薪', noTrip: '今天還沒開始', lastTrip: '上一趟', running: '帶薪中', start: '開始', stop: '結束',
    rowToday: '今天', rowMonth: '本月', rowMonthAmt: '本月累計', rowThis: '這趟賺了', rowSoFar: '這趟已賺', ms: '%d 分 %s 秒', hm: '%d 小時 %d 分', times: '%d 次 · %s',
    worth: '這趟賺的，夠買%s', lessThan: '這趟賺的，還買不起一顆糖', forgot: '上一趟忘了按結束，超過 30 分鐘，沒有計入',
    titleIdle: '帶薪如廁：今天 %d 次', titleRun: '帶薪中 %s', detailIdle: '本月 %d 次 · 累計 %s · 按 Enter 開始計時', detailRun: '這趟已賺 %s · 按 Enter 結束計時', copy: '複製這趟成績', copyText: '帶薪如廁 %s，本月第 %d 次'
  },
  'en': {
    need: 'Enter your salary to see what each break earns', openSettings: 'Enter salary', noTrip: 'Not started today', lastTrip: 'Last break', running: 'On the clock', start: 'Start', stop: 'Stop',
    rowToday: 'Today', rowMonth: 'This month', rowMonthAmt: 'Earned this month', rowThis: 'This break paid', rowSoFar: 'So far', ms: '%d min %s s', hm: '%d h %d min', times: '%d× · %s',
    worth: 'That break paid for %s', lessThan: 'That break didn’t quite pay for a candy', forgot: 'The last timer ran over 30 minutes, so it wasn’t counted',
    titleIdle: 'Paid break: %d today', titleRun: 'On the clock %s', detailIdle: '%d this month · earned %s · press Return to start', detailRun: 'Earned so far %s · press Return to stop', copy: 'Copy this result', copyText: 'Paid break %s, number %d this month'
  },
  'ja': {
    need: '月給を入力すると、1回でいくら稼ぐか分かります', openSettings: '月給を入力', noTrip: '今日はまだです', lastTrip: '前回', running: '勤務時間中', start: '開始', stop: '終了',
    rowToday: '今日', rowMonth: '今月', rowMonthAmt: '今月の累計', rowThis: '今回の稼ぎ', rowSoFar: '今回ここまで', ms: '%d 分 %s 秒', hm: '%d 時間 %d 分', times: '%d 回 · %s',
    worth: '今回の分で %s が買えます', lessThan: '今回の分では飴ひとつ買えませんでした', forgot: '前回は終了を押し忘れて 30 分を超えたので、記録しませんでした',
    titleIdle: '休憩タイマー：今日 %d 回', titleRun: '計測中 %s', detailIdle: '今月 %d 回 · 累計 %s · Return で開始', detailRun: 'ここまで %s · Return で終了', copy: '今回の結果をコピー', copyText: '休憩 %s、今月 %d 回目'
  },
  'ko': {
    need: '월급을 입력하면 한 번에 얼마 버는지 알 수 있어요', openSettings: '월급 입력', noTrip: '오늘은 아직이에요', lastTrip: '지난번', running: '근무 중', start: '시작', stop: '종료',
    rowToday: '오늘', rowMonth: '이번 달', rowMonthAmt: '이번 달 누적', rowThis: '이번에 번 돈', rowSoFar: '지금까지', ms: '%d분 %s초', hm: '%d시간 %d분', times: '%d회 · %s',
    worth: '이번에 번 돈으로 %s 살 수 있어요', lessThan: '이번에 번 돈으론 사탕 하나도 못 사요', forgot: '지난번은 종료를 안 눌러 30분이 넘어서 기록하지 않았어요',
    titleIdle: '유급 휴식: 오늘 %d회', titleRun: '측정 중 %s', detailIdle: '이번 달 %d회 · 누적 %s · Return으로 시작', detailRun: '지금까지 %s · Return으로 종료', copy: '이번 결과 복사', copyText: '유급 휴식 %s, 이번 달 %d번째'
  },
  'de': {
    need: 'Gehalt eingeben, um zu sehen, was jede Pause bringt', openSettings: 'Gehalt eingeben', noTrip: 'Heute noch nicht gestartet', lastTrip: 'Letzte Pause', running: 'Läuft', start: 'Start', stop: 'Stopp',
    rowToday: 'Heute', rowMonth: 'Diesen Monat', rowMonthAmt: 'Diesen Monat verdient', rowThis: 'Diese Pause brachte', rowSoFar: 'Bisher', ms: '%d Min. %s Sek.', hm: '%d Std. %d Min.', times: '%d× · %s',
    worth: 'Diese Pause reicht für %s', lessThan: 'Diese Pause reicht nicht mal für ein Bonbon', forgot: 'Der letzte Timer lief über 30 Minuten und wurde nicht gezählt',
    titleIdle: 'Bezahlte Pause: heute %d Mal', titleRun: 'Läuft %s', detailIdle: '%d Mal diesen Monat · verdient %s · Return zum Starten', detailRun: 'Bisher %s · Return zum Stoppen', copy: 'Ergebnis kopieren', copyText: 'Bezahlte Pause %s, Nr. %d diesen Monat'
  },
  'fr': {
    need: 'Saisissez votre salaire pour voir ce que rapporte chaque pause', openSettings: 'Saisir le salaire', noTrip: 'Pas encore commencé aujourd’hui', lastTrip: 'Dernière pause', running: 'En cours', start: 'Démarrer', stop: 'Arrêter',
    rowToday: 'Aujourd’hui', rowMonth: 'Ce mois-ci', rowMonthAmt: 'Gagné ce mois-ci', rowThis: 'Cette pause a rapporté', rowSoFar: 'Jusqu’ici', ms: '%d min %s s', hm: '%d h %d min', times: '%d× · %s',
    worth: 'Cette pause paie %s', lessThan: 'Cette pause ne paie même pas un bonbon', forgot: 'Le dernier minuteur a dépassé 30 minutes ; il n’est pas compté',
    titleIdle: 'Pause payée : %d aujourd’hui', titleRun: 'En cours %s', detailIdle: '%d ce mois-ci · gagné %s · Entrée pour démarrer', detailRun: 'Jusqu’ici %s · Entrée pour arrêter', copy: 'Copier ce résultat', copyText: 'Pause payée %s, n° %d ce mois-ci'
  },
  'es': {
    need: 'Pon tu sueldo para ver cuánto da cada pausa', openSettings: 'Poner el sueldo', noTrip: 'Hoy aún no has empezado', lastTrip: 'Última pausa', running: 'En marcha', start: 'Empezar', stop: 'Parar',
    rowToday: 'Hoy', rowMonth: 'Este mes', rowMonthAmt: 'Ganado este mes', rowThis: 'Esta pausa dio', rowSoFar: 'Hasta ahora', ms: '%d min %s s', hm: '%d h %d min', times: '%d× · %s',
    worth: 'Esta pausa da para %s', lessThan: 'Esta pausa no da ni para un caramelo', forgot: 'El último cronómetro pasó de 30 minutos y no se contó',
    titleIdle: 'Pausa pagada: %d hoy', titleRun: 'En marcha %s', detailIdle: '%d este mes · ganado %s · Intro para empezar', detailRun: 'Hasta ahora %s · Intro para parar', copy: 'Copiar resultado', copyText: 'Pausa pagada %s, n.º %d este mes'
  }
};
// 换算参照：[价格, 中文单数, 中文复数, 英文单数, 英文复数]，升序；不写品牌
var CONV = [
  [1, '一颗糖', '%d 颗糖', 'a candy', '%d candies'],
  [3, '一瓶水', '%d 瓶水', 'a bottle of water', '%d bottles of water'],
  [6, '一个包子', '%d 个包子', 'a steamed bun', '%d steamed buns'],
  [12, '一份早餐', '%d 份早餐', 'a breakfast', '%d breakfasts'],
  [18, '一杯奶茶', '%d 杯奶茶', 'a bubble tea', '%d bubble teas'],
  [25, '一杯咖啡', '%d 杯咖啡', 'a coffee', '%d coffees'],
  [35, '一份工作餐', '%d 份工作餐', 'a work lunch', '%d work lunches'],
  [50, '一张电影票', '%d 张电影票', 'a movie ticket', '%d movie tickets']
];
var MAX_SEC = 1800;

function T(ctx) { return I18N[ctx.language] || I18N['en']; }
function sub(str) { var a = Array.prototype.slice.call(arguments, 1), i = 0; return str.replace(/%[ds]/g, function () { return String(a[i++]); }); }
function two(n) { return n < 10 ? '0' + n : String(n); }
function group(s) { return s.replace(/\B(?=(\d{3})+(?!\d))/g, ','); }
function money(cur, v, d) { var a = Math.abs(v).toFixed(d), p = a.split('.'); return (v < 0 ? '-' : '') + cur + group(p[0]) + (p[1] !== undefined ? '.' + p[1] : ''); }
function isZh(ctx) { return ctx.language === 'zh-Hans' || ctx.language === 'zh-Hant'; }

function hourlyOf(ctx) {
  var p = ctx.workProfile.get();
  if (!p) return null;
  var paid = (p.endMinute - p.startMinute) * 60 - (p.lunchStart === null ? 0 : (p.lunchEnd - p.lunchStart) * 60);
  if (!(paid > 0)) return null;
  var daily = p.monthlySalary > 0 ? p.monthlySalary / p.workdaysPerMonth : p.hourlyWage * paid / 3600;
  return { cur: p.currency, perSec: daily / paid };
}
function dayKey(L) { return String(L.year * 10000 + L.month * 100 + L.day); }
function monthKey(L) { return String(L.year * 100 + L.month); }
function num(s, d) { var n = parseFloat(s); return isFinite(n) ? n : d; }

function durText(tx, sec) {
  sec = Math.max(0, Math.floor(sec));
  if (sec >= 3600) return sub(tx.hm, Math.floor(sec / 3600), Math.floor(sec % 3600 / 60));
  return sub(tx.ms, Math.floor(sec / 60), two(sec % 60));
}
function clock(sec) { sec = Math.max(0, Math.floor(sec)); return two(Math.floor(sec / 60)) + ':' + two(sec % 60); }

function readAgg(ctx, L) {
  var d = (ctx.store.get('d') || '').split('|'), m = (ctx.store.get('m') || '').split('|'), l = (ctx.store.get('last') || '').split('|');
  var today = d[0] === dayKey(L) ? { n: num(d[1], 0), sec: num(d[2], 0) } : { n: 0, sec: 0 };
  var month = m[0] === monthKey(L) ? { n: num(m[1], 0), sec: num(m[2], 0), amt: num(m[3], 0) } : { n: 0, sec: 0, amt: 0 };
  var last = l.length === 3 && ctx.local(num(l[2], 0)).dayStart === L.dayStart ? { sec: num(l[0], 0), amt: num(l[1], 0) } : null;
  return { today: today, month: month, last: last };
}

function convText(tx, ctx, amt) {
  var best = null;
  for (var i = 0; i < CONV.length; i++) if (CONV[i][0] <= amt) best = CONV[i];
  if (!best) return tx.lessThan;
  var n = Math.floor(amt / best[0]);
  var name = isZh(ctx) ? (n >= 2 ? sub(best[2], n) : best[1]) : (n >= 2 ? sub(best[4], n) : best[3]);
  return sub(tx.worth, name);
}

// 计时起点：超过 30 分钟的当作忘了结束，清掉，不计入
function runningStart(ctx) {
  var t0 = ctx.store.get('t0');
  if (t0 === null) return null;
  var v = num(t0, 0);
  if (!(v > 0) || ctx.now - v > MAX_SEC * 1000 || ctx.now < v) { ctx.store.remove('t0'); ctx.store.set('f', '1'); return null; }
  return v;
}

function answer(query, ctx) {
  var tx = T(ctx), h = hourlyOf(ctx);
  if (!h) return [{ title: tx.need, detail: '', copy: '', opens: true }];
  var L = ctx.local(ctx.now), t0 = runningStart(ctx), g = readAgg(ctx, L);
  if (t0 !== null) {
    var sec = (ctx.now - t0) / 1000;
    return [{ title: sub(tx.titleRun, clock(sec)), detail: sub(tx.detailRun, money(h.cur, sec * h.perSec, 2)), copy: '', opens: true }];
  }
  return [{ title: sub(tx.titleIdle, g.today.n), detail: sub(tx.detailIdle, g.month.n, money(h.cur, g.month.amt, 2)), copy: '', opens: true }];
}

function render(values, ctx) {
  var tx = T(ctx), h = hourlyOf(ctx);
  if (!h) {
    return { title: '', blocks: [
      { type: 'note', text: tx.need },
      { type: 'button', action: 'open-settings', text: tx.openSettings }
    ] };
  }
  var L = ctx.local(ctx.now), t0 = runningStart(ctx), g = readAgg(ctx, L), blocks = [];
  if (t0 !== null) {
    var sec = (ctx.now - t0) / 1000, amt = sec * h.perSec;
    blocks.push({ type: 'hero', text: clock(sec), caption: tx.running, tone: 'positive' });
    blocks.push({ type: 'note', text: amt >= 1 ? convText(tx, ctx, amt) : tx.lessThan, tone: 'accent' });
    blocks.push({ type: 'row', label: tx.rowSoFar, text: money(h.cur, amt, 2), sensitive: true });
    blocks.push({ type: 'row', label: tx.rowToday, text: sub(tx.times, g.today.n, durText(tx, g.today.sec)) });
    blocks.push({ type: 'button', text: tx.stop, name: 'stop' });
    return { title: '', blocks: blocks };
  }
  if (g.last) {
    blocks.push({ type: 'hero', text: durText(tx, g.last.sec), caption: tx.lastTrip, tone: 'accent' });
    blocks.push({ type: 'note', text: convText(tx, ctx, g.last.amt), tone: 'accent' });
    blocks.push({ type: 'row', label: tx.rowThis, text: money(h.cur, g.last.amt, 2), sensitive: true });
  } else {
    blocks.push({ type: 'hero', text: '00:00', caption: tx.noTrip, tone: 'muted' });
  }
  blocks.push({ type: 'row', label: tx.rowToday, text: sub(tx.times, g.today.n, durText(tx, g.today.sec)) });
  blocks.push({ type: 'row', label: tx.rowMonth, text: sub(tx.times, g.month.n, durText(tx, g.month.sec)) });
  blocks.push({ type: 'row', label: tx.rowMonthAmt, text: money(h.cur, g.month.amt, 2), sensitive: true });
  if (ctx.store.get('f') === '1') blocks.push({ type: 'note', text: tx.forgot });
  blocks.push({ type: 'button', text: tx.start, name: 'start' });
  if (g.last) blocks.push({ type: 'button', action: 'copy', text: tx.copy, payload: sub(tx.copyText, durText(tx, g.last.sec), g.month.n) });
  return { title: '', blocks: blocks };
}

function action(name, values, ctx) {
  var h = hourlyOf(ctx);
  if (!h) return null;
  var L = ctx.local(ctx.now);
  if (name === 'start') {
    if (runningStart(ctx) === null) { ctx.store.set('t0', String(ctx.now)); ctx.store.remove('f'); }
  } else if (name === 'stop') {
    var t0 = runningStart(ctx);
    if (t0 !== null) {
      var sec = Math.max(1, Math.round((ctx.now - t0) / 1000)), amt = sec * h.perSec, g = readAgg(ctx, L);
      ctx.store.set('d', dayKey(L) + '|' + (g.today.n + 1) + '|' + (g.today.sec + sec));
      ctx.store.set('m', monthKey(L) + '|' + (g.month.n + 1) + '|' + (g.month.sec + sec) + '|' + (g.month.amt + amt));
      ctx.store.set('last', sec + '|' + amt + '|' + ctx.now);
      ctx.store.remove('t0');
      ctx.store.remove('f');
    }
  }
  return render(values, ctx);
}
