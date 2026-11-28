// 赚回来换算 · 工具包 earn-back 1.0.0
// 「买 3999 要上多久班」→ 要上几个小时 / 几天班，按放假表数到哪天攒够；「iPhone 要上几天班」用一部新手机的参考价。
// 用到的能力：workProfile（共用的工作档案）、calendar（只数上班日）、store（把面板里问过的价格交给小窗）。时间一律取 ctx.now。

var I18N = {
  'zh-Hans': {
    capWork: '买%s，要上', thingIn: '这件东西',
    needTitle: '先填月薪，才能算要上多久班', needDetail: '在设置里填一次，只留在这台 Mac 上', needNote: '填好月薪（或时薪）后，输入「买 3999」就能看到要上几天班。', openSettings: '去填月薪',
    title: '买 %s 要上 %s', min: '%d 分钟', hm: '%d 小时 %d 分钟', hOnly: '%d 小时', days: '%s 天班', hoursDetail: '约 %s 小时的工资', until: '从今天开始攒，%s攒够', far: '按现在的节奏，要攒 %s 年以上',
    thing: '这件东西', yourHour: '你的 1 小时', same: '同样的钱', tryIt: '试试输入：买 3999', exTitle: '你上 1 小时班，约等于 %s', exDetail: '输入「买 3999」看看要上几天班', hour1: '上 1 小时班', day1: '上 1 天班', copy: '复制结果',
    dfmt: '%d月%d日', dfirst: '0', wd: ['周日', '周一', '周二', '周三', '周四', '周五', '周六']
  },
  'zh-Hant': {
    capWork: '買%s，要上', thingIn: '這件東西',
    needTitle: '先填月薪，才能算要上多久班', needDetail: '在設定裡填一次，只留在這台 Mac 上', needNote: '填好月薪（或時薪）後，輸入「買 3999」就能看到要上幾天班。', openSettings: '去填月薪',
    title: '買 %s 要上 %s', min: '%d 分鐘', hm: '%d 小時 %d 分鐘', hOnly: '%d 小時', days: '%s 天班', hoursDetail: '約 %s 小時的薪水', until: '從今天開始存，%s存夠', far: '照現在的節奏，要存 %s 年以上',
    thing: '這件東西', yourHour: '你的 1 小時', same: '同樣的錢', tryIt: '試試輸入：買 3999', exTitle: '你上 1 小時班，約等於 %s', exDetail: '輸入「買 3999」看看要上幾天班', hour1: '上 1 小時班', day1: '上 1 天班', copy: '複製結果',
    dfmt: '%d月%d日', dfirst: '0', wd: ['週日', '週一', '週二', '週三', '週四', '週五', '週六']
  },
  'en': {
    capWork: 'Buying %s takes', thingIn: 'this item',
    needTitle: 'Enter your salary to see how long it takes to earn it back', needDetail: 'Fill it in once in Settings; it stays on this Mac', needNote: 'Once your salary is set, type “buy 3999” to see how many workdays it costs.', openSettings: 'Enter salary',
    title: '%s takes %s', min: '%d min', hm: '%d h %d min', hOnly: '%d h', days: '%s workdays', hoursDetail: 'About %s hours of pay', until: 'Saving from today, you’re there on %s', far: 'At this pace it takes more than %s years',
    thing: 'The item', yourHour: 'Your 1 hour', same: 'Same money', tryIt: 'Try: buy 3999', exTitle: '1 hour of work is about %s', exDetail: 'Type “buy 3999” to see the workdays', hour1: '1 hour of work', day1: '1 day of work', copy: 'Copy result',
    dfmt: '%d/%d', dfirst: '0', wd: ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat']
  },
  'ja': {
    capWork: '%sを買うには', thingIn: 'この品物',
    needTitle: '月給を入力すると、何日働けば足りるか分かります', needDetail: '設定で一度入力。この Mac の中だけに保存されます', needNote: '月給を入力したら「買う 3999」と打つと、何日分の勤務か出ます。', openSettings: '月給を入力',
    title: '%s ＝ 勤務 %s', min: '%d 分', hm: '%d 時間 %d 分', hOnly: '%d 時間', days: '%s 日', hoursDetail: '約 %s 時間分の給料', until: '今日から貯めると %s に届きます', far: 'このペースだと %s 年以上かかります',
    thing: 'この品物', yourHour: 'あなたの1時間', same: '同じ金額で', tryIt: '例：買う 3999', exTitle: '1時間働くと、だいたい %s', exDetail: '「買う 3999」と打つと何日分か分かります', hour1: '1時間分', day1: '1日分', copy: '結果をコピー',
    dfmt: '%d月%d日', dfirst: '0', wd: ['日', '月', '火', '水', '木', '金', '土']
  },
  'ko': {
    capWork: '%s 사려면', thingIn: '이 물건',
    needTitle: '월급을 입력하면 며칠 일해야 하는지 알 수 있어요', needDetail: '설정에서 한 번만 입력하세요. 이 Mac에만 저장돼요', needNote: '월급을 입력한 뒤 “buy 3999”라고 치면 며칠 치 근무인지 보여요.', openSettings: '월급 입력',
    title: '%s 은(는) %s 근무', min: '%d분', hm: '%d시간 %d분', hOnly: '%d시간', days: '%s일', hoursDetail: '약 %s시간 치 월급', until: '오늘부터 모으면 %s에 채워져요', far: '이 속도면 %s년 넘게 걸려요',
    thing: '이 물건', yourHour: '내 1시간', same: '같은 돈으로', tryIt: '예: buy 3999', exTitle: '1시간 일하면 대략 %s', exDetail: '“buy 3999”라고 치면 며칠 치인지 보여요', hour1: '1시간 근무', day1: '1일 근무', copy: '결과 복사',
    dfmt: '%d월 %d일', dfirst: '0', wd: ['일', '월', '화', '수', '목', '금', '토']
  },
  'de': {
    capWork: 'Für %s brauchst du', thingIn: 'das',
    needTitle: 'Gehalt eingeben, um die Arbeitszeit zu sehen', needDetail: 'Einmal in den Einstellungen eintragen; bleibt auf diesem Mac', needNote: 'Sobald das Gehalt eingetragen ist, zeigt „kaufen 3999“, wie viele Arbeitstage das kostet.', openSettings: 'Gehalt eingeben',
    title: '%s brauchen %s', min: '%d Min.', hm: '%d Std. %d Min.', hOnly: '%d Std.', days: '%s Arbeitstage', hoursDetail: 'Etwa %s Stunden Lohn', until: 'Wenn du ab heute sparst, reicht es am %s', far: 'In diesem Tempo dauert es über %s Jahre',
    thing: 'Der Artikel', yourHour: 'Deine 1 Stunde', same: 'Fürs gleiche Geld', tryIt: 'Probier: kaufen 3999', exTitle: '1 Stunde Arbeit entspricht etwa %s', exDetail: '„kaufen 3999“ zeigt die Arbeitstage', hour1: '1 Stunde Arbeit', day1: '1 Tag Arbeit', copy: 'Ergebnis kopieren',
    dfmt: '%d.%d.', dfirst: '1', wd: ['So', 'Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa']
  },
  'fr': {
    capWork: 'Pour %s, il faut', thingIn: 'cet article',
    needTitle: 'Saisissez votre salaire pour voir le temps de travail', needDetail: 'À renseigner une fois dans les réglages ; reste sur ce Mac', needNote: 'Une fois le salaire saisi, tapez « acheter 3999 » pour voir combien de jours de travail cela coûte.', openSettings: 'Saisir le salaire',
    title: '%s = %s', min: '%d min', hm: '%d h %d min', hOnly: '%d h', days: '%s jours de travail', hoursDetail: 'Environ %s heures de salaire', until: 'En épargnant dès aujourd’hui, vous y êtes le %s', far: 'À ce rythme, il faut plus de %s ans',
    thing: 'L’article', yourHour: 'Votre heure', same: 'Pour le même prix', tryIt: 'Essayez : acheter 3999', exTitle: '1 heure de travail vaut environ %s', exDetail: 'Tapez « acheter 3999 » pour voir les jours de travail', hour1: '1 heure de travail', day1: '1 jour de travail', copy: 'Copier le résultat',
    dfmt: '%d/%d', dfirst: '1', wd: ['dim.', 'lun.', 'mar.', 'mer.', 'jeu.', 'ven.', 'sam.']
  },
  'es': {
    capWork: 'Para comprar %s hacen falta', thingIn: 'este artículo',
    needTitle: 'Pon tu sueldo para ver cuánto trabajo cuesta', needDetail: 'Se rellena una vez en Ajustes y se queda en este Mac', needNote: 'Con el sueldo puesto, escribe «comprar 3999» y verás cuántos días de trabajo cuesta.', openSettings: 'Poner el sueldo',
    title: '%s equivalen a %s de trabajo', min: '%d min', hm: '%d h %d min', hOnly: '%d h', days: '%s días de trabajo', hoursDetail: 'Unas %s horas de sueldo', until: 'Ahorrando desde hoy, lo juntas el %s', far: 'A este ritmo hacen falta más de %s años',
    thing: 'El artículo', yourHour: 'Tu hora', same: 'Con el mismo dinero', tryIt: 'Prueba: comprar 3999', exTitle: '1 hora de trabajo equivale a %s', exDetail: 'Escribe «comprar 3999» para ver los días de trabajo', hour1: '1 hora de trabajo', day1: '1 día de trabajo', copy: 'Copiar resultado',
    dfmt: '%d/%d', dfirst: '1', wd: ['dom', 'lun', 'mar', 'mié', 'jue', 'vie', 'sáb']
  }
};

// 参照物：[价格（与薪资币种同单位的参考中值）, 中文单数, 中文复数, 英文单数, 英文复数]，价格升序。不写品牌、不写型号
var REFS = [
  [6, '一瓶水', '%d 瓶水', 'a bottle of water', '%d bottles of water'],
  [12, '一份早餐', '%d 份早餐', 'a breakfast', '%d breakfasts'],
  [18, '一杯奶茶', '%d 杯奶茶', 'a bubble tea', '%d bubble teas'],
  [25, '一杯咖啡', '%d 杯咖啡', 'a coffee', '%d coffees'],
  [35, '一份工作餐', '%d 份工作餐', 'a work lunch', '%d work lunches'],
  [50, '一张电影票', '%d 张电影票', 'a movie ticket', '%d movie tickets'],
  [70, '一顿一个人的火锅', '%d 顿一个人的火锅', 'a solo hotpot', '%d solo hotpots'],
  [90, '一次理发', '%d 次理发', 'a haircut', '%d haircuts'],
  [130, '一件 T 恤', '%d 件 T 恤', 'a T-shirt', '%d T-shirts'],
  [180, '一顿朋友聚餐', '%d 顿朋友聚餐', 'a dinner out with friends', '%d dinners out with friends'],
  [250, '一箱水果', '%d 箱水果', 'a box of fruit', '%d boxes of fruit'],
  [350, '一双跑鞋', '%d 双跑鞋', 'a pair of running shoes', '%d pairs of running shoes'],
  [450, '一次按摩', '%d 次按摩', 'a massage', '%d massages'],
  [600, '一张演唱会门票', '%d 张演唱会门票', 'a concert ticket', '%d concert tickets'],
  [900, '一次周边游', '%d 次周边游', 'a weekend getaway', '%d weekend getaways'],
  [1200, '一副好耳机', '%d 副好耳机', 'a good pair of headphones', '%d pairs of good headphones'],
  [1800, '一张跨城高铁往返票', '%d 张跨城高铁往返票', 'a round-trip train ticket', '%d round-trip train tickets'],
  [2500, '一台扫地机器人', '%d 台扫地机器人', 'a robot vacuum', '%d robot vacuums'],
  [3500, '一台平板电脑', '%d 台平板电脑', 'a tablet', '%d tablets'],
  [5000, '一部新手机', '%d 部新手机', 'a new phone', '%d new phones'],
  [7000, '一台轻薄本', '%d 台轻薄本', 'a thin laptop', '%d thin laptops'],
  [10000, '一次出境游', '%d 次出境游', 'an overseas trip', '%d overseas trips'],
  [16000, '一台二手小电动车', '%d 台二手小电动车', 'a used e-scooter', '%d used e-scooters'],
  [24000, '一年的合租房租', '%d 年的合租房租', 'a year of shared-flat rent', '%d years of shared-flat rent'],
  [60000, '一辆入门代步车的首付', '%d 辆入门代步车的首付', 'a down payment on a basic car', '%d down payments on basic cars'],
  [200000, '一辆入门家用车', '%d 辆入门家用车', 'an entry-level family car', '%d entry-level family cars'],
  [600000, '一套小户型的首付', '%d 套小户型的首付', 'a down payment on a small flat', '%d down payments on small flats']
];
var PHONE_PRICE = 5000;
var KEYWORDS = ['赚回来', '賺回來', '要上几天班', '要上多久班', '要上幾天班', 'earn back'];

function T(ctx) { return I18N[ctx.language] || I18N['en']; }
function sub(str) { var a = Array.prototype.slice.call(arguments, 1), i = 0; return str.replace(/%[ds]/g, function () { return String(a[i++]); }); }
function group(s) { return s.replace(/\B(?=(\d{3})+(?!\d))/g, ','); }
function money(cur, v, d) {
  var neg = v < 0 ? '-' : '', a = Math.abs(v).toFixed(d), p = a.split('.');
  return neg + cur + group(p[0]) + (p[1] !== undefined ? '.' + p[1] : '');
}
function isZh(ctx) { return ctx.language === 'zh-Hans' || ctx.language === 'zh-Hant'; }
var DAY = 86400000;
function dayAt(L, n) { return L.dayStart + n * DAY + 43200000; }
function fdate(tx, L) { var a = tx.dfirst === '1' ? [L.day, L.month] : [L.month, L.day]; return sub(tx.dfmt, a[0], a[1]) + ' ' + tx.wd[L.weekday]; }
function refName(r, n, ctx) { return isZh(ctx) ? (n >= 2 ? sub(r[2], n) : r[1]) : (n >= 2 ? sub(r[4], n) : r[3]); }

// 从一句话里认价格：「3999」「3,999 元」「3.5万」「2k」；只写 iPhone / 手机、没写价格（或只写了型号数字）时，用一部新手机的参考价
function parsePrice(s) {
  s = String(s || '').toLowerCase();
  var phone = /iphone|手机|手機|phone|新机/.test(s);
  var m = /(\d[\d,]*(?:\.\d+)?)\s*(万|萬|w|千|k)?/.exec(s);
  var v = 0;
  if (m) {
    v = parseFloat(m[1].replace(/,/g, ''));
    var u = m[2];
    if (u === '万' || u === '萬' || u === 'w') v *= 10000; else if (u === '千' || u === 'k') v *= 1000;
  }
  if (phone && !(v >= 100)) return { price: PHONE_PRICE, phone: true };
  if (v > 0 && v < 1e9) return { price: v, phone: false };
  return null;
}

function calc(ctx) {
  var p = ctx.workProfile.get();
  if (!p) return null;
  var paid = (p.endMinute - p.startMinute) * 60 - (p.lunchStart === null ? 0 : (p.lunchEnd - p.lunchStart) * 60);
  var paidH = paid / 3600;
  if (!(paidH > 0)) return null;
  var daily = p.monthlySalary > 0 ? p.monthlySalary / p.workdaysPerMonth : p.hourlyWage * paidH;
  return { cur: p.currency, daily: daily, hourly: daily / paidH, paidH: paidH };
}

function durText(tx, hours, paidH) {
  if (hours < 1) return sub(tx.min, Math.max(1, Math.round(hours * 60)));
  if (hours < paidH) {
    var h = Math.floor(hours), m = Math.round((hours - h) * 60);
    if (m === 60) { h++; m = 0; }
    return m ? sub(tx.hm, h, m) : sub(tx.hOnly, h);
  }
  var d = hours / paidH;
  return sub(tx.days, d >= 100 ? String(Math.round(d)) : String(Math.round(d * 10) / 10));
}

// 从今天开始（今天算一天）数第 n 个上班日是哪天；找不到（超过三年）返回 null
function nthWorkday(ctx, L, n) {
  var cnt = 0;
  for (var i = 0; i < 1100; i++) {
    if (ctx.calendar.isWorkday(dayAt(L, i))) { cnt++; if (cnt >= n) return i; }
  }
  return null;
}

// 最大的、价格不超过 amount 的参照物（没有 = null）；maxCount：份数上限，免得出现「1234 瓶水」
function biggestRef(amount) {
  var best = null;
  for (var i = 0; i < REFS.length; i++) if (REFS[i][0] <= amount) best = REFS[i];
  return best;
}

function result(c, price, ctx) {
  var tx = T(ctx), L = ctx.local(ctx.now);
  var hours = price / c.hourly;
  var out = { price: price, hours: hours, dur: durText(tx, hours, c.paidH), dateText: '', far: false, years: 0 };
  var days = hours / c.paidH;
  var n = Math.max(1, Math.ceil(days - 1e-9));
  var idx = nthWorkday(ctx, L, n);
  if (idx === null) { out.far = true; out.years = Math.max(3, Math.floor(days / 250)); }
  else out.dateText = fdate(tx, ctx.local(dayAt(L, idx)));
  return out;
}

function priceText(c, price) { return money(c.cur, price, price === Math.floor(price) ? 0 : 2); }

function remembered(ctx) { var q = ctx.store.get('q'); var v = q === null ? 0 : parseFloat(q); return v > 0 ? v : 0; }

function answer(query, ctx) {
  var tx = T(ctx), c = calc(ctx);
  if (!c) return [{ title: tx.needTitle, detail: tx.needDetail, copy: '', opens: true }];
  var pr = parsePrice(query);
  var q = String(query || '').toLowerCase().replace(/^\s+|\s+$/g, '');
  if (pr && pr.phone && !/班|多久|几天|幾天|work|long|days|earn/.test(q)) return [];      // 「手机壳」这类不是在问要上几天班
  if (!pr) {
    if (KEYWORDS.indexOf(q) < 0) return [];                                               // 「买菜」这类只是撞上了前缀
    var r = biggestRef(c.hourly);
    var ex = r ? refName(r, Math.floor(c.hourly / r[0]), ctx) : '';
    return [{ title: ex ? sub(tx.exTitle, ex) : tx.tryIt, detail: tx.exDetail, copy: '', opens: true }];
  }
  var cur = String(pr.price);
  if (ctx.store.get('q') !== cur) ctx.store.set('q', cur);      // 回车打开小窗时，小窗接着算这一个价格
  var o = result(c, pr.price, ctx);
  var title = sub(tx.title, priceText(c, pr.price), o.dur);
  var tail = o.far ? sub(tx.far, o.years) : sub(tx.until, o.dateText);
  return [{ title: title, detail: sub(tx.hoursDetail, Math.round(o.hours * 10) / 10) + ' · ' + tail, copy: title, opens: true }];
}

function render(values, ctx) {
  var tx = T(ctx), c = calc(ctx);
  if (!c) {
    return { title: '', blocks: [
      { type: 'note', text: tx.needNote },
      { type: 'button', action: 'open-settings', text: tx.openSettings }
    ] };
  }
  var pr = parsePrice(values && values.price !== undefined ? values.price : '');
  var price = pr ? pr.price : remembered(ctx);
  var blocks = [];
  if (!(price > 0)) {
    // 没有价格：说一小时、一天班各约等于什么
    var h = biggestRef(c.hourly), d = biggestRef(c.daily);
    blocks.push({ type: 'hero', text: h ? refName(h, Math.floor(c.hourly / h[0]), ctx) : tx.hour1, caption: tx.hour1, tone: 'accent' });
    if (d) blocks.push({ type: 'note', text: tx.day1 + ' ≈ ' + refName(d, Math.floor(c.daily / d[0]), ctx), tone: 'accent' });
    blocks.push({ type: 'note', text: tx.tryIt });
    return { title: '', blocks: blocks };
  }
  var o = result(c, price, ctx);
  blocks.push({ type: 'hero', text: o.dur, caption: sub(tx.capWork, pr && pr.phone ? refName(biggestRef(PHONE_PRICE), 1, ctx) : tx.thingIn), tone: 'accent' });
  blocks.push({ type: 'note', text: o.far ? sub(tx.far, o.years) : sub(tx.until, o.dateText), tone: 'accent' });
  blocks.push({ type: 'row', label: tx.thing, text: priceText(c, price), sensitive: true });
  blocks.push({ type: 'row', label: tx.yourHour, text: money(c.cur, c.hourly, 2), sensitive: true });
  var items = [];
  for (var i = 0; i < REFS.length && items.length < 3; i++) {       // 从便宜的往上找：前三个「份数在 3 到 300 之间」的（222 杯奶茶比 3 副耳机更有画面）
    var n = Math.floor(price / REFS[i][0]);
    if (n >= 3 && n <= 300) items.push(refName(REFS[i], n, ctx));
  }
  if (items.length) {
    blocks.push({ type: 'divider' });
    blocks.push({ type: 'note', text: tx.same });
    blocks.push({ type: 'list', items: items });
  }
  blocks.push({ type: 'button', action: 'copy', text: tx.copy, payload: sub(tx.title, priceText(c, price), o.dur) });
  return { title: '', blocks: blocks };
}
