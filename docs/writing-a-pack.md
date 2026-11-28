# 怎么写一个 Zapthen 小工具（工具包）

> 一个工具包 = 一份清单（`pack.json`）+ 一段 JavaScript（`main.js`）+ 测试向量（`tests.json`）。逻辑在线更新，界面由 App 原生画。

## 一、目录与文件

```
packs/<id>/
  pack.json    清单
  main.js      逻辑（ES2020，单文件，没有 import）
  tests.json   测试向量（发布前必跑）
```

线上：`https://dl.zapthen.com/packs/index.json`（目录）、`index.json.sig`（Ed25519 签名）、`<id>-<version>.zip`（只含上面三个文件）。
App 里：`~/Library/Application Support/Zapthen/Packs/<id>/<version>/`，保留最新两版。

## 二、pack.json

容错解码：缺字段有默认、类型不对的字段当没写、未知字段忽略；只有 `id` / `version` 不合格才整份作废。多语言文字可以写成一个字符串（所有语言共用）或 `{"zh-Hans":…, "en":…}`；**发布前的检查要求八语齐全**（zh-Hans / zh-Hant / en / ja / ko / de / fr / es）。

| 字段 | 说明 |
|---|---|
| `id` | 小写字母 / 数字 / 连字符，≤32；命令 id 是 `pack.<id>.open` |
| `version` | `1.0.0`；同一版本发布后不许换内容（升版本号再发） |
| `api` | 运行时接口版本，现在是 1；高于 App 支持的不加载 |
| `minApp` | 最低 App 版本，如 `0.53.0` |
| `title` / `subtitle` / `aliases[]` | 名字、一句话、搜索别名（多语言文字） |
| `icon` | `{ "path": "<64×64 画布的 SVG path，支持 M L H V C Q Z>", "tint": "quotes" }`；底色取内置分类色（calc / quotes / dateTime / health / …） |
| `triggers` | `{ "keyword": [...], "prefix": [...], "pinyin": [...] }`：面板口令。`keyword` 整句等于其一；`prefix` 前缀（`answer` 收到剥掉前缀的部分）；`pinyin` 拼音首字母 / 全拼 |
| `surfaces` | 用到哪些界面：`row`（面板一行）、`form`（小工具窗口）、`live`（实时卡）、`readout`（菜单读数）、`share`（分享图） |
| `capabilities` | 要用的桥接能力（第四节）；没声明的一碰就抛异常 |
| `fetch.allow` | 允许连的域名（只在声明了 `fetch` 时有效，只许 https，域名或其子域） |
| `refresh` | 实时卡刷新间隔，秒，最短 1；面板关着、锁屏、睡眠时停 |
| `settings[]` / `inputs[]` | 字段：`{ id, kind(number/text/time/date/choice/multiline), label, suffix, placeholder, default, choices[], required }`。`settings` 是用户填一次的（存本机，不进遥测、不上传），`inputs` 是每次用时填的 |
| `defaultOn` | 目录里没覆盖时，包开关的默认值 |

## 三、main.js 的入口

纯函数，输入输出都是 JSON。时间一律取 `ctx.now`（毫秒），随机一律取 `ctx.random(seed)`——**发布前的检查会拒绝 `Date.now` / `new Date()` / `Math.random` / `eval` / `fetch(` / `console` / `import` / `setTimeout`**。

```js
function answer(query, ctx) { return [{ title, detail, copy, opens }] }   // 面板一句话：0～3 行；opens=false 时回车不开卡
function render(values, ctx) { return { title, blocks: [...] } }           // 实时卡 / 窗口：界面块
function readout(values, ctx) { return { title, value, tone } }            // 可选：菜单读数；返回 null = 不显示
function action(name, values, ctx) { return { blocks: [...] } }            // 可选：有状态的动作（见下）；返回 null = 宿主重新算一次 render
```

`values` = `inputs` 的当前值，加 `nonce`（点过几次）和 `event`（`reroll`）。可选地导出 `var I18N = { 'zh-Hans': {...}, en: {...}, ... }`：发布前的检查会核对八种语言的键一致、无空值。

### 有状态的动作

块（`button` / `tap`）带一个 `name`，点下去宿主调 `action(name, values, ctx)`，用返回的块直接换掉当前画面；之后每次刷新 `render` 都能读到 `ctx.store` 里写过的东西。例：带薪如厕——`action('start')` 里 `ctx.store.set('t0', String(ctx.now))`，`render` 里读 `t0` 出「这趟赚了 ¥x」，`action('stop')` 里清掉 `t0` 并返回一句结论。

## 四、能力（capabilities）

默认就有：`ctx.now`、`ctx.timeZone`、`ctx.language`、`ctx.settings`（本包 `settings` 的值，已补默认值）、`ctx.random(seed)`、`ctx.local(ms)`（返回 `{year, month, day, hour, minute, second, weekday(0=周日), dayStart, daysInMonth, offset}`，按用户时区）。

| 能力 | 接口 | 说明 |
|---|---|---|
| `calendar` | `ctx.calendar.isWorkday(ms)`、`.holiday(ms)` → `{name,isOff}` 或 null | 节假日与调休表（`HolidayTable`） |
| `workProfile` | `ctx.workProfile.get()` → `{monthlySalary, hourlyWage, workdaysPerMonth, startMinute, endMinute, lunchStart, lunchEnd, currency}` 或 **null** | **共用的「工作档案」**：用户在 设置 → 小工具 → 趣味与在线小工具 → 最上面一次填好，所有包读同一份（月薪 / 时薪、计薪天数、上下班、午休、币种；下班、午休没填时取「健康提醒」里设的钟点，再没有就是 18:00 与 12:00–13:00）。月薪、时薪都没填时是 null，包自己出一句「先填一下月薪」+ `{type:'button', action:'open-settings'}`。只读，不进遥测 |
| `meetings` | `ctx.meetings.today()` → `[{start, end, attendees}]`（毫秒）或 **null** | 今天的会议，**只给开始、结束、参会人数**（没有标题、人名、地点）。只在日历读取权限**已经**给过时才有，否则 null——包永远不触发权限请求 |
| `rates` | `ctx.rates.get(code)`（每美元合多少）、`.convert(amount, from, to)` | 汇率表 |
| `store` | `ctx.store.get/set/remove/keys` | 本包私有键值，**单包 ≤64 KB**（键+值的字节数），超了 `set` 返回 false 且不写；原子写；`action` 和 `render` 里都能写 |
| `fetch` | `ctx.fetch.get(url)` → 已缓存的文字或 null | 只读 GET，只许 `fetch.allow` 里的 https 域名，经 DataSourceClient（缓存、退避、超时 8 秒）。JS 里没有 await：第一次返回 null 并让宿主去取，下次调用就有了 |

碰不到的：文件、剪贴板（复制由原生按钮做）、进程、AppleScript、网络（除 `fetch`）、其他包的存储。表里没有的能力，先改运行时（发版），不许在包里绕。

## 五、界面块词表

包只能用这些，字号 / 颜色 / 间距由原生定；颜色只收语义色 `neutral / positive / negative / accent / muted`。一次最多 40 块，每段文字最多 500 字。

| type | 字段 |
|---|---|
| `hero` | `text`（大数字）、`unit`、`caption`、`tone` |
| `row` | `label`、`text`、`tone` |
| `progress` | `label`、`value`（0～1）、`caption`（默认百分比）、`tone` |
| `list` | `items[]`（≤20） |
| `note` | `text`（小灰字） |
| `button` | `text`、`action`：`copy`（复制 `payload`）/ `reroll` / `open-settings`；或带 `name` 调 `action()` |
| `tap` | `text`、`payload`（点一下飘出的字，减弱动态效果时不飘）、`name`（可选） |
| `divider` | — |

**通用字段**
- `sensitive: true`（任何块）：金额类内容。**分享图默认打码**（`text` / `items` 里的数字换成「•」，货币符号和小数点留着，如 `¥86.21` → `¥••.••`），实时卡不受影响；打码做在渲染层，所有包共用，不要自己在 JS 里打码。包在 `settings` 里声明 `{ "id": "showAmountsInShare", "kind": "choice", "default": "no", "choices": [no, yes] }`，用户选 yes 才露；不声明开关的包永远打码。金额类包（赚回来换算、带薪如厕、会议成本…）必须给金额块标 `sensitive`，只露换算句、进度、时长这类不泄露收入的东西。
- `note` 带语义色（`tone: 'accent'` 等）= 一句要被看见的话（趣味换算）：实时卡上加粗放大，分享图上更大；不带色是小灰字。趣味换算句紧跟 `hero`，不是金额，打码时照常露出。
- 发布带新渲染字段的包时，`minApp` 写到认得这个字段的 App 版本（如 `sensitive` 起是 0.53.1），更老的 App 继续用老版本，不会把没打码的图发出去。

## 六、熔断

发布前的检查里单次 >20 ms 拒发；运行时每次调用计时：>150 ms 记一次慢，连续 3 次或单次 >2 s（调用方不再等）当场停用该包、上报 `pack_error`、设置页显示「这个工具出了点问题，已暂停」+「再试一次」；连续 5 次异常也停用。新装的版本出事时自动退回上一版（磁盘上留着）。一包一个 JSContext、一个 VM、一条队列，主线程只拿结果；JavaScriptCore 的执行时限（3 秒）收回死循环的线程。
