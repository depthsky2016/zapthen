// 今天吃什么 · 工具包 what-to-eat 1.0.0
// 早 / 午 / 晚 / 饮品四档的菜单，按忌口过滤，最近 7 次不重复；「再抽一个」换一个；分享图是抽中的那一行。
// 菜单是中文饮食，只在中文界面出现（其他语言只显示一句说明）。用到的能力：store（最近吃过 + 今天抽中的）。
// 条目写法：名字|适用餐次|标记。餐次 b 早 l 午 d 晚 k 饮品；标记 s 辣、v 素、f 海鲜（没有标记 = 荤、不辣）

var I18N = {
  'zh-Hans': { onlyZh: '这个小工具的菜单是中文饮食，只在中文界面里使用' },
  'zh-Hant': { onlyZh: '這個小工具的菜單是中文飲食，只在中文介面裡使用' },
  'en': { onlyZh: 'This tool’s menu is Chinese cuisine and only works in the Chinese interface' },
  'ja': { onlyZh: 'このツールのメニューは中華料理で、中国語の画面でのみ使えます' },
  'ko': { onlyZh: '이 도구의 메뉴는 중국 음식이라 중국어 화면에서만 쓸 수 있어요' },
  'de': { onlyZh: 'Die Speisekarte dieses Tools ist chinesische Küche und funktioniert nur in der chinesischen Oberfläche' },
  'fr': { onlyZh: 'Le menu de cet outil est de la cuisine chinoise, utilisable seulement avec l’interface chinoise' },
  'es': { onlyZh: 'El menú de esta herramienta es de cocina china y solo funciona con la interfaz en chino' }
};

var DISHES = [
  // 早
  '豆浆油条|b|v', '煎饼果子|b|', '小笼包配豆浆|b|', '肠粉|b|f', '生煎包|b|', '鲜肉馄饨|b|', '手抓饼加蛋|b|', '鸡蛋灌饼|b|', '粢饭团|b|', '皮蛋瘦肉粥|b|', '热干面|b|',
  '豆腐脑配油条|b|v', '胡辣汤配包子|b|s', '三明治加牛奶|b|', '吐司煎蛋|b|', '蛋饼加豆浆|b|', '小米粥配咸菜|b|v', '烧麦|b|', '糯米鸡|b|', '菜包配粥|b|v',
  '烤红薯加牛奶|b|v', '燕麦粥加水煮蛋|b|', '锅贴|b|', '蒸饺加小米粥|b|', '葱油饼配豆浆|b|v',
  // 午
  '兰州拉面|l|', '黄焖鸡米饭|l|', '麻辣烫|l|s', '蒸饺配拌面|l|', '卤肉饭|l|', '牛肉面|l|', '重庆小面|l|s', '酸辣粉|l|sv', '螺蛳粉|l|s', '三鲜水饺|l|f', '蛋炒饭|l|',
  '煲仔饭|l|', '麻辣香锅|l|s', '酸菜鱼饭|l|sf', '回锅肉盖饭|l|s', '宫保鸡丁饭|l|s', '鱼香肉丝饭|l|s', '番茄炒蛋盖饭|l|v', '青椒肉丝盖饭|l|s', '日式咖喱饭|l|',
  '寿司拼盘|l|f', '轻食沙拉|l|v', '肉夹馍配凉皮|l|', '过桥米线|l|', '云吞面|l|f', '烧鸭饭|l|', '叉烧饭|l|', '海南鸡饭|l|', '炸酱面|l|', '刀削面|l|',
  '油泼面|l|sv', '土豆牛腩饭|l|', '地三鲜盖饭|l|v', '清炒时蔬配米饭|l|v', '菌菇汤面|l|v', '韩式拌饭|l|s', '汉堡配薯条|l|', '披萨加例汤|l|', '干拌馄饨|l|', '咖喱鸡肉饭|l|s',
  '虾仁炒饭|l|f', '素菜便当|l|v',
  // 晚
  '火锅|d|s', '韩式烤肉|d|', '烧烤|d|s', '小龙虾|d|sf', '清蒸鱼|d|f', '红烧肉配米饭|d|', '糖醋排骨|d|', '红烧鸡翅|d|', '烤鱼|d|sf', '菌菇鸡汤配青菜|d|', '涮羊肉|d|',
  '家常炒菜两个配米饭|d|', '牛排配意面|d|', '寿喜烧|d|', '日式拉面|d|', '酸汤肥牛|d|s', '海鲜粥|d|f', '铁板烧|d|', '酸菜白肉锅|d|', '羊肉汤配烧饼|d|', '番茄牛腩煲|d|',
  '豆腐煲|d|v', '清汤素火锅|d|v', '蒸蛋配炒青菜|d|v', '回家煮一碗面|d|', '饺子|d|', '麻婆豆腐配米饭|d|s', '干锅花菜|d|sv', '白灼虾配青菜|d|f', '砂锅粥|d|',
  '关东煮|d|', '炒河粉|d|', '烤冷面|d|s', '泡面加蛋|d|', '炸鸡配气泡水|d|',
  // 饮品（都算素）
  '奶茶|k|v', '美式咖啡|k|v', '拿铁|k|v', '冰美式|k|v', '柠檬茶|k|v', '酸梅汤|k|v', '豆浆|k|v', '鲜榨橙汁|k|v', '气泡水|k|v', '绿茶|k|v', '红茶|k|v', '乌龙茶|k|v',
  '椰子水|k|v', '酸奶|k|v', '一杯热水|k|v', '燕麦拿铁|k|v', '杨枝甘露|k|v', '红豆沙|k|v', '蜂蜜柚子茶|k|v', '菊花茶|k|v', '青柠气泡水|k|v', '热巧克力|k|v'
];
var COMMENTS = {
  b: ['先吃了再开工，别空着肚子进会议室。', '今天的早饭已经替你定了，不用再纠结。', '吃完这个，上午的活能顺一点。'],
  l: ['中午就它了，吃完记得起来走两步。', '别在外卖页面里转圈了，就这个。', '今天的午饭定了，剩下的时间留给午休。'],
  d: ['晚饭定了，下班路上就能开始期待。', '今天辛苦了，晚饭就吃这个。', '就这个，吃完早点休息。'],
  k: ['喝这个，下午才有精神。', '这杯定了，别忘了多喝水。', '就这杯，不用再选了。']
};
var MEAL_NAME = { b: '早饭', l: '午饭', d: '晚饭', k: '饮品' };
var MEAL_CAPTION = { b: '早上吃这个', l: '中午吃这个', d: '晚上吃这个', k: '来一杯这个' };
var MEAL_TITLE = { b: '早上吃', l: '中午吃', d: '晚上吃', k: '喝' };

function T(ctx) { return I18N[ctx.language] || I18N['en']; }
function isZh(ctx) { return ctx.language === 'zh-Hans' || ctx.language === 'zh-Hant'; }

function parseDish(s) { var p = s.split('|'); return { name: p[0], meals: p[1], spicy: p[2].indexOf('s') >= 0, veg: p[2].indexOf('v') >= 0, sea: p[2].indexOf('f') >= 0 }; }

function mealFromText(q) {
  q = String(q || '');
  if (/早饭|早餐|早上|早点|吃早/.test(q)) return 'b';
  if (/午饭|午餐|中午|中饭|吃午/.test(q)) return 'l';
  if (/晚饭|晚餐|晚上|夜宵|宵夜|吃晚/.test(q)) return 'd';
  if (/喝|饮|奶茶|咖啡|茶/.test(q)) return 'k';
  return '';
}
function mealByClock(L) { var h = L.hour; return h < 4 ? 'd' : h < 10 ? 'b' : h < 15 ? 'l' : h < 17 ? 'k' : 'd'; }

function allowed(d, diet) {
  if (d.meals !== 'k') {
    if (diet === 'veg' && !d.veg) return false;
    if ((diet === 'noSpicy' || diet === 'noSpicySeafood') && d.spicy) return false;
    if ((diet === 'noSeafood' || diet === 'noSpicySeafood') && d.sea) return false;
  }
  return true;
}

function dayKey(L) { return String(L.year * 10000 + L.month * 100 + L.day); }
function history(ctx) { var h = ctx.store.get('h'); return h ? h.split('|') : []; }
function readCur(ctx) { var c = ctx.store.get('cur'); if (!c) return null; var p = c.split('|'); return p.length === 3 ? { key: p[0], nonce: parseInt(p[1], 10) || 0, dish: p[2] } : null; }

function choose(ctx, L, meal, nonce, diet, hist, current) {
  var pool = [];
  for (var i = 0; i < DISHES.length; i++) {
    var d = parseDish(DISHES[i]);
    if (d.meals === meal && allowed(d, diet)) pool.push(d);
  }
  var fresh = pool.filter(function (d) { return hist.indexOf(d.name) < 0; });
  if (fresh.length === 0) fresh = pool.filter(function (d) { return d.name !== current; });
  if (fresh.length === 0) fresh = pool;
  if (fresh.length === 0) return null;
  var r = ctx.random(dayKey(L) + ':' + meal + ':' + nonce + '|' + hist.slice(0, 3).join(','));
  return fresh[Math.min(fresh.length - 1, Math.floor(r * fresh.length))];
}

function tagText(d) { var t = []; if (d.spicy) t.push('辣'); if (d.veg && d.meals !== 'k') t.push('素'); if (d.sea) t.push('含海鲜'); return t.length ? t.join(' · ') : (d.meals === 'k' ? '' : '不辣'); }
function find(name) { for (var i = 0; i < DISHES.length; i++) { var d = parseDish(DISHES[i]); if (d.name === name) return d; } return null; }

// 面板那一行：今天（这个餐次）已经抽中过就沿用，没有就算一个但不记账（回车打开小窗时才记）
function answer(query, ctx) {
  if (!isZh(ctx)) return [];
  var L = ctx.local(ctx.now), explicit = mealFromText(query), meal = explicit || mealByClock(L);
  var hint = meal + '|' + ctx.now;
  var old = ctx.store.get('q');
  if (!old || old.split('|')[0] !== meal || ctx.now - parseInt(old.split('|')[1], 10) > 300000) ctx.store.set('q', hint);   // 回车打开的小窗接着用这个餐次（5 分钟内有效）
  var cur = readCur(ctx), dish = null;
  if (cur && cur.key === dayKey(L) + ':' + meal) dish = find(cur.dish);
  if (!dish) dish = choose(ctx, L, meal, 0, ctx.settings.diet, history(ctx), '');
  if (!dish) return [];
  var tags = tagText(dish);
  var title = MEAL_TITLE[meal] + '：' + dish.name;
  return [{ title: title, detail: (tags ? tags + ' · ' : '') + '回车打开，可以再抽一个、生成分享图', copy: '今天' + MEAL_TITLE[meal] + dish.name, opens: true }];
}

function render(values, ctx) {
  var tx = T(ctx);
  if (!isZh(ctx)) return { title: '', blocks: [{ type: 'note', text: tx.onlyZh }] };
  var L = ctx.local(ctx.now), key = dayKey(L);
  var meal = values && (values.meal === 'b' || values.meal === 'l' || values.meal === 'd' || values.meal === 'k') ? values.meal : '';
  if (!meal) {
    var q = ctx.store.get('q');
    if (q && ctx.now - parseInt(q.split('|')[1], 10) <= 300000) meal = q.split('|')[0];
  }
  if (!meal) meal = mealByClock(L);
  var diet = ctx.settings.diet, hist = history(ctx), cur = readCur(ctx), dish = null, nonce = 0;
  var k2 = key + ':' + meal;
  if (values && values.event === 'reroll') {
    nonce = cur && cur.key === k2 ? cur.nonce + 1 : 1;
    dish = choose(ctx, L, meal, nonce, diet, hist, cur ? cur.dish : '');
  } else if (cur && cur.key === k2) {
    dish = find(cur.dish); nonce = cur.nonce;
  }
  if (!dish) { dish = choose(ctx, L, meal, nonce, diet, hist, ''); }
  if (!dish) return { title: '', blocks: [{ type: 'note', text: '按这个忌口，菜单里没有合适的，换一个忌口试试。' }] };
  if (!cur || cur.key !== k2 || cur.dish !== dish.name) {
    ctx.store.set('cur', k2 + '|' + nonce + '|' + dish.name);
    var nh = [dish.name].concat(hist.filter(function (n) { return n !== dish.name; })).slice(0, 7);
    ctx.store.set('h', nh.join('|'));
    hist = nh;
  }
  var cm = COMMENTS[meal];
  var blocks = [
    { type: 'hero', text: dish.name, caption: MEAL_CAPTION[meal], tone: 'accent' },
    { type: 'note', text: cm[Math.min(cm.length - 1, Math.floor(ctx.random(key + meal + dish.name) * cm.length))], tone: 'accent' }
  ];
  var tags = tagText(dish);
  if (tags) blocks.push({ type: 'row', label: '口味', text: tags });
  var recent = hist.filter(function (n) { return n !== dish.name; }).slice(0, 4);
  if (recent.length) blocks.push({ type: 'row', label: '最近吃过', text: recent.join('、') });
  blocks.push({ type: 'button', action: 'reroll', text: '再抽一个' });
  blocks.push({ type: 'button', action: 'copy', text: '复制', payload: '今天' + MEAL_TITLE[meal] + dish.name });
  return { title: '', blocks: blocks };
}
