import XCTest
@testable import NextStepKit

/// 0.22.0 H1：句式语料表。每个工具 30 句真实说法（含 5 句反例），表驱动；输出覆盖率数字写进卡 22。
/// 正例：必须识别成指定工具，且列出的字段值一致（answer 另列的，答案文字也要一致）；反例：不能被任何工具认走。
final class Card22CorpusTests: XCTestCase {
    let tz = TimeZone(identifier: "Asia/Shanghai")!
    /// 2026-10-29 12:00（周四，北京时间）
    var ctx: ToolContext {
        var c = Calendar(identifier: .gregorian); c.timeZone = tz
        return ToolContext(now: c.date(from: DateComponents(year: 2026, month: 10, day: 29, hour: 12))!, timeZone: tz, rates: .bundled, holidays: .bundled, language: "zh-Hans")
    }

    struct Case { let q: String; let tool: ToolID?; let v: [String: String]; let answer: String? }
    func p(_ q: String, _ t: ToolID, _ v: [String: String] = [:], answer: String? = nil) -> Case { Case(q: q, tool: t, v: v, answer: answer) }
    func n(_ q: String) -> Case { Case(q: q, tool: nil, v: [:], answer: nil) }

    // MARK: 语料

    var fx: [Case] { [
        p("100美元换多少人民币", .fx, ["amount": "100", "from": "USD", "to": "CNY"]),
        p("100港币合多少人民币", .fx, ["amount": "100", "from": "HKD", "to": "CNY"]),
        p("100美元兑多少人民币", .fx, ["amount": "100", "from": "USD", "to": "CNY"]),
        p("100美元兑换多少人民币", .fx, ["amount": "100", "from": "USD", "to": "CNY"]),
        p("100美元能换多少人民币", .fx, ["amount": "100", "from": "USD", "to": "CNY"]),
        p("人民币100换美元", .fx, ["amount": "100", "from": "CNY", "to": "USD"]),
        p("100块", .fx, ["amount": "100", "from": "CNY", "to": "USD"]),
        p("100 usd to cny", .fx, ["amount": "100", "from": "USD", "to": "CNY"]),
        p("100美元等于多少人民币", .fx, ["amount": "100", "from": "USD", "to": "CNY"]),
        p("$100", .fx, ["amount": "100", "from": "USD", "to": "CNY"]),
        p("1万日元", .fx, ["amount": "10000", "from": "JPY", "to": "CNY"]),
        p("一万日元换人民币", .fx, ["amount": "10000", "from": "JPY", "to": "CNY"]),
        p("五百欧元多少人民币", .fx, ["amount": "500", "from": "EUR", "to": "CNY"]),
        p("3千美元", .fx, ["amount": "3000", "from": "USD", "to": "CNY"]),
        p("1,234 USD to CNY", .fx, ["amount": "1234", "from": "USD", "to": "CNY"]),
        p("帮我算一下100欧元等于多少人民币", .fx, ["amount": "100", "from": "EUR", "to": "CNY"]),
        p("100欧元大概多少钱", .fx, ["amount": "100", "from": "EUR", "to": "CNY"]),
        p("换算100英镑", .fx, ["amount": "100", "from": "GBP", "to": "CNY"]),
        p("100 euros in dollars", .fx, ["amount": "100", "from": "EUR", "to": "USD"]),
        p("20万日元换成人民币", .fx, ["amount": "200000", "from": "JPY", "to": "CNY"]),
        p("5000日元多少人民币", .fx, ["amount": "5000", "from": "JPY", "to": "CNY"]),
        p("100 美金", .fx, ["amount": "100", "from": "USD", "to": "CNY"]),
        p("100刀换人民币", .fx, ["amount": "100", "from": "USD", "to": "CNY"]),
        p("港币500 换 人民币", .fx, ["amount": "500", "from": "HKD", "to": "CNY"]),
        p("请问100美元换成人民币是多少", .fx, ["amount": "100", "from": "USD", "to": "CNY"]),
        n("100"), n("100 m"), n("美元"), n("房贷"), n("100 美元 转 美元"),
    ] }

    var date: [Case] { [
        p("到元旦几天", .date, ["mode": "between", "to": "2027-01-01"]),
        p("距离国庆还有几天", .date, ["mode": "between", "to": "2027-10-01"]),
        p("离春节还有多久", .date, ["mode": "between", "to": "2027-02-06"]),
        p("2026-12-25 距今", .date, ["mode": "between", "to": "2026-12-25"]),
        p("3月8日到6月1日", .date, ["mode": "between", "from": "2026-03-08", "to": "2026-06-01"]),
        p("今天+90天", .date, ["mode": "add", "n": "90", "unit": "day", "dir": "after"]),
        p("100天前是几号", .date, ["mode": "add", "n": "100", "unit": "day", "dir": "before"]),
        p("90天后", .date, ["mode": "add", "n": "90", "unit": "day", "dir": "after"]),
        p("3个月后", .date, ["mode": "add", "n": "3", "unit": "month", "dir": "after"]),
        p("2周后", .date, ["mode": "add", "n": "2", "unit": "week", "dir": "after"]),
        p("100 days ago", .date, ["mode": "add", "n": "100", "dir": "before"]),
        p("in 90 days", .date, ["mode": "add", "n": "90", "dir": "after"]),
        p("2026-10-29 + 100天", .date, ["mode": "add", "n": "100", "dir": "after"]),
        p("今天减3个月", .date, ["mode": "add", "n": "3", "unit": "month", "dir": "before"]),
        p("元旦还有几天", .date, ["mode": "between", "to": "2027-01-01"]),
        p("2026-01-01 到 2026-10-29", .date, ["mode": "between", "from": "2026-01-01", "to": "2026-10-29"]),
        p("days until dec 25", .date, ["mode": "between", "to": "2026-12-25"]),
        p("三天后", .date, ["mode": "add", "n": "3", "unit": "day", "dir": "after"]),
        p("一百天前是几号", .date, ["mode": "add", "n": "100", "unit": "day", "dir": "before"]),
        p("两周后", .date, ["mode": "add", "n": "2", "unit": "week", "dir": "after"]),
        p("三个月前", .date, ["mode": "add", "n": "3", "unit": "month", "dir": "before"]),
        p("十天后是星期几", .date, ["mode": "add", "n": "10", "unit": "day", "dir": "after"]),
        p("2026-09-28到2026-10-12有多少个工作日", .date, ["mode": "between", "workdays": "1"]),
        p("圣诞节还有多少天", .date, ["mode": "between", "to": "2026-12-25"]),
        p("距离2027年春节还有几天", .date, ["mode": "between", "to": "2027-02-06"]),
        n("100"), n("hello"), n("今天"), n("明天吃什么"), n("abc 到 def"),
    ] }

    var mortgage: [Case] { [
        p("房贷 300万 30年 3.5%", .mortgage, ["amount": "300", "years": "30", "crate": "3.5"], answer: "13,471.34 元/月"),
        p("贷款300万30年月供", .mortgage, ["amount": "300", "years": "30"]),
        p("商贷 200万 20年 等额本金", .mortgage, ["amount": "200", "years": "20", "method": "principal"]),
        p("公积金 100万 30年", .mortgage, ["type": "fund", "amount": "100", "years": "30"]),
        p("mortgage 500000 30 years 6%", .mortgage, ["amount": "50", "years": "30", "crate": "6"]),
        p("按揭 1.2亿 30年", .mortgage, ["amount": "12000", "years": "30"]),
        p("组合贷 商贷100万 公积金50万 30年", .mortgage, ["type": "combo", "camount": "100", "famount": "50", "years": "30"]),
        p("房贷三百万三十年利率3.5", .mortgage, ["amount": "300", "years": "30", "crate": "3.5"]),
        p("月供8000能贷多少", .mortgage, ["goal": "amount", "payment": "8000"]),
        p("月供 8000", .mortgage, ["goal": "amount", "payment": "8000"]),
        p("月供一万能贷多少 30年 3.5%", .mortgage, ["goal": "amount", "payment": "10000", "years": "30", "crate": "3.5"]),
        p("房贷300万利率3.5%30年等额本息", .mortgage, ["amount": "300", "years": "30", "crate": "3.5", "method": "annuity"]),
        p("房贷 150w 20年", .mortgage, ["amount": "150", "years": "20"]),
        p("300万房贷30年", .mortgage, ["amount": "300", "years": "30"]),
        p("贷款 80万 15年 3.1%", .mortgage, ["amount": "80", "years": "15", "crate": "3.1"]),
        p("商业贷款 120万 25年 3.85%", .mortgage, ["amount": "120", "years": "25", "crate": "3.85"]),
        p("公积金贷款 60万 20年 2.6%", .mortgage, ["type": "fund", "amount": "60", "years": "20", "frate": "2.6"]),
        p("房贷 3,000,000 30年", .mortgage, ["amount": "300", "years": "30"]),
        p("房贷300万，30年，等额本金", .mortgage, ["amount": "300", "years": "30", "method": "principal"]),
        p("买房贷款 500万 30年 3.2%", .mortgage, ["amount": "500", "years": "30", "crate": "3.2"]),
        p("loan 500k 30 years 4%", .mortgage, ["amount": "50", "years": "30", "crate": "4"]),
        p("帮我算一下房贷200万25年月供多少", .mortgage, ["amount": "200", "years": "25"]),
        p("按揭贷款 一百万 三十年", .mortgage, ["amount": "100", "years": "30"]),
        p("房贷 250万 年限20年 利率4.1%", .mortgage, ["amount": "250", "years": "20", "crate": "4.1"]),
        p("月供不超过15000能贷多少 25年", .mortgage, ["goal": "amount", "payment": "15000", "years": "25"]),
        n("房贷"), n("月供"), n("贷款"), n("我要贷款买房"), n("30年"),
    ] }

    var tax: [Case] { [
        p("月薪 30000 到手", .tax, ["mode": "salary", "salary": "30000"]),
        p("月薪3万 五险一金4500 专项扣除2000", .tax, ["salary": "30000", "insAmount": "4500", "special": "2000"], answer: "23,210.00 元/月"),
        p("年终奖 60000 个税", .tax, ["mode": "bonus", "bonus": "60000"], answer: "54,210.00"),
        p("税前 25000 税后", .tax, ["mode": "salary", "salary": "25000"]),
        p("salary 30000 after tax", .tax, ["mode": "salary", "salary": "30000"]),
        p("工资 1.2万 到手", .tax, ["mode": "salary", "salary": "12000"]),
        p("税后2万", .tax, ["mode": "gross", "net": "20000"]),
        p("到手15000要税前多少", .tax, ["mode": "gross", "net": "15000"]),
        p("税后一万五", .tax, ["mode": "gross", "net": "15000"]),
        p("月薪三万到手多少", .tax, ["mode": "salary", "salary": "30000"]),
        p("年终奖六万怎么发最省", .tax, ["mode": "bonus", "bonus": "60000"]),
        p("年终奖 8万 月薪 2万", .tax, ["mode": "bonus", "bonus": "80000", "bonusSalary": "20000"]),
        p("工资8000扣多少税", .tax, ["mode": "salary", "salary": "8000"]),
        p("月薪 2w 个税", .tax, ["mode": "salary", "salary": "20000"]),
        p("年终奖3万", .tax, ["mode": "bonus", "bonus": "30000"]),
        p("年终奖 3.6万 个税多少", .tax, ["mode": "bonus", "bonus": "36000"]),
        p("月薪 15k 到手", .tax, ["mode": "salary", "salary": "15000"]),
        p("工资 1万 个税", .tax, ["mode": "salary", "salary": "10000"]),
        p("tax on salary 20000", .tax, ["mode": "salary", "salary": "20000"]),
        p("year-end bonus 50000", .tax, ["mode": "bonus", "bonus": "50000"]),
        p("月薪10000 专项附加扣除1500", .tax, ["salary": "10000", "special": "1500"]),
        p("月薪 20000 五险一金 3000 到手", .tax, ["salary": "20000", "insAmount": "3000"]),
        p("税后 8000 要多少税前", .tax, ["mode": "gross", "net": "8000"]),
        p("帮我算一下月薪25000到手多少", .tax, ["mode": "salary", "salary": "25000"]),
        p("十三薪 年终奖 25000", .tax, ["mode": "bonus", "bonus": "25000"]),
        n("个税"), n("月薪"), n("30000"), n("税后"), n("我的工资很低"),
    ] }

    var holiday: [Case] { [
        p("国庆放几天", .holiday, ["mode": "festival", "festival": "国庆节", "year": "2027"]),
        p("2026 春节放几天", .holiday, ["festival": "春节", "year": "2026"], answer: "9 天"),
        p("2027 国庆放几天", .holiday, ["festival": "国庆节", "year": "2027"]),
        p("2027 春节", .holiday, ["festival": "春节", "year": "2027"], answer: "2027-02-06 周六"),
        p("中秋节几号", .holiday, ["festival": "中秋节", "year": "2027"]),
        p("农历", .holiday, ["mode": "lunar"]),
        p("下个节假日", .holiday, ["mode": "next"]),
        p("农历八月十五", .holiday, ["mode": "tosolar", "year": "2027", "lmonth": "8", "lday": "15"]),
        p("2026 农历八月十五", .holiday, ["mode": "tosolar", "year": "2026"]),
        p("农历正月初一", .holiday, ["mode": "tosolar", "year": "2027", "lmonth": "1", "lday": "1"]),
        p("今天农历几号", .holiday, ["mode": "lunar", "date": "2026-10-29"]),
        p("2026-02-17 农历", .holiday, ["mode": "lunar", "date": "2026-02-17"], answer: "正月初一"),
        p("明天农历", .holiday, ["mode": "lunar", "date": "2026-10-30"]),
        p("五一放几天", .holiday, ["festival": "劳动节", "year": "2027"]),
        p("2025 国庆放几天", .holiday, ["festival": "国庆节", "year": "2025"], answer: "8 天"),
        p("2025 中秋放几天", .holiday, ["festival": "中秋节", "year": "2025"], answer: "8 天"),
        p("清明放几天", .holiday, ["festival": "清明节", "year": "2027"]),
        p("端午几号", .holiday, ["festival": "端午节", "year": "2027"]),
        p("春节是哪天", .holiday, ["festival": "春节", "year": "2027"]),
        p("元旦放几天", .holiday, ["festival": "元旦", "year": "2027"]),
        p("劳动节放假吗", .holiday, ["festival": "劳动节", "year": "2027"]),
        p("十一放几天", .holiday, ["festival": "国庆节", "year": "2027"]),
        p("今年中秋是几号", .holiday, ["festival": "中秋节", "year": "2026"]),
        p("明年春节几号", .holiday, ["festival": "春节", "year": "2027"]),
        p("除夕是几号", .holiday, ["festival": "除夕", "year": "2027"]),
        n("春节"), n("国庆"), n("放假"), n("农历十三月初一"), n("hello"),
    ] }

    var unit: [Case] { [
        p("5 km 转 mi", .unit, [:], answer: "3.10686 mi"),
        p("5 km to mi", .unit, [:], answer: "3.10686 mi"),
        p("180cm 多少英尺", .unit, [:], answer: "5.90551 ft"),
        p("100 斤 kg", .unit, [:], answer: "50 kg"),
        p("100 斤是多少 kg", .unit, [:], answer: "50 kg"),
        p("32°F 摄氏", .unit, [:], answer: "0 °C"),
        p("3 GB in MB", .unit, [:], answer: "3000 MB"),
        p("10 kg to lb", .unit, [:], answer: "22.0462 lb"),
        p("1 亩 平米", .unit, [:], answer: "666.667 m²"),
        p("1 尺 cm", .unit, [:], answer: "33.3333 cm"),
        p("1 gal 转 升", .unit, [:], answer: "3.78541 L"),
        p("100 km/h 转 mph", .unit, [:], answer: "62.1371 mph"),
        p("2 小时 转 分钟", .unit, [:], answer: "120 min"),
        p("三公里是多少米", .unit, [:], answer: "3000 m"),
        p("五斤多少公斤", .unit, [:], answer: "2.5 kg"),
        p("5公里换多少英里", .unit, [:], answer: "3.10686 mi"),
        p("10 公斤等于多少磅", .unit, [:], answer: "22.0462 lb"),
        p("2.5 小时换算成分钟", .unit, [:], answer: "150 min"),
        p("1 mile in km", .unit, [:], answer: "1.60934 km"),
        p("36.5摄氏度是多少华氏度", .unit, [:], answer: "97.7 °F"),
        p("1 TB 多少 GB", .unit, [:], answer: "1000 GB"),
        p("500 ml 转 l", .unit, [:], answer: "0.5 L"),
        p("3 英里多少公里", .unit, [:], answer: "4.82803 km"),
        p("100平米多少亩", .unit, [:], answer: "0.15 亩"),
        p("1英亩是多少平方米", .unit, [:], answer: "4046.86 m²"),
        // 0.24.0 A19：复合写法（数字来自 verify_024.py 独立复算）
        p("1米75 转 尺", .unit, [:], answer: "5.25 尺"),
        p("5尺3 多少厘米", .unit, [:], answer: "176.667 cm"),
        p("1小时20分 多少秒", .unit, [:], answer: "4800 s"),
        p("1小时20分", .unit, [:], answer: "80 min"),
        p("3斤半 kg", .unit, [:], answer: "1.75 kg"),
        p("5 ft 11 in to cm", .unit, [:], answer: "180.34 cm"),
        p("5'11\" 转 cm", .unit, [:], answer: "180.34 cm"),
        p("1个半小时 多少分钟", .unit, [:], answer: "90 min"),
        p("180cm 是几尺几寸", .unit, [:], answer: "5 尺 4 寸"),
        p("5 in to cm", .unit, [:], answer: "12.7 cm"),
        n("5 km"), n("100"), n("5 km 转 kg"), n("3 apples"), n("100 m"), n("米75"), n("3 m 5 km"),
    ] }

    var timezone: [Case] { [
        p("纽约现在几点", .timezone, ["from": "local", "to": "America/New_York"], answer: "00:00"),
        p("下午3点 北京 转 旧金山", .timezone, ["from": "Asia/Shanghai", "to": "America/Los_Angeles", "time": "15:00"]),
        p("3pm beijing to sf", .timezone, ["from": "Asia/Shanghai", "to": "America/Los_Angeles", "time": "15:00"]),
        p("北京下午3点是旧金山几点", .timezone, ["from": "Asia/Shanghai", "to": "America/Los_Angeles", "time": "15:00"]),
        p("晚上11点 北京 转 纽约", .timezone, ["from": "Asia/Shanghai", "to": "America/New_York", "time": "23:00"]),
        p("早上2点 北京 转 纽约", .timezone, ["time": "02:00"], answer: "14:00 (−1d)"),
        p("东京时间", .timezone, ["to": "Asia/Tokyo"], answer: "13:00"),
        p("what time is it in london", .timezone, ["to": "Europe/London"]),
        p("9:30 上海 转 东京", .timezone, ["from": "Asia/Shanghai", "to": "Asia/Tokyo", "time": "09:30"], answer: "10:30"),
        p("5pm ldn in sf", .timezone, ["from": "Europe/London", "to": "America/Los_Angeles", "time": "17:00"]),
        p("下午三点 北京 转 旧金山", .timezone, ["from": "Asia/Shanghai", "to": "America/Los_Angeles", "time": "15:00"]),
        p("晚上十一点 北京 转 纽约", .timezone, ["from": "Asia/Shanghai", "to": "America/New_York", "time": "23:00"]),
        p("伦敦现在几点", .timezone, ["to": "Europe/London"]),
        p("东京现在几点了", .timezone, ["to": "Asia/Tokyo"]),
        p("悉尼现在几点", .timezone, ["to": "Australia/Sydney"]),
        p("巴黎时间", .timezone, ["to": "Europe/Paris"]),
        p("北京时间下午3点是东京几点", .timezone, ["from": "Asia/Shanghai", "to": "Asia/Tokyo", "time": "15:00"], answer: "16:00"),
        p("上午10点 纽约 转 北京", .timezone, ["from": "America/New_York", "to": "Asia/Shanghai", "time": "10:00"]),
        p("新加坡现在几点", .timezone, ["to": "Asia/Singapore"]),
        p("中午12点 东京 转 伦敦", .timezone, ["from": "Asia/Tokyo", "to": "Europe/London", "time": "12:00"]),
        p("9am new york to tokyo", .timezone, ["from": "America/New_York", "to": "Asia/Tokyo", "time": "09:00"]),
        p("迪拜时间", .timezone, ["to": "Asia/Dubai"]),
        p("10:30 伦敦 转 北京", .timezone, ["from": "Europe/London", "to": "Asia/Shanghai", "time": "10:30"]),
        p("香港现在几点", .timezone, ["to": "Asia/Hong_Kong"]),
        p("首尔时间", .timezone, ["to": "Asia/Seoul"]),
        // 0.24.0 A20 / A21：城市 + 时刻、缩写、中文城市别名（数字来自 verify_024.py 的 zoneinfo 复算）
        p("纽约晚上8点是北京几点", .timezone, ["from": "America/New_York", "to": "Asia/Shanghai", "time": "20:00"], answer: "08:00 (+1d)"),
        p("纽约晚上8点是几点", .timezone, ["from": "America/New_York", "to": "local"], answer: "08:00 (+1d)"),
        p("美东时间晚上8点", .timezone, ["from": "America/New_York", "to": "local"], answer: "08:00 (+1d)"),
        p("3pm PST", .timezone, ["from": "America/Los_Angeles", "to": "local"], answer: "06:00 (+1d)"),
        p("9am JST to PST", .timezone, ["from": "Asia/Tokyo", "to": "America/Los_Angeles"], answer: "17:00 (−1d)"),
        p("孟买下午3点 转 北京", .timezone, ["from": "Asia/Kolkata", "to": "Asia/Shanghai"], answer: "17:30"),
        p("阿德莱德上午10点半是北京几点", .timezone, ["from": "Australia/Adelaide", "to": "Asia/Shanghai", "time": "10:30"], answer: "08:00"),
        p("东京凌晨1点 转 纽约", .timezone, ["from": "Asia/Tokyo", "to": "America/New_York", "time": "01:00"], answer: "12:00 (−1d)"),
        p("西雅图下午3点是几点", .timezone, ["from": "America/Los_Angeles", "to": "local", "fromName": "西雅图"], answer: "06:00 (+1d)"),
        p("下午3点是东京几点", .timezone, ["from": "local", "to": "Asia/Tokyo", "time": "15:00"], answer: "16:00"),
        p("成都现在几点", .timezone, ["to": "Asia/Shanghai"], answer: "12:00"),
        p("reykjavik time now", .timezone, ["to": "Atlantic/Reykjavik"], answer: "04:00"),
        n("东京"), n("3pm"), n("北京烤鸭"), n("下午3点"), n("上海 北京"), n("我在纽约"), n("东京 3pm"), n("test 3pm"),
    ] }

    var percent: [Case] { [
        p("200 打8折", .percent, [:], answer: "160"),
        p("原价200 打7.5折", .percent, [:], answer: "150"),
        p("200 85折", .percent, [:], answer: "170"),
        p("15% of 85", .percent, [:], answer: "12.75"),
        p("120 的 15%", .percent, [:], answer: "18"),
        p("从80到100涨了多少", .percent, [:], answer: "+25%"),
        p("from 100 to 80", .percent, [:], answer: "−20%"),
        p("涨了12%到120原来多少", .percent, [:], answer: "107.14"),
        p("降了20%到80原价多少", .percent, [:], answer: "100"),
        p("30 是 120 的百分之几", .percent, [:], answer: "25%"),
        p("200 减 15%", .percent, [:], answer: "170"),
        p("80 加 15%", .percent, [:], answer: "92"),
        p("20% off 80", .percent, [:], answer: "64"),
        p("what is 15% of 85", .percent, [:], answer: "12.75"),
        p("200元打八折", .percent, [:], answer: "160"),
        p("200 打八五折", .percent, [:], answer: "170"),
        p("原价三百 打九折", .percent, [:], answer: "270"),
        p("100块钱打7折", .percent, [:], answer: "70"),
        p("五十是两百的百分之几", .percent, [:], answer: "25%"),
        p("从五十到一百涨了多少", .percent, [:], answer: "+100%"),
        p("300 的 20%", .percent, [:], answer: "60"),
        p("300减20%", .percent, [:], answer: "240"),
        p("100 涨 20%", .percent, [:], answer: "120"),
        p("80 降 25%", .percent, [:], answer: "60"),
        p("原价 199 打 6.5 折", .percent, [:], answer: "129.35"),
        n("100%"), n("8折"), n("折扣"), n("15%"), n("200 打折"),
    ] }

    var rmb: [Case] { [
        p("大写 12345.67", .rmb, [:], answer: "壹万贰仟叁佰肆拾伍元陆角柒分"),
        p("12345.67 转大写", .rmb, [:], answer: "壹万贰仟叁佰肆拾伍元陆角柒分"),
        p("人民币大写 100", .rmb, [:], answer: "壹佰元整"),
        p("金额大写 1,000.50", .rmb, [:], answer: "壹仟元伍角整"),
        p("100元大写", .rmb, [:], answer: "壹佰元整"),
        p("大写：88", .rmb, [:], answer: "捌拾捌元整"),
        p("rmb uppercase 100", .rmb, [:], answer: "壹佰元整"),
        p("100 in capitals", .rmb, [:], answer: "壹佰元整"),
        p("帮我把1500转成大写金额", .rmb, [:], answer: "壹仟伍佰元整"),
        p("把12.5换成大写", .rmb, [:], answer: "壹拾贰元伍角整"),
        p("5000块钱大写", .rmb, [:], answer: "伍仟元整"),
        p("三万块大写", .rmb, [:], answer: "叁万元整"),
        p("1.5万元大写", .rmb, [:], answer: "壹万伍仟元整"),
        p("大写 0.5", .rmb, [:], answer: "伍角整"),
        p("10000大写", .rmb, [:], answer: "壹万元整"),
        p("一千块钱转大写", .rmb, [:], answer: "壹仟元整"),
        p("金额大写 2,000,000", .rmb, [:], answer: "贰佰万元整"),
        p("请把88.8转成人民币大写", .rmb, [:], answer: "捌拾捌元捌角整"),
        p("数字大写 365", .rmb, [:], answer: "叁佰陆拾伍元整"),
        p("uppercase 1000", .rmb, [:], answer: "壹仟元整"),
        p("100万大写", .rmb, [:], answer: "壹佰万元整"),
        p("0.01 大写", .rmb, [:], answer: "壹分"),
        p("1234567.89 转成大写", .rmb, [:], answer: "壹佰贰拾叁万肆仟伍佰陆拾柒元捌角玖分"),
        p("人民币大写 3,000", .rmb, [:], answer: "叁仟元整"),
        p("大写 12亿", .rmb, [:], answer: "壹拾贰亿元整"),
        n("大写"), n("12345"), n("大写 abc"), n("大写 -5"), n("hello 大写 world"),
    ] }

    var timestamp: [Case] { [
        p("1730000000", .timestamp, [:], answer: "2024-10-27 11:33:20"),
        p("1730000000000", .timestamp, [:], answer: "2024-10-27 11:33:20"),
        p("1730000000 转日期", .timestamp, [:], answer: "2024-10-27 11:33:20"),
        p("时间戳 2026-10-29 20:30", .timestamp, [:], answer: "1793277000"),
        p("2026-10-29 20:30:00 转时间戳", .timestamp, [:], answer: "1793277000"),
        p("timestamp 2026-10-29 20:30", .timestamp, [:], answer: "1793277000"),
        p("现在时间戳", .timestamp, [:], answer: "1793246400"),
        p("1730000000123", .timestamp, [:], answer: "2024-10-27 11:33:20.123"),
        p("1730000000123456", .timestamp, [:], answer: "2024-10-27 11:33:20.123456"),
        p("1730000000123456789", .timestamp, [:], answer: "2024-10-27 11:33:20.123456789"),
        p("1730000000 是什么时间", .timestamp, [:], answer: "2024-10-27 11:33:20"),
        p("unix 1730000000", .timestamp, [:], answer: "2024-10-27 11:33:20"),
        p("当前时间戳", .timestamp, [:], answer: "1793246400"),
        p("now timestamp", .timestamp, [:], answer: "1793246400"),
        p("2026年10月29日 20:30 转时间戳", .timestamp, [:], answer: "1793277000"),
        p("时间戳 2026/10/29", .timestamp, [:], answer: "1793203200"),
        p("1730000000转成日期", .timestamp, [:], answer: "2024-10-27 11:33:20"),
        p("1730000000 是几点", .timestamp, [:], answer: "2024-10-27 11:33:20"),
        p("timestamp now", .timestamp, [:], answer: "1793246400"),
        p("1700000000 to date", .timestamp, [:], answer: "2023-11-15 06:13:20"),
        p("1700000000000", .timestamp, [:], answer: "2023-11-15 06:13:20"),
        p("1999999999", .timestamp, [:], answer: "2033-05-18 11:33:19"),
        p("1000000000", .timestamp, [:], answer: "2001-09-09 09:46:40"),
        p("1730000000500", .timestamp, [:], answer: "2024-10-27 11:33:20.5"),
        p("2026-10-29 转时间戳", .timestamp, [:], answer: "1793203200"),
        n("13812345678"), n("123456"), n("2999999999"), n("0000000000"), n("时间戳"),
    ] }

    /// 面板算式（核心，不是插件）：(算式, 结果)；结果 nil = 不是算式
    var calc: [(String, String?)] { [
        ("12*3+4", "40"), ("200-10%", "180"), ("200+10%", "220"), ("1,234+1", "1235"), ("3万*12", "360000"), ("(1+2)*3", "9"), ("2^10", "1024"),
        ("100/4", "25"), ("50%*200", "100"), ("200*10%", "20"), ("100+10%+10%", "121"), ("10%+5%", "0.15"), ("1000-5%-5%", "902.5"), ("3.5k*2", "7000"),
        ("2.5亿/1万", "25000"), ("1,234,567*2", "2469134"), ("100-20%", "80"), ("80+25%", "100"), ("7%3", "1"), ("10/4", "2.5"), ("2*(3+4)*5", "70"),
        ("-5+3", "-2"), ("5万+3万", "80000"), ("3×4÷2", "6"), ("（1+2）×3", "9"),
        ("hello", nil), ("12", nil), ("1/0", nil), ("(1+2", nil), ("abc+1", nil),
    ] }

    // MARK: 跑

    func check(_ c: Case) -> String? {
        let m = ToolParser.parse(c.q, ctx: ctx)
        guard let t = c.tool else { return m == nil ? nil : "反例被识别成 \(m!.tool.rawValue)：\(m!.output.answer)" }
        guard let m else { return "没识别" }
        guard m.tool == t else { return "认成了 \(m.tool.rawValue)" }
        for (k, v) in c.v where m.values[k] != v { return "\(k)=\(m.values[k] ?? "nil")，应为 \(v)" }
        if let a = c.answer, m.output.answer != a { return "答案「\(m.output.answer)」，应为「\(a)」" }
        return nil
    }

    func testCorpusCoverage() throws {
        let tables: [(String, [Case])] = [("fx", fx), ("date", date), ("mortgage", mortgage), ("tax", tax), ("holiday", holiday), ("unit", unit),
                                          ("timezone", timezone), ("percent", percent), ("rmb", rmb), ("timestamp", timestamp)]
        var report: [String] = []
        var failures: [String] = []
        var posPass = 0, posTotal = 0, negPass = 0, negTotal = 0
        for (name, cases) in tables {
            XCTAssertGreaterThanOrEqual(cases.count, 30, "\(name) 语料至少 30 句")
            var pp = 0, pt = 0, np = 0, nt = 0
            for c in cases {
                let err = check(c)
                if c.tool == nil { nt += 1; if err == nil { np += 1 } } else { pt += 1; if err == nil { pp += 1 } }
                if let err { failures.append("[\(name)] \(c.q) → \(err)") }
            }
            report.append("\(name): 正例 \(pp)/\(pt)，反例 \(np)/\(nt)")
            posPass += pp; posTotal += pt; negPass += np; negTotal += nt
        }
        var cp = 0, ct = 0, cnp = 0, cnt = 0
        for (e, want) in calc {
            let got = Calculator.evaluate(e)
            if want == nil { cnt += 1; if got == nil { cnp += 1 } else { failures.append("[calc] \(e) 反例得到 \(got!)") } }
            else { ct += 1; if got == want { cp += 1 } else { failures.append("[calc] \(e) → \(got ?? "nil")，应为 \(want!)") } }
        }
        report.append("calc: 正例 \(cp)/\(ct)，反例 \(cnp)/\(cnt)")
        posPass += cp; posTotal += ct; negPass += cnp; negTotal += cnt
        let cov = String(format: "%.1f", Double(posPass) / Double(posTotal) * 100)
        let summary = (report + ["合计：正例 \(posPass)/\(posTotal)（覆盖率 \(cov)%），反例 \(negPass)/\(negTotal)"]).joined(separator: "\n")
        print("CORPUS-COVERAGE\n" + summary + "\n" + failures.joined(separator: "\n"))
        if let out = ProcessInfo.processInfo.environment["CORPUS_OUT"] { try? (summary + "\n" + failures.joined(separator: "\n")).write(toFile: out, atomically: true, encoding: .utf8) }
        XCTAssertTrue(failures.isEmpty, "\n" + failures.joined(separator: "\n"))
    }

    /// 汇率那 7 句（审查报告第二节列的失败说法）必须全部能出结果
    func testSevenFailingFXSentencesNowWork() {
        for s in ["100美元换多少人民币", "100港币合多少人民币", "100美元兑多少人民币", "100美元兑换多少人民币", "100美元能换多少人民币", "人民币100换美元", "100块"] {
            XCTAssertEqual(ToolParser.parse(s, ctx: ctx)?.tool, .fx, s)
        }
    }
}
