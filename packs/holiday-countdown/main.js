// 还有几天放假 · 工具包 holiday-countdown 1.0.0
// 数的是「真要上几天班」：靠内置的节假日与调休表，距下个法定假期几天、其中几天要上班（含调休补班）、连休几天；可选发薪日倒数（遇周末 / 假日提前）。
// 用到的能力：calendar。时间一律取 ctx.now。

var I18N = {
  'zh-Hans': {
    next: '距%s还有 %d 天，其中 %d 天要上班', nextFree: '距%s还有 %d 天，这几天都不用上班', range: '%s 起连休 %d 天，到 %s', makeup: '含 %d 天调休补班',
    inHol: '正在放%s，还剩 %d 天', inHolDetail: '%s 收假上班', none: '近一年没有找到下一个假期', noneDetail: '%d 年的放假安排还没公布，公布后会自动补上',
    weekend: '距周末还有 %d 天', weekendNow: '今天就是休息日', payday: '距发薪日还有 %d 天', paydayToday: '今天发薪', paydayDetail: '%s 发薪', shifted: '%d 号遇休息日，提前了',
    paydayNeed: '先在设置里填发薪日', paydayNeedDetail: '每月几号发薪，只留在这台 Mac 上', toHol: '距%s放假', onHol: '放假中', rowWork: '其中要上班', rowDays: '%d 天',
    rowBlock: '连休', rowBlockV: '%d 天（%s ～ %s）', rowCount: '倒计时', rowCountV: '%d 天 %s', rowPayday: '发薪日', rowPaydayV: '%d 天 · %s', rowLeft: '还剩', rowBack: '上班日', rowWeekend: '距周末', unitDay: '天',
    fun: ['就差这一晚了，今天把手上的事收个尾', '三天以内，已经能闻到假期的味道了', '一周之内，节奏稳住就行', '还在路上，先把眼前这周过好', '还早，慢慢来'],
    funIn: '好好放，工作群先静音', funNone: '放假表还没更新到那么远，公布后会自动补上',
    dfmt: '%d月%d日', dfirst: '0', wd: ['周日', '周一', '周二', '周三', '周四', '周五', '周六']
  },
  'zh-Hant': {
    next: '距%s還有 %d 天，其中 %d 天要上班', nextFree: '距%s還有 %d 天，這幾天都不用上班', range: '%s 起連休 %d 天，到 %s', makeup: '含 %d 天調休補班',
    inHol: '正在放%s，還剩 %d 天', inHolDetail: '%s 收假上班', none: '近一年沒有找到下一個假期', noneDetail: '%d 年的放假安排還沒公布，公布後會自動補上',
    weekend: '距週末還有 %d 天', weekendNow: '今天就是休息日', payday: '距發薪日還有 %d 天', paydayToday: '今天發薪', paydayDetail: '%s 發薪', shifted: '%d 號遇休息日，提前了',
    paydayNeed: '先在設定裡填發薪日', paydayNeedDetail: '每月幾號發薪，只留在這台 Mac 上', toHol: '距%s放假', onHol: '放假中', rowWork: '其中要上班', rowDays: '%d 天',
    rowBlock: '連休', rowBlockV: '%d 天（%s ～ %s）', rowCount: '倒數', rowCountV: '%d 天 %s', rowPayday: '發薪日', rowPaydayV: '%d 天 · %s', rowLeft: '還剩', rowBack: '上班日', rowWeekend: '距週末', unitDay: '天',
    fun: ['就差這一晚了，今天把手上的事收個尾', '三天以內，已經能聞到假期的味道了', '一週之內，節奏穩住就行', '還在路上，先把眼前這週過好', '還早，慢慢來'],
    funIn: '好好放，工作群先靜音', funNone: '放假表還沒更新到那麼遠，公布後會自動補上',
    dfmt: '%d月%d日', dfirst: '0', wd: ['週日', '週一', '週二', '週三', '週四', '週五', '週六']
  },
  'en': {
    next: '%s in %d days, %d of them workdays', nextFree: '%s in %d days, no work until then', range: '%s: %d days off, until %s', makeup: 'includes %d make-up workday(s)',
    inHol: 'On holiday: %s, %d days left', inHolDetail: 'Back to work on %s', none: 'No holiday found in the next year', noneDetail: 'The %d holiday schedule isn’t out yet; it will appear automatically',
    weekend: 'Weekend in %d days', weekendNow: 'Today is a day off', payday: 'Payday in %d days', paydayToday: 'Payday is today', paydayDetail: 'Paid on %s', shifted: 'Day %d falls on a day off, so it moves earlier',
    paydayNeed: 'Set your payday in Settings first', paydayNeedDetail: 'Day of the month; stays on this Mac', toHol: 'Until %s', onHol: 'On holiday', rowWork: 'Workdays until then', rowDays: '%d days',
    rowBlock: 'Days off in a row', rowBlockV: '%d days (%s – %s)', rowCount: 'Countdown', rowCountV: '%dd %s', rowPayday: 'Payday', rowPaydayV: '%d days · %s', rowLeft: 'Left', rowBack: 'Back at work', rowWeekend: 'Until weekend', unitDay: 'days',
    fun: ['Just one more night. Wrap up what’s on your desk today.', 'Under three days. You can almost smell it.', 'Within a week. Keep the pace steady.', 'Still on the way. Get through this week first.', 'Plenty of time. Take it easy.'],
    funIn: 'Enjoy it. Mute the work chat.', funNone: 'The holiday table doesn’t reach that far yet; it will fill in once published.',
    dfmt: '%d/%d', dfirst: '0', wd: ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat']
  },
  'ja': {
    next: '%sまであと %d 日（うち出勤 %d 日）', nextFree: '%sまであと %d 日（その間は出勤なし）', range: '%s から %d 連休、%s まで', makeup: '振替出勤 %d 日を含む',
    inHol: '%sの休み中、あと %d 日', inHolDetail: '%s から出勤', none: '1年以内に次の休みが見つかりません', noneDetail: '%d 年の祝日予定はまだ未公表です。公表後に自動で追加されます',
    weekend: '週末まであと %d 日', weekendNow: '今日は休みです', payday: '給料日まであと %d 日', paydayToday: '今日は給料日', paydayDetail: '%s が給料日', shifted: '%d 日は休みなので前倒しです',
    paydayNeed: '設定で給料日を入力してください', paydayNeedDetail: '毎月何日か。この Mac の中だけに保存されます', toHol: '%sまで', onHol: '休み中', rowWork: 'うち出勤', rowDays: '%d 日',
    rowBlock: '連休', rowBlockV: '%d 日（%s ～ %s）', rowCount: 'カウントダウン', rowCountV: '%d 日 %s', rowPayday: '給料日', rowPaydayV: '%d 日 · %s', rowLeft: '残り', rowBack: '出勤日', rowWeekend: '週末まで', unitDay: '日',
    fun: ['あと一晩です。今日は手元の仕事を片づけましょう', '3日以内。もう休みの気配がします', '1週間以内。このペースで十分です', 'まだ道の途中。まずは今週を乗り切りましょう', 'まだ先です。ゆっくりいきましょう'],
    funIn: 'しっかり休んで。仕事のチャットは通知オフで', funNone: '祝日表はまだそこまで届いていません。公表後に自動で補われます',
    dfmt: '%d月%d日', dfirst: '0', wd: ['日', '月', '火', '水', '木', '金', '土']
  },
  'ko': {
    next: '%s까지 %d일, 그중 출근 %d일', nextFree: '%s까지 %d일, 그동안 출근 없음', range: '%s부터 %d일 연휴, %s까지', makeup: '대체 근무 %d일 포함',
    inHol: '%s 연휴 중, %d일 남음', inHolDetail: '%s 출근', none: '1년 안에 다음 휴일을 찾지 못했어요', noneDetail: '%d년 휴일 일정이 아직 발표되지 않았어요. 발표되면 자동으로 채워져요',
    weekend: '주말까지 %d일', weekendNow: '오늘은 쉬는 날', payday: '월급날까지 %d일', paydayToday: '오늘은 월급날', paydayDetail: '%s 월급날', shifted: '%d일이 휴일이라 앞당겼어요',
    paydayNeed: '설정에서 월급날을 먼저 입력하세요', paydayNeedDetail: '매달 며칠인지. 이 Mac에만 저장돼요', toHol: '%s까지', onHol: '휴일 중', rowWork: '그중 출근', rowDays: '%d일',
    rowBlock: '연휴', rowBlockV: '%d일 (%s ~ %s)', rowCount: '카운트다운', rowCountV: '%d일 %s', rowPayday: '월급날', rowPaydayV: '%d일 · %s', rowLeft: '남은 날', rowBack: '출근일', rowWeekend: '주말까지', unitDay: '일',
    fun: ['하룻밤만 남았어요. 오늘은 하던 일을 정리해 두세요', '사흘 안이에요. 벌써 휴일 냄새가 나요', '일주일 안이에요. 이 페이스면 충분해요', '아직 가는 중이에요. 이번 주부터 잘 넘기세요', '아직 멀었어요. 천천히 가요'],
    funIn: '푹 쉬세요. 업무 채팅은 잠시 알림 끄기', funNone: '휴일표가 아직 거기까지 안 와요. 발표되면 자동으로 채워져요',
    dfmt: '%d월 %d일', dfirst: '0', wd: ['일', '월', '화', '수', '목', '금', '토']
  },
  'de': {
    next: '%s in %d Tagen, davon %d Arbeitstage', nextFree: '%s in %d Tagen, bis dahin frei', range: 'ab %s %d Tage frei, bis %s', makeup: 'inkl. %d Ausgleichs-Arbeitstag(e)',
    inHol: 'Gerade frei: %s, noch %d Tage', inHolDetail: 'Wieder Arbeit am %s', none: 'Im nächsten Jahr kein Feiertag gefunden', noneDetail: 'Der Feiertagsplan %d ist noch nicht veröffentlicht; er erscheint dann automatisch',
    weekend: 'Wochenende in %d Tagen', weekendNow: 'Heute ist frei', payday: 'Zahltag in %d Tagen', paydayToday: 'Heute ist Zahltag', paydayDetail: 'Zahltag am %s', shifted: 'Der %d. ist ein freier Tag, daher früher',
    paydayNeed: 'Zahltag zuerst in den Einstellungen eintragen', paydayNeedDetail: 'Tag des Monats; bleibt auf diesem Mac', toHol: 'Bis %s', onHol: 'Frei', rowWork: 'Arbeitstage bis dahin', rowDays: '%d Tage',
    rowBlock: 'Freie Tage am Stück', rowBlockV: '%d Tage (%s – %s)', rowCount: 'Countdown', rowCountV: '%d T %s', rowPayday: 'Zahltag', rowPaydayV: '%d Tage · %s', rowLeft: 'Noch', rowBack: 'Wieder Arbeit', rowWeekend: 'Bis Wochenende', unitDay: 'Tage',
    fun: ['Nur noch eine Nacht. Räum heute fertig, was auf dem Tisch liegt.', 'Unter drei Tagen. Man riecht den Urlaub schon.', 'Innerhalb einer Woche. Tempo halten reicht.', 'Noch unterwegs. Erst mal diese Woche gut überstehen.', 'Noch viel Zeit. Immer mit der Ruhe.'],
    funIn: 'Genieß es. Den Arbeits-Chat stummschalten.', funNone: 'Der Feiertagsplan reicht noch nicht so weit; er füllt sich nach der Veröffentlichung.',
    dfmt: '%d.%d.', dfirst: '1', wd: ['So', 'Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa']
  },
  'fr': {
    next: '%s dans %d jours, dont %d jours travaillés', nextFree: '%s dans %d jours, rien à travailler d’ici là', range: 'dès le %s, %d jours de repos, jusqu’au %s', makeup: 'dont %d jour(s) de rattrapage',
    inHol: 'En congé : %s, encore %d jours', inHolDetail: 'Reprise le %s', none: 'Aucun jour férié trouvé dans l’année à venir', noneDetail: 'Le calendrier %d n’est pas encore publié ; il s’ajoutera tout seul',
    weekend: 'Week-end dans %d jours', weekendNow: 'Aujourd’hui, c’est repos', payday: 'Paie dans %d jours', paydayToday: 'Jour de paie aujourd’hui', paydayDetail: 'Paie le %s', shifted: 'Le %d tombe un jour de repos : avancé',
    paydayNeed: 'Indiquez d’abord le jour de paie dans les réglages', paydayNeedDetail: 'Jour du mois ; reste sur ce Mac', toHol: 'Avant %s', onHol: 'En congé', rowWork: 'Jours travaillés d’ici là', rowDays: '%d jours',
    rowBlock: 'Jours de repos d’affilée', rowBlockV: '%d jours (%s – %s)', rowCount: 'Compte à rebours', rowCountV: '%d j %s', rowPayday: 'Jour de paie', rowPaydayV: '%d jours · %s', rowLeft: 'Reste', rowBack: 'Reprise', rowWeekend: 'Avant le week-end', unitDay: 'jours',
    fun: ['Plus qu’une nuit. Bouclez ce qui traîne aujourd’hui.', 'Moins de trois jours. On sent déjà les vacances.', 'D’ici une semaine. Gardez le rythme.', 'Encore en route. Passez d’abord cette semaine.', 'C’est encore loin. Pas de précipitation.'],
    funIn: 'Profitez-en. Coupez le son de la messagerie du travail.', funNone: 'Le calendrier ne va pas encore aussi loin ; il se complétera dès sa publication.',
    dfmt: '%d/%d', dfirst: '1', wd: ['dim.', 'lun.', 'mar.', 'mer.', 'jeu.', 'ven.', 'sam.']
  },
  'es': {
    next: '%s en %d días, %d de ellos laborables', nextFree: '%s en %d días, sin trabajo hasta entonces', range: 'desde el %s, %d días libres, hasta el %s', makeup: 'incluye %d día(s) de recuperación',
    inHol: 'De vacaciones: %s, quedan %d días', inHolDetail: 'Se vuelve al trabajo el %s', none: 'No hay festivos en el próximo año', noneDetail: 'El calendario de %d aún no se ha publicado; se añadirá solo',
    weekend: 'Fin de semana en %d días', weekendNow: 'Hoy es día libre', payday: 'Día de cobro en %d días', paydayToday: 'Hoy se cobra', paydayDetail: 'Se cobra el %s', shifted: 'El día %d es libre, así que se adelanta',
    paydayNeed: 'Primero indica el día de cobro en Ajustes', paydayNeedDetail: 'Día del mes; se queda en este Mac', toHol: 'Hasta %s', onHol: 'De vacaciones', rowWork: 'Días laborables hasta entonces', rowDays: '%d días',
    rowBlock: 'Días libres seguidos', rowBlockV: '%d días (%s – %s)', rowCount: 'Cuenta atrás', rowCountV: '%d d %s', rowPayday: 'Día de cobro', rowPaydayV: '%d días · %s', rowLeft: 'Quedan', rowBack: 'Vuelta al trabajo', rowWeekend: 'Hasta el fin de semana', unitDay: 'días',
    fun: ['Solo falta una noche. Hoy deja cerrado lo que tengas pendiente.', 'Menos de tres días. Ya se huelen las vacaciones.', 'En menos de una semana. Mantén el ritmo.', 'Todavía en camino. Primero esta semana.', 'Aún queda. Con calma.'],
    funIn: 'Disfrútalo. Silencia el chat del trabajo.', funNone: 'El calendario todavía no llega tan lejos; se completará al publicarse.',
    dfmt: '%d/%d', dfirst: '1', wd: ['dom', 'lun', 'mar', 'mié', 'jue', 'vie', 'sáb']
  }
};

function T(ctx) { return I18N[ctx.language] || I18N['en']; }
function sub(str) { var a = Array.prototype.slice.call(arguments, 1), i = 0; return str.replace(/%[ds]/g, function () { return String(a[i++]); }); }
function two(n) { return n < 10 ? '0' + n : String(n); }
var DAY = 86400000;
function dayAt(L, n) { return L.dayStart + n * DAY + 43200000; }
function fdate(tx, L) { var a = tx.dfirst === '1' ? [L.day, L.month] : [L.month, L.day]; return sub(tx.dfmt, a[0], a[1]) + ' ' + tx.wd[L.weekday]; }

// 一次扫描：今天是不是正在放法定假期、下一个法定假期、距周末、发薪日
function scan(ctx, tx) {
  var L = ctx.local(ctx.now);
  function off(i) { return !ctx.calendar.isWorkday(dayAt(L, i)); }
  function named(i) { var h = ctx.calendar.holiday(dayAt(L, i)); return h && h.isOff ? h.name : null; }
  var s = { L: L, inHol: null, next: null, weekend: 0 };
  var from = 1;
  var todayName = named(0);
  if (todayName) {                                      // 正在放：数到收假后第一个上班日
    var w = 0;
    while (w < 60 && off(w)) w++;
    s.inHol = { name: todayName, left: w, back: ctx.local(dayAt(L, w)) };
    from = w;
  }
  for (var k = from; k <= 400; k++) {
    var nm = named(k);
    if (!nm) continue;
    var work = 0, makeup = 0;
    for (var j = 0; j < k; j++) {
      if (!off(j)) { work++; var wdj = ctx.local(dayAt(L, j)).weekday; if (wdj === 0 || wdj === 6) makeup++; }
    }
    var bs = k, be = k;
    while (bs - 1 >= 0 && off(bs - 1)) bs--;
    while (be - k < 30 && off(be + 1)) be++;
    s.next = { name: nm, n: k, work: work, makeup: makeup, len: be - bs + 1, start: ctx.local(dayAt(L, bs)), end: ctx.local(dayAt(L, be)) };
    break;
  }
  var wk = 0;
  while (wk < 14 && !off(wk)) wk++;
  s.weekend = wk;
  return s;
}

// 发薪日：每月 payday 号，遇休息日往前找上班日；返回距今天数（今天发薪 = 0）
function paydayInfo(ctx, L, setting) {
  var pd = Math.floor(Number(setting));
  if (!(pd >= 1 && pd <= 31)) return null;
  for (var k = 0; k < 3; k++) {
    var y = L.year, m = L.month + k;
    while (m > 12) { m -= 12; y++; }
    var d = Math.min(pd, new Date(Date.UTC(y, m, 0)).getUTCDate());
    var nominal = Math.round((Date.UTC(y, m - 1, d) - Date.UTC(L.year, L.month - 1, L.day)) / DAY);
    var eff = nominal, guard = 0;
    while (guard++ < 15 && !ctx.calendar.isWorkday(dayAt(L, eff))) eff--;
    if (eff >= 0) return { n: eff, shifted: eff !== nominal, pd: pd, date: ctx.local(dayAt(L, eff)) };
  }
  return null;
}

function paydayRow(tx, p) {
  if (!p) return { title: tx.paydayNeed, detail: tx.paydayNeedDetail, copy: '', opens: true };
  var title = p.n === 0 ? tx.paydayToday : sub(tx.payday, p.n);
  var detail = sub(tx.paydayDetail, fdate(tx, p.date)) + (p.shifted ? '，' + sub(tx.shifted, p.pd) : '');
  return { title: title, detail: detail, copy: title, opens: true };
}

function nextRow(tx, nx) {
  var title = nx.work > 0 ? sub(tx.next, nx.name, nx.n, nx.work) : sub(tx.nextFree, nx.name, nx.n);
  var detail = sub(tx.range, fdate(tx, nx.start), nx.len, fdate(tx, nx.end));
  if (nx.makeup > 0) detail = sub(tx.makeup, nx.makeup) + ' · ' + detail;
  return { title: title, detail: detail, copy: title, opens: true };
}

function answer(query, ctx) {
  var tx = T(ctx), s = scan(ctx, tx);
  var q = String(query || '').toLowerCase();
  var wantsPay = /发薪|發薪|发工资|發工資|payday/.test(q);
  var pay = paydayInfo(ctx, s.L, ctx.settings.payday);
  var rows = [];
  if (wantsPay) {
    rows.push(paydayRow(tx, pay));
    if (s.next) rows.push(nextRow(tx, s.next));
    return rows;
  }
  if (s.inHol) rows.push({ title: sub(tx.inHol, s.inHol.name, s.inHol.left), detail: sub(tx.inHolDetail, fdate(tx, s.inHol.back)), copy: '', opens: true });
  if (s.next) rows.push(nextRow(tx, s.next));
  else {
    rows.push({ title: tx.none, detail: sub(tx.noneDetail, s.L.year + 1), copy: '', opens: true });
    rows.push({ title: s.weekend === 0 ? tx.weekendNow : sub(tx.weekend, s.weekend), detail: '', copy: '', opens: true });
  }
  if (pay && rows.length < 3) rows.push(paydayRow(tx, pay));
  return rows;
}

function funLine(tx, n) { return n <= 1 ? tx.fun[0] : n <= 3 ? tx.fun[1] : n <= 7 ? tx.fun[2] : n <= 30 ? tx.fun[3] : tx.fun[4]; }

function render(values, ctx) {
  var tx = T(ctx), s = scan(ctx, tx), blocks = [];
  var pay = paydayInfo(ctx, s.L, ctx.settings.payday);
  if (s.inHol) {
    blocks.push({ type: 'hero', text: tx.onHol, caption: s.inHol.name, tone: 'accent' });
    blocks.push({ type: 'note', text: tx.funIn, tone: 'accent' });
    blocks.push({ type: 'row', label: tx.rowLeft, text: sub(tx.rowDays, s.inHol.left) });
    blocks.push({ type: 'row', label: tx.rowBack, text: fdate(tx, s.inHol.back) });
  } else if (s.next) {
    var nx = s.next;
    blocks.push({ type: 'hero', text: String(nx.n), unit: tx.unitDay, caption: sub(tx.toHol, nx.name), tone: 'accent' });
    blocks.push({ type: 'note', text: funLine(tx, nx.n), tone: 'accent' });
    blocks.push({ type: 'row', label: tx.rowWork, text: sub(tx.rowDays, nx.work) + (nx.makeup > 0 ? ' · ' + sub(tx.makeup, nx.makeup) : '') });
    blocks.push({ type: 'row', label: tx.rowBlock, text: sub(tx.rowBlockV, nx.len, fdate(tx, nx.start), fdate(tx, nx.end)) });
    var target = ctx.local(dayAt(s.L, nx.n)).dayStart;
    var sec = Math.max(0, Math.floor((target - ctx.now) / 1000));
    blocks.push({ type: 'row', label: tx.rowCount, text: sub(tx.rowCountV, Math.floor(sec / 86400), two(Math.floor(sec % 86400 / 3600)) + ':' + two(Math.floor(sec % 3600 / 60)) + ':' + two(sec % 60)) });
  } else {
    blocks.push({ type: 'hero', text: '—', caption: tx.none, tone: 'muted' });
    blocks.push({ type: 'note', text: tx.funNone, tone: 'accent' });
    blocks.push({ type: 'note', text: sub(tx.noneDetail, s.L.year + 1) });
  }
  if (!s.inHol) blocks.push({ type: 'row', label: tx.rowWeekend, text: s.weekend === 0 ? tx.weekendNow : sub(tx.rowDays, s.weekend) });
  if (pay) {
    blocks.push({ type: 'divider' });
    blocks.push({ type: 'row', label: tx.rowPayday, text: pay.n === 0 ? tx.paydayToday : sub(tx.rowPaydayV, pay.n, fdate(tx, pay.date)) });
  }
  return { title: '', blocks: blocks };
}
