import XCTest
@testable import NextStepKit

final class RemindersTests: XCTestCase {
    // 固定「现在」：2026-10-19 星期一 17:00
    private var cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Shanghai")!; c.locale = Locale(identifier: "zh_CN"); return c }()
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 10, day: 19, hour: 17, minute: 0))! }

    private func due(_ s: String) -> (Int, Int, Int, Int?, Int?)? {
        guard let c = DateExtractor.extract(from: s, now: now, calendar: cal) else { return nil }
        return (c.year!, c.month!, c.day!, c.hour, c.minute)
    }

    func testRelativeDaysWithTimes() {
        XCTAssertTrue(due("明天下午3点开会")! == (2026, 10, 20, 15, 0))
        XCTAssertTrue(due("后天上午9点半")! == (2026, 10, 21, 9, 30))
        XCTAssertTrue(due("今天晚上8:30 交稿")! == (2026, 10, 19, 20, 30))
        XCTAssertTrue(due("明天中午12点吃饭")! == (2026, 10, 20, 12, 0))
        XCTAssertTrue(due("明天下午三点")! == (2026, 10, 20, 15, 0))
        XCTAssertTrue(due("明天十点一刻")! == (2026, 10, 20, 10, 0))      // 「一刻」不认，只取整点
    }

    func testWeekdays() {
        XCTAssertTrue(due("记得周五下午3点前把报销单交给财务")! == (2026, 10, 23, 15, 0))
        XCTAssertTrue(due("周一交报告")! == (2026, 10, 19, nil, nil), "今天就是周一：算今天")
        XCTAssertTrue(due("周日聚餐")! == (2026, 10, 25, nil, nil))
        XCTAssertTrue(due("下周三上午十点")! == (2026, 10, 28, 10, 0))
        XCTAssertTrue(due("下周一")! == (2026, 10, 26, nil, nil))
        XCTAssertTrue(due("本周五")! == (2026, 10, 23, nil, nil))
        XCTAssertTrue(due("星期六 14:00")! == (2026, 10, 24, 14, 0))
        XCTAssertTrue(due("下下周二")! == (2026, 11, 3, nil, nil))
    }

    func testExplicitDates() {
        XCTAssertTrue(due("10月23日 15:00 评审")! == (2026, 10, 23, 15, 0))
        XCTAssertTrue(due("11月2号")! == (2026, 11, 2, nil, nil))
        XCTAssertTrue(due("3月5日")! == (2027, 3, 5, nil, nil), "已过去的月日算明年")
        XCTAssertTrue(due("2026-12-01")! == (2026, 12, 1, nil, nil))
        XCTAssertTrue(due("2027年1月8日下午2点")! == (2027, 1, 8, 14, 0))
    }

    func testTimeOnly() {
        XCTAssertTrue(due("晚上9点提醒我")! == (2026, 10, 19, 21, 0), "今天 21:00 还没到")
        XCTAssertTrue(due("上午9点")! == (2026, 10, 20, 9, 0), "今天 9:00 已过，算明天")
    }

    func testEnglish() {
        XCTAssertTrue(due("remind me at 5pm tomorrow")! == (2026, 10, 20, 17, 0))
        // 英文时间被自家规则认出时，日期也要认：2026-11-28 录宣传片时 Friday 被当成了今天
        XCTAssertTrue(due("Let's meet on Friday at 3 pm to review the launch plan.")! == (2026, 10, 23, 15, 0))
        XCTAssertTrue(due("call mom tomorrow at 9am")! == (2026, 10, 20, 9, 0), "今天 9:00 已过也不能把 tomorrow 吞掉")
        XCTAssertTrue(due("standup at 9pm")! == (2026, 10, 19, 21, 0), "只有时间：仍按今天")
        XCTAssertTrue(due("demo next Friday 10:30")! == (2026, 10, 30, 10, 30), "next Friday 同「下周五」")
        XCTAssertTrue(due("dinner tonight at 8pm")! == (2026, 10, 19, 20, 0))
        XCTAssertTrue(due("Monday review")! == (2026, 10, 19, nil, nil), "今天就是周一：算今天，同「周一」")
        XCTAssertNil(due("serendipity"))
        XCTAssertNil(due("需要确认供应商的报价"))
        XCTAssertNil(due("第一性原理"))
    }

    func testDescribe() {
        let c = DateExtractor.extract(from: "周五下午3点", now: now, calendar: cal)!
        XCTAssertEqual(DateExtractor.describe(c), "10月23日 15:00")
        let d = DateExtractor.extract(from: "11月2号", now: now, calendar: cal)!
        XCTAssertEqual(DateExtractor.describe(d), "11月2日")
    }

    func testDraft() {
        let d = ReminderDraftBuilder.make(text: "记得周五下午3点前把报销单交给财务\n另外附上发票", app: "邮件", url: nil, now: now, calendar: cal)
        XCTAssertEqual(d.title, "记得周五下午3点前把报销单交给财务")
        XCTAssertTrue(d.notes?.hasPrefix("记得周五下午3点前把报销单交给财务\n另外附上发票\n\n来自 邮件 · 2026-") == true, d.notes ?? "")
        XCTAssertNil(d.url)
        XCTAssertEqual(d.due?.hour, 15)
        let plain = ReminderDraftBuilder.make(text: "买牛奶", app: nil, url: nil, now: now, calendar: cal)
        XCTAssertEqual(plain.title, "买牛奶")
        XCTAssertTrue(plain.notes?.hasPrefix("记于 2026-") == true, "没有来源 App 时备注只记时间：\(plain.notes ?? "")")
        XCTAssertNil(plain.due)
        let web = ReminderDraftBuilder.make(text: "读这篇", app: "Safari 浏览器", url: "https://example.com/a?utm_source=x&id=7", now: now, calendar: cal)
        XCTAssertEqual(web.url, "https://example.com/a?id=7", "网址进 URL 字段，跟踪参数清掉")
        XCTAssertFalse(web.notes?.contains("https://") ?? true, "备注里不再重复网址")
        XCTAssertNil(ReminderDraftBuilder.make(text: "x", app: nil, url: "javascript:alert(1)", now: now, calendar: cal).url)
    }

    func testTodoHintShowsDue() {
        let hint = MainActor.assumeIsolated {
            PanelModel(selection: "记得周五下午3点前把报销单交给财务", sourceApp: nil, ranking: [.todo]).rows[0].hint
        }
        XCTAssertTrue(hint.hasPrefix("提醒事项 · "), hint)
        XCTAssertFalse(hint.contains("TickTick"))
    }
}

final class AppNamesTests: XCTestCase {
    func testDisplayNames() {
        XCTAssertNil(AppNames.display(nil))
        XCTAssertNil(AppNames.display("  "))
        XCTAssertEqual(AppNames.display("com.nonexistent.app.xyz"), "com.nonexistent.app.xyz", "认不出就退回 bundle id")
        let mail = AppNames.display("com.apple.mail")
        XCTAssertNotNil(mail)
        XCTAssertFalse(mail!.contains("com.apple"), "邮件应显示 App 名而不是 bundle id：\(mail!)")
        XCTAssertFalse(mail!.hasSuffix(".app"))
    }

    func testPanelModelShowsDisplayName() {
        let name = MainActor.assumeIsolated { PanelModel(selection: "x", sourceApp: "com.apple.mail", ranking: [.copy]).sourceApp }
        XCTAssertFalse(name?.contains("com.apple") ?? true)
    }
}
