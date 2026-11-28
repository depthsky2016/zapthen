// 上班赚钱计时器 · 工具包 salary-ticker 1.0.1
// 纯函数：answer(query, ctx) 面板一行、render(values, ctx) 实时卡 / 窗口、readout(values, ctx) 菜单读数。
// 用到的能力：calendar（哪天上班）、workProfile（共用的工作档案：月薪、上下班、午休）。时间一律取 ctx.now，不碰 Date.now()。

var I18N = {
  'zh-Hans': {
    earned: '今天已赚', perSec: '每秒赚', toOff: '距下班', toStart: '距上班', lunchNow: '午休中', offDone: '已下班', progress: '今日工时', month: '本月累计',
    hourly: '时薪', fullDay: '今日满勤可得', copy: '复制今天已赚', openSettings: '去填月薪', rest: '今天休息', restFree: '赚的是自由', restLine: '今天休息，赚的是自由',
    needTitle: '先填月薪，才能算今天赚了多少', needDetail: '在设置里填一次，只留在这台 Mac 上', needNote: '填好月薪（或时薪）后，这里每秒都会跳一次。',
    rowDetail: '每秒 %s · %s %s', soon: '再过 %d 分钟，%s就赚回来了', done: '今天赚到的，够买 %s', readout: '今日已赚', hourlyTitle: '时薪', perHour: '/ 小时',
    items: [['一杯奶茶', '%d 杯奶茶'], ['一份外卖', '%d 份外卖'], ['一张电影票', '%d 张电影票'], ['一个月视频会员', '%d 个月视频会员'], ['一件 T 恤', '%d 件 T 恤']]
  },
  'zh-Hant': {
    earned: '今天已賺', perSec: '每秒賺', toOff: '距下班', toStart: '距上班', lunchNow: '午休中', offDone: '已下班', progress: '今日工時', month: '本月累計',
    hourly: '時薪', fullDay: '今日滿勤可得', copy: '複製今天已賺', openSettings: '去填月薪', rest: '今天休息', restFree: '賺的是自由', restLine: '今天休息，賺的是自由',
    needTitle: '先填月薪，才能算今天賺了多少', needDetail: '在設定裡填一次，只留在這台 Mac 上', needNote: '填好月薪（或時薪）後，這裡每秒都會跳一次。',
    rowDetail: '每秒 %s · %s %s', soon: '再過 %d 分鐘，%s就賺回來了', done: '今天賺到的，夠買 %s', readout: '今日已賺', hourlyTitle: '時薪', perHour: '/ 小時',
    items: [['一杯珍奶', '%d 杯珍奶'], ['一份外送', '%d 份外送'], ['一張電影票', '%d 張電影票'], ['一個月影音會員', '%d 個月影音會員'], ['一件 T 恤', '%d 件 T 恤']]
  },
  'en': {
    earned: 'Earned today', perSec: 'Per second', toOff: 'Until off work', toStart: 'Until work starts', lunchNow: 'Lunch break', offDone: 'Off work', progress: 'Workday progress', month: 'This month',
    hourly: 'Hourly rate', fullDay: 'Full day pays', copy: 'Copy today’s earnings', openSettings: 'Enter salary', rest: 'Day off', restFree: 'You’re earning freedom', restLine: 'Day off — today you earn freedom',
    needTitle: 'Enter your salary to see today’s earnings', needDetail: 'Fill it in once in Settings; it stays on this Mac', needNote: 'Once you enter a monthly salary (or hourly rate), this ticks every second.',
    rowDetail: '%s per second · %s %s', soon: 'In %d min you’ll have earned back %s', done: 'Today’s pay covers %s', readout: 'Earned today', hourlyTitle: 'Hourly rate', perHour: '/ hour',
    items: [['a bubble tea', '%d bubble teas'], ['a takeout meal', '%d takeout meals'], ['a movie ticket', '%d movie tickets'], ['a month of video streaming', '%d months of video streaming'], ['a T-shirt', '%d T-shirts']]
  },
  'ja': {
    earned: '今日の稼ぎ', perSec: '1秒あたり', toOff: '退勤まで', toStart: '始業まで', lunchNow: '昼休み中', offDone: '退勤済み', progress: '今日の勤務', month: '今月の累計',
    hourly: '時給', fullDay: '満勤の日給', copy: '今日の稼ぎをコピー', openSettings: '月給を入力', rest: '今日は休み', restFree: '稼ぐのは自由', restLine: '今日は休み。稼ぐのは自由',
    needTitle: '月給を入力すると今日の稼ぎが見えます', needDetail: '設定で一度入力。この Mac の中だけに保存されます', needNote: '月給（または時給）を入力すると、ここが毎秒動きます。',
    rowDetail: '1秒 %s · %s %s', soon: 'あと %d 分で、%sの分を稼ぎ終えます', done: '今日の稼ぎで %s 買えます', readout: '今日の稼ぎ', hourlyTitle: '時給', perHour: '/ 時間',
    items: [['タピオカ1杯', 'タピオカ%d杯'], ['出前1食', '出前%d食'], ['映画チケット1枚', '映画チケット%d枚'], ['動画配信1か月', '動画配信%dか月'], ['Tシャツ1枚', 'Tシャツ%d枚']]
  },
  'ko': {
    earned: '오늘 번 돈', perSec: '초당', toOff: '퇴근까지', toStart: '출근까지', lunchNow: '점심시간', offDone: '퇴근함', progress: '오늘 근무', month: '이번 달 누적',
    hourly: '시급', fullDay: '만근 일급', copy: '오늘 번 돈 복사', openSettings: '월급 입력', rest: '오늘은 휴일', restFree: '버는 건 자유', restLine: '오늘은 휴일, 버는 건 자유',
    needTitle: '월급을 입력하면 오늘 번 돈이 보여요', needDetail: '설정에서 한 번만 입력하세요. 이 Mac에만 저장돼요', needNote: '월급(또는 시급)을 입력하면 여기가 매초 올라가요.',
    rowDetail: '초당 %s · %s %s', soon: '%d분 뒤면 %s 값을 다 벌어요', done: '오늘 번 돈으로 %s 살 수 있어요', readout: '오늘 번 돈', hourlyTitle: '시급', perHour: '/ 시간',
    items: [['버블티 한 잔', '버블티 %d잔'], ['배달 음식 한 끼', '배달 음식 %d끼'], ['영화표 한 장', '영화표 %d장'], ['영상 구독 한 달', '영상 구독 %d달'], ['티셔츠 한 벌', '티셔츠 %d벌']]
  },
  'de': {
    earned: 'Heute verdient', perSec: 'Pro Sekunde', toOff: 'Bis Feierabend', toStart: 'Bis Arbeitsbeginn', lunchNow: 'Mittagspause', offDone: 'Feierabend', progress: 'Arbeitstag', month: 'Dieser Monat',
    hourly: 'Stundenlohn', fullDay: 'Voller Tag', copy: 'Heutigen Verdienst kopieren', openSettings: 'Gehalt eingeben', rest: 'Freier Tag', restFree: 'Du verdienst Freiheit', restLine: 'Freier Tag – heute verdienst du Freiheit',
    needTitle: 'Gehalt eingeben, um den heutigen Verdienst zu sehen', needDetail: 'Einmal in den Einstellungen eintragen; bleibt auf diesem Mac', needNote: 'Sobald du ein Monatsgehalt (oder einen Stundenlohn) einträgst, tickt es hier jede Sekunde.',
    rowDetail: '%s pro Sekunde · %s %s', soon: 'In %d Min. hast du %s verdient', done: 'Der heutige Lohn reicht für %s', readout: 'Heute verdient', hourlyTitle: 'Stundenlohn', perHour: '/ Std.',
    items: [['einen Bubble Tea', '%d Bubble Teas'], ['ein Essen zum Mitnehmen', '%d Essen zum Mitnehmen'], ['ein Kinoticket', '%d Kinotickets'], ['einen Monat Streaming', '%d Monate Streaming'], ['ein T-Shirt', '%d T-Shirts']]
  },
  'fr': {
    earned: 'Gagné aujourd’hui', perSec: 'Par seconde', toOff: 'Avant la sortie', toStart: 'Avant la reprise', lunchNow: 'Pause déjeuner', offDone: 'Journée finie', progress: 'Journée de travail', month: 'Ce mois-ci',
    hourly: 'Taux horaire', fullDay: 'Journée complète', copy: 'Copier le gain du jour', openSettings: 'Saisir le salaire', rest: 'Jour de repos', restFree: 'Vous gagnez la liberté', restLine: 'Jour de repos : aujourd’hui, vous gagnez la liberté',
    needTitle: 'Saisissez votre salaire pour voir le gain du jour', needDetail: 'À renseigner une fois dans les réglages ; reste sur ce Mac', needNote: 'Dès que vous saisissez un salaire mensuel (ou horaire), ça défile chaque seconde ici.',
    rowDetail: '%s par seconde · %s %s', soon: 'Dans %d min, vous aurez gagné %s', done: 'Le gain du jour couvre %s', readout: 'Gagné aujourd’hui', hourlyTitle: 'Taux horaire', perHour: '/ h',
    items: [['un bubble tea', '%d bubble teas'], ['un repas livré', '%d repas livrés'], ['une place de cinéma', '%d places de cinéma'], ['un mois de vidéo en ligne', '%d mois de vidéo en ligne'], ['un T-shirt', '%d T-shirts']]
  },
  'es': {
    earned: 'Ganado hoy', perSec: 'Por segundo', toOff: 'Hasta la salida', toStart: 'Hasta la entrada', lunchNow: 'Hora de comer', offDone: 'Jornada terminada', progress: 'Jornada', month: 'Este mes',
    hourly: 'Tarifa por hora', fullDay: 'Jornada completa', copy: 'Copiar lo ganado hoy', openSettings: 'Poner el sueldo', rest: 'Día libre', restFree: 'Hoy ganas libertad', restLine: 'Día libre: hoy ganas libertad',
    needTitle: 'Pon tu sueldo para ver lo ganado hoy', needDetail: 'Se rellena una vez en Ajustes y se queda en este Mac', needNote: 'Cuando pongas un sueldo mensual (o por hora), aquí avanzará cada segundo.',
    rowDetail: '%s por segundo · %s %s', soon: 'En %d min habrás ganado %s', done: 'Lo de hoy da para %s', readout: 'Ganado hoy', hourlyTitle: 'Tarifa por hora', perHour: '/ h',
    items: [['un té de burbujas', '%d tés de burbujas'], ['una comida a domicilio', '%d comidas a domicilio'], ['una entrada de cine', '%d entradas de cine'], ['un mes de vídeo en streaming', '%d meses de vídeo en streaming'], ['una camiseta', '%d camisetas']]
  }
};
// 趣味换算：价格（单位同薪资币种）；顺序与 I18N[*].items 一一对应
var PRICES = [18, 30, 50, 25, 99];
// 从小到大的取法用的顺序（价格升序对应的 items 下标）
var ORDER = [0, 3, 1, 2, 4];

function T(ctx) { return I18N[ctx.language] || I18N['en']; }
function group(s) { return s.replace(/\B(?=(\d{3})+(?!\d))/g, ','); }
function money(cur, v, d) {
  var neg = v < 0 ? '-' : '', a = Math.abs(v).toFixed(d), p = a.split('.');
  return neg + cur + group(p[0]) + (p[1] !== undefined ? '.' + p[1] : '');
}
function two(n) { return n < 10 ? '0' + n : String(n); }
function hms(sec) {
  sec = Math.max(0, Math.floor(sec));
  return two(Math.floor(sec / 3600)) + ':' + two(Math.floor(sec % 3600 / 60)) + ':' + two(sec % 60);
}
function sub(str) { var a = Array.prototype.slice.call(arguments, 1), i = 0; return str.replace(/%[ds]/g, function () { return String(a[i++]); }); }

function calc(ctx) {
  // 月薪、上下班、午休都来自宿主共用的「工作档案」（用户只填一次）；月薪 / 时薪都没填时拿到 null
  var p = ctx.workProfile.get();
  if (!p) return { missing: true };
  var cur = p.currency, monthly = p.monthlySalary, hourlyIn = p.hourlyWage, days = p.workdaysPerMonth;
  var start = p.startMinute, end = p.endMinute;
  var lunch = p.lunchStart === null ? null : [p.lunchStart * 60, p.lunchEnd * 60];
  var a = start * 60, b = end * 60;
  var paidFull = (b - a) - (lunch ? lunch[1] - lunch[0] : 0);
  if (!(paidFull > 0)) return { missing: true };
  var daily = monthly > 0 ? monthly / days : hourlyIn * paidFull / 3600;
  var hourlyRate = monthly > 0 ? daily / (paidFull / 3600) : hourlyIn;
  var perSec = daily / paidFull;

  var L = ctx.local(ctx.now);
  var frac = ((ctx.now % 1000) + 1000) % 1000 / 1000;
  var nowSec = L.hour * 3600 + L.minute * 60 + L.second + frac;
  var workday = ctx.calendar.isWorkday(ctx.now);
  var t = Math.min(Math.max(nowSec, a), b);
  var paid = (t - a) - (lunch ? Math.max(0, Math.min(t, lunch[1]) - lunch[0]) : 0);
  var earned = workday ? paid * perSec : 0;
  var status = 'working';
  if (nowSec < a) status = 'before';
  else if (nowSec >= b) status = 'after';
  else if (lunch && nowSec >= lunch[0] && nowSec < lunch[1]) status = 'lunch';

  // 本月累计：本月 1 号到昨天按上班日整日算，加上今天已赚（只数到今天，不含以后）
  var month = 0;
  for (var d = 1; d < L.day; d++) {
    var ms = L.dayStart + (d - L.day) * 86400000 + 43200000;
    if (ctx.calendar.isWorkday(ms)) month += daily;
  }
  month += earned;
  return { cur: cur, daily: daily, hourly: hourlyRate, perSec: perSec, earned: earned, status: status, workday: workday, nowSec: nowSec,
           a: a, b: b, lunch: lunch, paidFull: paidFull, paid: paid, month: month };
}

function funLine(c, ctx) {
  var tx = T(ctx);
  // 先找「再过多久就赚回来」：价格从小到大，挑第一个今天还没赚回、但今天赚得回的
  if (c.status !== 'after') {
    for (var k = 0; k < ORDER.length; k++) {
      var idx = ORDER[k], price = PRICES[idx];
      if (price <= c.earned || price > c.daily) continue;
      var needPaid = (price - c.earned) / c.perSec;
      // 已挣的工资时间 + 还要挣的，折算成当天的第几秒（午休不计工资）
      var abs = wallForAbs(c.paid + needPaid, c.a, c.b, c.lunch);
      if (abs === null) continue;
      return sub(tx.soon, Math.max(1, Math.ceil((abs - c.nowSec) / 60)), tx.items[idx][0]);
    }
  }
  // 都已经赚回了（或下班了）：说今天赚到的够买几件最贵的那种
  for (var i = ORDER.length - 1; i >= 0; i--) {
    if (c.earned >= PRICES[ORDER[i]]) return sub(tx.done, sub(tx.items[ORDER[i]][1], Math.floor(c.earned / PRICES[ORDER[i]])));
  }
  return '';
}
// 工资时间累计到 paidTotal 秒时的绝对时刻（当天的第几秒）
function wallForAbs(paidTotal, a, b, lunch) {
  var segs = lunch ? [[a, lunch[0]], [lunch[1], b]] : [[a, b]], left = paidTotal;
  for (var i = 0; i < segs.length; i++) {
    var len = segs[i][1] - segs[i][0];
    if (left <= len) return segs[i][0] + left;
    left -= len;
  }
  return null;
}

function offLabel(c, tx) {
  if (c.status === 'before') return [tx.toStart, hms(c.a - c.nowSec)];
  if (c.status === 'after') return [tx.toOff, tx.offDone];
  if (c.status === 'lunch') return [tx.toOff, tx.lunchNow];
  return [tx.toOff, hms(c.b - c.nowSec)];
}

function render(values, ctx) {
  var tx = T(ctx), c = calc(ctx);
  if (c.missing) {
    return { title: '', blocks: [
      { type: 'note', text: tx.needNote },
      { type: 'button', action: 'open-settings', text: tx.openSettings }
    ] };
  }
  var blocks = [];
  if (!c.workday) {
    blocks.push({ type: 'hero', text: tx.rest, caption: tx.restFree, tone: 'accent' });
  } else {
    blocks.push({ type: 'hero', text: money(c.cur, c.earned, 4), caption: tx.earned, tone: c.status === 'after' ? 'neutral' : 'positive', sensitive: true });
    var f = funLine(c, ctx);
    if (f) blocks.push({ type: 'note', text: f, tone: 'accent' });      // 趣味换算：紧跟大数字，要被看见（也是分享图上唯一一直露出来的数字以外的话）
    blocks.push({ type: 'row', label: tx.perSec, text: money(c.cur, c.perSec, 4), sensitive: true });
    var ol = offLabel(c, tx);
    blocks.push({ type: 'row', label: ol[0], text: ol[1] });
    blocks.push({ type: 'progress', label: tx.progress, value: c.paid / c.paidFull, tone: 'accent' });
    blocks.push({ type: 'divider' });
  }
  blocks.push({ type: 'row', label: tx.month, text: money(c.cur, c.month, 2), sensitive: true });
  blocks.push({ type: 'row', label: tx.hourly, text: money(c.cur, c.hourly, 2) + ' ' + tx.perHour, sensitive: true });
  blocks.push({ type: 'row', label: tx.fullDay, text: money(c.cur, c.daily, 2), sensitive: true });
  if (c.workday) {
    blocks.push({ type: 'button', action: 'copy', text: tx.copy, payload: money(c.cur, c.earned, 2) });
  }
  return { title: '', blocks: blocks };
}

function answer(query, ctx) {
  var tx = T(ctx), c = calc(ctx);
  if (c.missing) return [{ title: tx.needTitle, detail: tx.needDetail, copy: '', opens: true }];
  var q = String(query || '').toLowerCase();
  if (!c.workday) return [{ title: tx.restLine, detail: sub('%s %s %s', tx.hourly, money(c.cur, c.hourly, 2), tx.perHour), copy: '', opens: true }];
  if (q.indexOf('时薪') >= 0 || q.indexOf('時薪') >= 0 || q.indexOf('hourly') >= 0) {
    return [{ title: tx.hourlyTitle + ' ' + money(c.cur, c.hourly, 2) + ' ' + tx.perHour, detail: tx.earned + ' ' + money(c.cur, c.earned, 2), copy: money(c.cur, c.hourly, 2), opens: true }];
  }
  var ol = offLabel(c, tx);
  return [{ title: tx.earned + ' ' + money(c.cur, c.earned, 2), detail: sub(tx.rowDetail, money(c.cur, c.perSec, 4), ol[0], ol[1]), copy: money(c.cur, c.earned, 2), opens: true }];
}

function readout(values, ctx) {
  var tx = T(ctx), c = calc(ctx);
  if (c.missing || !c.workday) return null;
  return { title: tx.readout, value: tx.readout + ' ' + money(c.cur, Math.floor(c.earned), 0), tone: 'positive' };
}
