// 今年还剩 · 工具包 weekends-left 1.0.0
// 今年还剩几个周末、还要上几天班（含调休补班）、还剩几天法定假日，加一条今年的进度。数据只用本机的节假日与调休表。
// 用到的能力：calendar。时间一律取 ctx.now。

var I18N = {
  'zh-Hans': {
    weekends: '今年还剩 %d 个周末', weekendsNone: '今年的周末都过完了', weekendsDetail: '从明天算起，周六周日都放假才算一个周末', work: '今年还要上 %d 天班', workDetail: '从今天算起，含调休补班',
    workNone: '今年的班都上完了', hol: '今年还剩 %d 天法定假日', holNone: '今年的法定假日都放完了', holDetail: '周一到周五里的法定假日，不含周末',
    heroUnit: '个周末', heroCaption: '今年还剩', rowWork: '还要上班', rowHol: '法定假日', rowDays: '%d 天', progress: '今年已过', copy: '复制',
    fun: ['今年的周末都过完了', '周末不多了，好好用', '还有几个，该约的约起来', '还多着呢，不急'],
    copyText: '今年还剩 %d 个周末、%d 天班、%d 天法定假日'
  },
  'zh-Hant': {
    weekends: '今年還剩 %d 個週末', weekendsNone: '今年的週末都過完了', weekendsDetail: '從明天算起，週六週日都放假才算一個週末', work: '今年還要上 %d 天班', workDetail: '從今天算起，含調休補班',
    workNone: '今年的班都上完了', hol: '今年還剩 %d 天法定假日', holNone: '今年的法定假日都放完了', holDetail: '週一到週五裡的法定假日，不含週末',
    heroUnit: '個週末', heroCaption: '今年還剩', rowWork: '還要上班', rowHol: '法定假日', rowDays: '%d 天', progress: '今年已過', copy: '複製',
    fun: ['今年的週末都過完了', '週末不多了，好好用', '還有幾個，該約的約起來', '還多著呢，不急'],
    copyText: '今年還剩 %d 個週末、%d 天班、%d 天法定假日'
  },
  'en': {
    weekends: '%d weekends left this year', weekendsNone: 'No weekends left this year', weekendsDetail: 'Counting from tomorrow; both Saturday and Sunday must be off', work: '%d workdays left this year', workDetail: 'From today, make-up days included',
    workNone: 'No workdays left this year', hol: '%d public holidays left this year', holNone: 'No public holidays left this year', holDetail: 'Holidays that fall on Mon–Fri, weekends not counted',
    heroUnit: 'weekends', heroCaption: 'Left this year', rowWork: 'Workdays left', rowHol: 'Public holidays', rowDays: '%d days', progress: 'Year so far', copy: 'Copy',
    fun: ['That’s every weekend of this year', 'Few weekends left. Use them well.', 'A few left. Make the plans you’ve been putting off.', 'Plenty left. No rush.'],
    copyText: '%d weekends, %d workdays and %d public holidays left this year'
  },
  'ja': {
    weekends: '今年の週末はあと %d 回', weekendsNone: '今年の週末はもうありません', weekendsDetail: '明日から数えて、土日とも休みの週末だけ数えます', work: '今年の出勤日はあと %d 日', workDetail: '今日から数えて、振替出勤を含みます',
    workNone: '今年の出勤日はもうありません', hol: '今年の祝日はあと %d 日', holNone: '今年の祝日はもうありません', holDetail: '月〜金にあたる祝日だけ。週末は含みません',
    heroUnit: '回の週末', heroCaption: '今年はあと', rowWork: '出勤日', rowHol: '祝日', rowDays: '%d 日', progress: '今年の進み', copy: 'コピー',
    fun: ['今年の週末はもう終わりました', '週末は残りわずか。大事に使いましょう', 'あと数回。予定を入れるなら今です', 'まだたっぷりあります'],
    copyText: '今年は週末あと %d 回、出勤あと %d 日、祝日あと %d 日'
  },
  'ko': {
    weekends: '올해 주말이 %d번 남았어요', weekendsNone: '올해 주말은 모두 지났어요', weekendsDetail: '내일부터 계산하고, 토·일이 모두 쉬는 주말만 세요', work: '올해 출근일이 %d일 남았어요', workDetail: '오늘부터, 대체 근무 포함',
    workNone: '올해 출근일은 모두 끝났어요', hol: '올해 공휴일이 %d일 남았어요', holNone: '올해 공휴일은 모두 지났어요', holDetail: '월~금에 해당하는 공휴일만, 주말 제외',
    heroUnit: '번의 주말', heroCaption: '올해 남은', rowWork: '출근일', rowHol: '공휴일', rowDays: '%d일', progress: '올해 경과', copy: '복사',
    fun: ['올해 주말은 모두 지났어요', '주말이 얼마 안 남았어요. 잘 쓰세요', '몇 번 남았어요. 미뤄 둔 약속을 잡아 보세요', '아직 많이 남았어요'],
    copyText: '올해 주말 %d번, 출근 %d일, 공휴일 %d일 남음'
  },
  'de': {
    weekends: 'Noch %d Wochenenden in diesem Jahr', weekendsNone: 'Dieses Jahr gibt es keine Wochenenden mehr', weekendsDetail: 'Ab morgen gezählt; Samstag und Sonntag müssen beide frei sein', work: 'Noch %d Arbeitstage in diesem Jahr', workDetail: 'Ab heute, inklusive Ausgleichstage',
    workNone: 'Dieses Jahr gibt es keine Arbeitstage mehr', hol: 'Noch %d Feiertage in diesem Jahr', holNone: 'Dieses Jahr gibt es keine Feiertage mehr', holDetail: 'Feiertage von Montag bis Freitag, ohne Wochenenden',
    heroUnit: 'Wochenenden', heroCaption: 'Noch in diesem Jahr', rowWork: 'Arbeitstage', rowHol: 'Feiertage', rowDays: '%d Tage', progress: 'Jahr bisher', copy: 'Kopieren',
    fun: ['Alle Wochenenden dieses Jahres sind vorbei', 'Nicht mehr viele Wochenenden. Nutz sie gut.', 'Ein paar sind noch da. Plane, was du aufgeschoben hast.', 'Noch reichlich da. Keine Eile.'],
    copyText: 'Dieses Jahr noch %d Wochenenden, %d Arbeitstage und %d Feiertage'
  },
  'fr': {
    weekends: 'Encore %d week-ends cette année', weekendsNone: 'Plus de week-end cette année', weekendsDetail: 'À partir de demain ; samedi et dimanche doivent être libres', work: 'Encore %d jours travaillés cette année', workDetail: 'À partir d’aujourd’hui, rattrapages inclus',
    workNone: 'Plus de jour travaillé cette année', hol: 'Encore %d jours fériés cette année', holNone: 'Plus de jour férié cette année', holDetail: 'Jours fériés du lundi au vendredi, week-ends exclus',
    heroUnit: 'week-ends', heroCaption: 'Restants cette année', rowWork: 'Jours travaillés', rowHol: 'Jours fériés', rowDays: '%d jours', progress: 'Année écoulée', copy: 'Copier',
    fun: ['Tous les week-ends de l’année sont passés', 'Il en reste peu. Profitez-en bien.', 'Il en reste quelques-uns. Faites enfin ces projets.', 'Il en reste beaucoup. Pas de hâte.'],
    copyText: 'Encore %d week-ends, %d jours travaillés et %d jours fériés cette année'
  },
  'es': {
    weekends: 'Quedan %d fines de semana este año', weekendsNone: 'Este año ya no quedan fines de semana', weekendsDetail: 'Contando desde mañana; sábado y domingo deben ser libres', work: 'Quedan %d días laborables este año', workDetail: 'Desde hoy, con los de recuperación',
    workNone: 'Este año ya no quedan días laborables', hol: 'Quedan %d festivos este año', holNone: 'Este año ya no quedan festivos', holDetail: 'Festivos de lunes a viernes, sin contar fines de semana',
    heroUnit: 'fines de semana', heroCaption: 'Quedan este año', rowWork: 'Días laborables', rowHol: 'Festivos', rowDays: '%d días', progress: 'Año transcurrido', copy: 'Copiar',
    fun: ['Ya pasaron todos los fines de semana del año', 'Quedan pocos. Aprovéchalos.', 'Quedan unos cuantos. Haz esos planes pendientes.', 'Quedan muchos. Sin prisa.'],
    copyText: 'Este año quedan %d fines de semana, %d días laborables y %d festivos'
  }
};

function T(ctx) { return I18N[ctx.language] || I18N['en']; }
function sub(str) { var a = Array.prototype.slice.call(arguments, 1), i = 0; return str.replace(/%[ds]/g, function () { return String(a[i++]); }); }
var DAY = 86400000;
function dayAt(L, n) { return L.dayStart + n * DAY + 43200000; }

// 从今天数到 12 月 31 日
function count(ctx) {
  var L = ctx.local(ctx.now);
  var end = Math.round((Date.UTC(L.year, 11, 31) - Date.UTC(L.year, L.month - 1, L.day)) / DAY);
  var weekends = 0, work = 0, hol = 0;
  for (var i = 0; i <= end; i++) {
    var ms = dayAt(L, i), loc = ctx.local(ms), isW = ctx.calendar.isWorkday(ms);
    if (isW) work++;
    if (i === 0) continue;
    if (loc.weekday === 6 && !isW && !ctx.calendar.isWorkday(dayAt(L, i + 1))) weekends++;
    var h = ctx.calendar.holiday(ms);
    if (h && h.isOff && loc.weekday >= 1 && loc.weekday <= 5) hol++;
  }
  var yearDays = (Date.UTC(L.year + 1, 0, 1) - Date.UTC(L.year, 0, 1)) / DAY;
  var doy = (Date.UTC(L.year, L.month - 1, L.day) - Date.UTC(L.year, 0, 1)) / DAY;
  var progress = (doy + (L.hour * 3600 + L.minute * 60 + L.second) / 86400) / yearDays;
  return { weekends: weekends, work: work, hol: hol, progress: Math.min(1, Math.max(0, progress)) };
}

function rowsOf(tx, c) {
  return {
    w: { title: c.weekends > 0 ? sub(tx.weekends, c.weekends) : tx.weekendsNone, detail: tx.weekendsDetail, copy: sub(tx.copyText, c.weekends, c.work, c.hol), opens: true },
    k: { title: c.work > 0 ? sub(tx.work, c.work) : tx.workNone, detail: tx.workDetail, copy: sub(tx.copyText, c.weekends, c.work, c.hol), opens: true },
    h: { title: c.hol > 0 ? sub(tx.hol, c.hol) : tx.holNone, detail: tx.holDetail, copy: sub(tx.copyText, c.weekends, c.work, c.hol), opens: true }
  };
}

function answer(query, ctx) {
  var tx = T(ctx), c = count(ctx), r = rowsOf(tx, c), q = String(query || '');
  var first = /上.*班|work/.test(q) ? 'k' : /假|holiday/.test(q) && !/周末|週末|weekend/.test(q) ? 'h' : 'w';
  var order = first === 'k' ? ['k', 'w', 'h'] : first === 'h' ? ['h', 'w', 'k'] : ['w', 'k', 'h'];
  return order.map(function (k) { return r[k]; });
}

function render(values, ctx) {
  var tx = T(ctx), c = count(ctx);
  var fun = c.weekends === 0 ? tx.fun[0] : c.weekends <= 3 ? tx.fun[1] : c.weekends <= 10 ? tx.fun[2] : tx.fun[3];
  return { title: '', blocks: [
    { type: 'hero', text: String(c.weekends), unit: tx.heroUnit, caption: tx.heroCaption, tone: 'accent' },
    { type: 'note', text: fun, tone: 'accent' },
    { type: 'row', label: tx.rowWork, text: sub(tx.rowDays, c.work) },
    { type: 'row', label: tx.rowHol, text: sub(tx.rowDays, c.hol) },
    { type: 'progress', label: tx.progress, value: c.progress, tone: 'accent' },
    { type: 'button', action: 'copy', text: tx.copy, payload: sub(tx.copyText, c.weekends, c.work, c.hol) }
  ] };
}
