// 会议成本 · 工具包 meeting-cost 1.0.0
// 人数 × 人均时薪 × 时长：读今天的日历（只有开始、结束、参会人数，没有标题和人名；没给过日历权限就是 null），或者手填人数和时长。
// 人均时薪默认取自己的（共用工作档案），也可以在包设置里填「人均月薪」。金额块都标 sensitive，分享图只露人数、时长和换算。
// 用到的能力：workProfile、meetings、store（把面板里敲的「8 人 45 分钟」交给小窗）。时间一律取 ctx.now。

var I18N = {
  'zh-Hans': {
    mH: '%d 小时',
    tNoCal: '读不到今天的会议（没给日历权限）',
    need: '先填月薪（或在包设置里填人均月薪），才能算会议成本', needDetail: '在设置里填一次，只留在这台 Mac 上', openSettings: '去填月薪',
    tOngoing: '本场已烧 %s（%d 人，已开 %s）', tDone: '这场会 %d 人 %s ≈ %s', tNext: '下一场 %d 人 %s ≈ %s', tNone: '今天没有会议', manualHint: '填上人数和时长也能算，比如「会议成本 8 人 45 分钟」',
    conv: '≈ %s', capOngoing: '本场已烧', capDone: '这场会', capNext: '下一场', rowPeople: '参会', peopleV: '%d 人', rowDur: '时长', rowHour: '人均时薪', rowTotal: '全场预计',
    rowToday: '今天一共', rowTodayV: '%d 场 · %s 人时', rowTodayCost: '今天合计', progress: '进度', mMin: '%d 分钟', mHm: '%d 小时 %d 分钟', copy: '复制结果', noCal: '没有日历权限时，在上面填人数和时长'
  },
  'zh-Hant': {
    mH: '%d 小時',
    tNoCal: '讀不到今天的會議（沒給日曆權限）',
    need: '先填月薪（或在包設定裡填人均月薪），才能算會議成本', needDetail: '在設定裡填一次，只留在這台 Mac 上', openSettings: '去填月薪',
    tOngoing: '本場已燒 %s（%d 人，已開 %s）', tDone: '這場會 %d 人 %s ≈ %s', tNext: '下一場 %d 人 %s ≈ %s', tNone: '今天沒有會議', manualHint: '填上人數和時長也能算，比如「會議成本 8 人 45 分鐘」',
    conv: '≈ %s', capOngoing: '本場已燒', capDone: '這場會', capNext: '下一場', rowPeople: '參會', peopleV: '%d 人', rowDur: '時長', rowHour: '人均時薪', rowTotal: '全場預計',
    rowToday: '今天一共', rowTodayV: '%d 場 · %s 人時', rowTodayCost: '今天合計', progress: '進度', mMin: '%d 分鐘', mHm: '%d 小時 %d 分鐘', copy: '複製結果', noCal: '沒有日曆權限時，在上面填人數和時長'
  },
  'en': {
    mH: '%d h',
    tNoCal: 'Can’t read today’s meetings (no calendar access)',
    need: 'Enter your salary (or an average monthly pay in this tool’s settings) to price meetings', needDetail: 'Fill it in once in Settings; it stays on this Mac', openSettings: 'Enter salary',
    tOngoing: 'This meeting has burned %s so far (%d people, %s in)', tDone: 'This meeting: %d people, %s ≈ %s', tNext: 'Next meeting: %d people, %s ≈ %s', tNone: 'No meetings today', manualHint: 'You can also enter people and length, e.g. “meeting cost 8 people 45 min”',
    conv: '≈ %s', capOngoing: 'Burned so far', capDone: 'This meeting', capNext: 'Next meeting', rowPeople: 'Attendees', peopleV: '%d people', rowDur: 'Length', rowHour: 'Hourly pay each', rowTotal: 'Whole meeting',
    rowToday: 'Today in total', rowTodayV: '%d meetings · %s person-hours', rowTodayCost: 'Total today', progress: 'Progress', mMin: '%d min', mHm: '%d h %d min', copy: 'Copy result', noCal: 'Without calendar access, enter people and length above'
  },
  'ja': {
    mH: '%d 時間',
    tNoCal: '今日の会議を読めません（カレンダー権限なし）',
    need: '月給（またはこのツールの設定で平均月給）を入力すると会議のコストが出ます', needDetail: '設定で一度入力。この Mac の中だけに保存されます', openSettings: '月給を入力',
    tOngoing: 'この会議はここまで %s（%d 人、%s 経過）', tDone: 'この会議：%d 人、%s ≈ %s', tNext: '次の会議：%d 人、%s ≈ %s', tNone: '今日は会議がありません', manualHint: '人数と時間を打っても計算できます。例：「会議コスト 8 人 45 分」',
    conv: '≈ %s', capOngoing: 'ここまでのコスト', capDone: 'この会議', capNext: '次の会議', rowPeople: '参加者', peopleV: '%d 人', rowDur: '時間', rowHour: '1人あたり時給', rowTotal: '会議全体',
    rowToday: '今日の合計', rowTodayV: '%d 件 · %s 人時', rowTodayCost: '今日の合計額', progress: '進み具合', mMin: '%d 分', mHm: '%d 時間 %d 分', copy: '結果をコピー', noCal: 'カレンダーの権限がないときは、上に人数と時間を入力してください'
  },
  'ko': {
    mH: '%d시간',
    tNoCal: '오늘 회의를 읽을 수 없어요 (캘린더 권한 없음)',
    need: '월급(또는 이 도구 설정의 평균 월급)을 입력하면 회의 비용이 나와요', needDetail: '설정에서 한 번만 입력하세요. 이 Mac에만 저장돼요', openSettings: '월급 입력',
    tOngoing: '이 회의는 지금까지 %s (%d명, %s 경과)', tDone: '이 회의: %d명, %s ≈ %s', tNext: '다음 회의: %d명, %s ≈ %s', tNone: '오늘은 회의가 없어요', manualHint: '인원과 시간을 직접 쳐도 돼요. 예: “회의 비용 8명 45분”',
    conv: '≈ %s', capOngoing: '지금까지 든 비용', capDone: '이 회의', capNext: '다음 회의', rowPeople: '참석자', peopleV: '%d명', rowDur: '시간', rowHour: '1인당 시급', rowTotal: '회의 전체',
    rowToday: '오늘 합계', rowTodayV: '%d건 · %s 인시', rowTodayCost: '오늘 총액', progress: '진행', mMin: '%d분', mHm: '%d시간 %d분', copy: '결과 복사', noCal: '캘린더 권한이 없으면 위에 인원과 시간을 입력하세요'
  },
  'de': {
    mH: '%d Std.',
    tNoCal: 'Heutige Meetings nicht lesbar (kein Kalenderzugriff)',
    need: 'Gehalt (oder durchschnittliches Monatsgehalt in den Einstellungen dieses Tools) eingeben, um Meetings zu beziffern', needDetail: 'Einmal in den Einstellungen eintragen; bleibt auf diesem Mac', openSettings: 'Gehalt eingeben',
    tOngoing: 'Dieses Meeting hat bisher %s gekostet (%d Personen, seit %s)', tDone: 'Dieses Meeting: %d Personen, %s ≈ %s', tNext: 'Nächstes Meeting: %d Personen, %s ≈ %s', tNone: 'Heute keine Meetings', manualHint: 'Du kannst auch Personen und Dauer eingeben, z. B. „Meetingkosten 8 Personen 45 Min.“',
    conv: '≈ %s', capOngoing: 'Bisher verbrannt', capDone: 'Dieses Meeting', capNext: 'Nächstes Meeting', rowPeople: 'Teilnehmer', peopleV: '%d Personen', rowDur: 'Dauer', rowHour: 'Stundenlohn je Person', rowTotal: 'Ganzes Meeting',
    rowToday: 'Heute insgesamt', rowTodayV: '%d Meetings · %s Personenstunden', rowTodayCost: 'Heute gesamt', progress: 'Fortschritt', mMin: '%d Min.', mHm: '%d Std. %d Min.', copy: 'Ergebnis kopieren', noCal: 'Ohne Kalenderzugriff oben Personen und Dauer eintragen'
  },
  'fr': {
    mH: '%d h',
    tNoCal: 'Impossible de lire les réunions du jour (pas d’accès au calendrier)',
    need: 'Saisissez votre salaire (ou un salaire mensuel moyen dans les réglages de l’outil) pour chiffrer les réunions', needDetail: 'À renseigner une fois dans les réglages ; reste sur ce Mac', openSettings: 'Saisir le salaire',
    tOngoing: 'Cette réunion a déjà coûté %s (%d personnes, depuis %s)', tDone: 'Cette réunion : %d personnes, %s ≈ %s', tNext: 'Prochaine réunion : %d personnes, %s ≈ %s', tNone: 'Pas de réunion aujourd’hui', manualHint: 'Vous pouvez aussi saisir personnes et durée, p. ex. « coût réunion 8 personnes 45 min »',
    conv: '≈ %s', capOngoing: 'Déjà brûlé', capDone: 'Cette réunion', capNext: 'Prochaine réunion', rowPeople: 'Participants', peopleV: '%d personnes', rowDur: 'Durée', rowHour: 'Taux horaire par personne', rowTotal: 'Réunion entière',
    rowToday: 'Total du jour', rowTodayV: '%d réunions · %s heures-personnes', rowTodayCost: 'Total aujourd’hui', progress: 'Avancement', mMin: '%d min', mHm: '%d h %d min', copy: 'Copier le résultat', noCal: 'Sans accès au calendrier, saisissez personnes et durée ci-dessus'
  },
  'es': {
    mH: '%d h',
    tNoCal: 'No se pueden leer las reuniones de hoy (sin acceso al calendario)',
    need: 'Pon tu sueldo (o un sueldo mensual medio en los ajustes de la herramienta) para calcular el coste de las reuniones', needDetail: 'Se rellena una vez en Ajustes y se queda en este Mac', openSettings: 'Poner el sueldo',
    tOngoing: 'Esta reunión ya ha costado %s (%d personas, lleva %s)', tDone: 'Esta reunión: %d personas, %s ≈ %s', tNext: 'Próxima reunión: %d personas, %s ≈ %s', tNone: 'Hoy no hay reuniones', manualHint: 'También puedes escribir personas y duración, p. ej. «coste reunión 8 personas 45 min»',
    conv: '≈ %s', capOngoing: 'Quemado hasta ahora', capDone: 'Esta reunión', capNext: 'Próxima reunión', rowPeople: 'Asistentes', peopleV: '%d personas', rowDur: 'Duración', rowHour: 'Sueldo por hora de cada uno', rowTotal: 'Reunión completa',
    rowToday: 'Total de hoy', rowTodayV: '%d reuniones · %s horas-persona', rowTodayCost: 'Total hoy', progress: 'Progreso', mMin: '%d min', mHm: '%d h %d min', copy: 'Copiar resultado', noCal: 'Sin acceso al calendario, escribe arriba personas y duración'
  }
};
// 换算参照：[价格, 中文单数, 中文复数, 英文单数, 英文复数]，升序，不写品牌
var CONV = [
  [1, '一颗糖', '%d 颗糖', 'a candy', '%d candies'],
  [6, '一个包子', '%d 个包子', 'a steamed bun', '%d steamed buns'],
  [12, '一份早餐', '%d 份早餐', 'a breakfast', '%d breakfasts'],
  [18, '一杯奶茶', '%d 杯奶茶', 'a bubble tea', '%d bubble teas'],
  [25, '一杯咖啡', '%d 杯咖啡', 'a coffee', '%d coffees'],
  [35, '一份工作餐', '%d 份工作餐', 'a work lunch', '%d work lunches'],
  [50, '一张电影票', '%d 张电影票', 'a movie ticket', '%d movie tickets'],
  [70, '一顿一个人的火锅', '%d 顿一个人的火锅', 'a solo hotpot', '%d solo hotpots'],
  [130, '一件 T 恤', '%d 件 T 恤', 'a T-shirt', '%d T-shirts'],
  [180, '一顿朋友聚餐', '%d 顿朋友聚餐', 'a dinner out with friends', '%d dinners out with friends'],
  [450, '一次按摩', '%d 次按摩', 'a massage', '%d massages'],
  [1200, '一副好耳机', '%d 副好耳机', 'a good pair of headphones', '%d pairs of good headphones'],
  [3500, '一台平板电脑', '%d 台平板电脑', 'a tablet', '%d tablets'],
  [5000, '一部新手机', '%d 部新手机', 'a new phone', '%d new phones'],
  [10000, '一次出境游', '%d 次出境游', 'an overseas trip', '%d overseas trips'],
  [24000, '一年的合租房租', '%d 年的合租房租', 'a year of shared-flat rent', '%d years of shared-flat rent']
];

function T(ctx) { return I18N[ctx.language] || I18N['en']; }
function sub(str) { var a = Array.prototype.slice.call(arguments, 1), i = 0; return str.replace(/%[ds]/g, function () { return String(a[i++]); }); }
function group(s) { return s.replace(/\B(?=(\d{3})+(?!\d))/g, ','); }
function money(cur, v) { var a = Math.abs(v).toFixed(v >= 100 ? 0 : 2), p = a.split('.'); return cur + group(p[0]) + (p[1] !== undefined ? '.' + p[1] : ''); }
function isZh(ctx) { return ctx.language === 'zh-Hans' || ctx.language === 'zh-Hant'; }
function num(v) { var n = Number(String(v === undefined || v === null ? '' : v).replace(/,/g, '').trim()); return isFinite(n) ? n : 0; }

function durText(tx, min) {
  min = Math.max(0, Math.round(min));
  if (min >= 60) return min % 60 === 0 ? sub(tx.mH, min / 60) : sub(tx.mHm, Math.floor(min / 60), min % 60);
  return sub(tx.mMin, min);
}

// 人均时薪：包设置里填了「人均月薪」就用它，否则取自己的
function hourlyOf(ctx) {
  var p = ctx.workProfile.get(), s = num(ctx.settings.monthly);
  var days = p ? p.workdaysPerMonth : 21.75, paidH = 8, cur = p ? p.currency : '¥';
  if (p) {
    var paid = (p.endMinute - p.startMinute) * 60 - (p.lunchStart === null ? 0 : (p.lunchEnd - p.lunchStart) * 60);
    if (paid > 0) paidH = paid / 3600;
  }
  if (s > 0) return { cur: cur, hourly: s / days / paidH };
  if (!p) return null;
  var daily = p.monthlySalary > 0 ? p.monthlySalary / p.workdaysPerMonth : p.hourlyWage * paidH;
  return { cur: cur, hourly: daily / paidH };
}

function convLine(tx, ctx, cost) {
  var pick = null, n = 0;
  for (var i = 0; i < CONV.length; i++) {
    var k = Math.floor(cost / CONV[i][0]);
    if (k >= 1 && k <= 100) { pick = CONV[i]; n = k; break; }
  }
  if (!pick) { pick = CONV[CONV.length - 1]; n = Math.max(1, Math.floor(cost / pick[0])); }
  var name = isZh(ctx) ? (n >= 2 ? sub(pick[2], n) : pick[1]) : (n >= 2 ? sub(pick[4], n) : pick[3]);
  return sub(tx.conv, name);
}

// 从一句话里认「8 人 45 分钟」「3 people 1.5 hours」
function parseManual(s) {
  s = String(s || '').toLowerCase();
  var pm = /(\d+)\s*(人|位|个人|個人|people|persons|person|pax)/.exec(s);
  var hm = /(\d+(?:\.\d+)?)\s*(小时|小時|hours|hour|hrs|hr|h)(?![a-z])/.exec(s);
  var mm = /(\d+(?:\.\d+)?)\s*(分钟|分鐘|分|minutes|minute|mins|min|m)(?![a-z])/.exec(s);
  var minutes = (hm ? parseFloat(hm[1]) * 60 : 0) + (mm ? parseFloat(mm[1]) : 0);
  if (pm && minutes > 0) return { people: parseInt(pm[1], 10), minutes: minutes };
  return null;
}

// 选出这次要算的那一场：手填 > 面板里刚敲的 > 正在开的 > 刚开完的 > 下一场
function choose(values, ctx) {
  var people = num(values && values.people), minutes = num(values && values.minutes);
  if (people >= 1 && minutes > 0) return { kind: 'manual', people: Math.floor(people), minutes: minutes };
  var q = ctx.store.get('q');
  if (q) {
    var p = q.split('|');
    if (ctx.now - num(p[2]) <= 300000 && num(p[0]) >= 1 && num(p[1]) > 0) return { kind: 'manual', people: Math.floor(num(p[0])), minutes: num(p[1]) };
  }
  var list = ctx.meetings.today();
  if (list === null) return { kind: 'noCal' };
  if (list.length === 0) return { kind: 'none' };
  var sorted = list.slice().sort(function (a, b) { return a.start - b.start; });
  var on = null, done = null, next = null;
  for (var i = 0; i < sorted.length; i++) {
    var m = sorted[i];
    if (m.start <= ctx.now && ctx.now < m.end) { on = m; break; }
    if (m.end <= ctx.now) done = m;
    else if (!next) next = m;
  }
  var pickM = on || done || next;
  var o = { kind: on ? 'ongoing' : done ? 'done' : 'next', people: Math.max(1, pickM.attendees), minutes: (pickM.end - pickM.start) / 60000, all: sorted };
  if (on) o.elapsed = (ctx.now - on.start) / 60000;
  return o;
}

function costOf(h, people, minutes) { return h.hourly * people * minutes / 60; }

function line(tx, ctx, h, c) {
  var total = costOf(h, c.people, c.minutes);
  if (c.kind === 'ongoing') {
    var so = costOf(h, c.people, c.elapsed);
    return { title: sub(tx.tOngoing, money(h.cur, so), c.people, durText(tx, c.elapsed)), conv: convLine(tx, ctx, so), cost: so };
  }
  var t = c.kind === 'next' ? tx.tNext : tx.tDone;
  return { title: sub(t, c.people, durText(tx, c.minutes), money(h.cur, total)), conv: convLine(tx, ctx, total), cost: total };
}

function answer(query, ctx) {
  var tx = T(ctx), h = hourlyOf(ctx);
  if (!h) return [{ title: tx.need, detail: tx.needDetail, copy: '', opens: true }];
  var man = parseManual(query), vals = {};
  if (man) {
    var cur = man.people + '|' + man.minutes;
    var old = ctx.store.get('q');
    if (!old || old.split('|').slice(0, 2).join('|') !== cur || ctx.now - num(old.split('|')[2]) > 60000) ctx.store.set('q', cur + '|' + ctx.now);     // 回车打开小窗时，小窗接着算这一场
    vals = { people: man.people, minutes: man.minutes };
  }
  var c = choose(vals, ctx);
  if (c.kind === 'noCal' || c.kind === 'none') return [{ title: c.kind === 'noCal' ? tx.tNoCal : tx.tNone, detail: tx.manualHint, copy: '', opens: true }];
  var l = line(tx, ctx, h, c);
  return [{ title: l.title, detail: l.conv, copy: l.title + ' ' + l.conv, opens: true }];
}

function render(values, ctx) {
  var tx = T(ctx), h = hourlyOf(ctx);
  if (!h) {
    return { title: '', blocks: [
      { type: 'note', text: tx.need },
      { type: 'button', action: 'open-settings', text: tx.openSettings }
    ] };
  }
  var c = choose(values, ctx), blocks = [];
  if (c.kind === 'noCal' || c.kind === 'none') {
    blocks.push({ type: 'hero', text: '—', caption: c.kind === 'noCal' ? tx.tNoCal : tx.tNone, tone: 'muted' });
    blocks.push({ type: 'note', text: c.kind === 'noCal' ? tx.noCal : tx.manualHint });
    return { title: '', blocks: blocks };
  }
  var total = costOf(h, c.people, c.minutes), shown = c.kind === 'ongoing' ? costOf(h, c.people, c.elapsed) : total;
  var cap = c.kind === 'ongoing' ? tx.capOngoing : c.kind === 'next' ? tx.capNext : tx.capDone;
  blocks.push({ type: 'hero', text: money(h.cur, shown), caption: cap, tone: 'accent', sensitive: true });
  blocks.push({ type: 'note', text: convLine(tx, ctx, shown), tone: 'accent' });
  blocks.push({ type: 'row', label: tx.rowPeople, text: sub(tx.peopleV, c.people) });
  blocks.push({ type: 'row', label: tx.rowDur, text: durText(tx, c.minutes) });
  if (c.kind === 'ongoing') {
    blocks.push({ type: 'progress', label: tx.progress, value: Math.min(1, c.elapsed / c.minutes), tone: 'accent' });
    blocks.push({ type: 'row', label: tx.rowTotal, text: money(h.cur, total), sensitive: true });
  }
  blocks.push({ type: 'row', label: tx.rowHour, text: money(h.cur, h.hourly), sensitive: true });
  if (c.all && c.all.length > 1) {
    var ph = 0, sum = 0;
    for (var i = 0; i < c.all.length; i++) { var mm = (c.all[i].end - c.all[i].start) / 3600000 * Math.max(1, c.all[i].attendees); ph += mm; sum += h.hourly * mm; }
    blocks.push({ type: 'divider' });
    blocks.push({ type: 'row', label: tx.rowToday, text: sub(tx.rowTodayV, c.all.length, String(Math.round(ph * 10) / 10)) });
    blocks.push({ type: 'row', label: tx.rowTodayCost, text: money(h.cur, sum), sensitive: true });
  }
  var l = line(tx, ctx, h, c);
  blocks.push({ type: 'button', action: 'copy', text: tx.copy, payload: l.title + ' ' + l.conv });
  return { title: '', blocks: blocks };
}
