import SwiftUI
import AppKit

// 0.40.0（卡 40）读数这一半：读数提供者、面板口令结果、菜单栏读数（合并计时器 / 防休眠）。

extension SystemModule {
    // MARK: 读数提供者（喂「今天」一行、菜单、口令结果、菜单栏读数）

    func progressKind() -> TimeProgress.Kind {
        switch settings.todayProgress { case .month: .month; case .week: .week; default: .year }
    }

    /// 年 / 月 / 周（有出生年再加人生）进度读数。只有设置里选中的那一种带 `today:`（进「今天」一行）
    func progressReadouts(now t: Date) -> [Readout] {
        let cal = TimeProgress.calendar(timeZone())
        let chosen = settings.todayProgress
        var out: [Readout] = []
        for kind in TimeProgress.Kind.allCases {
            guard let f = TimeProgress.value(kind, now: t, birthYear: settings.birthYear, cal) else { continue }
            let p = TimeProgress.percent(f)
            let inToday = (kind == .year && chosen == .year) || (kind == .month && chosen == .month) || (kind == .week && chosen == .week)
            out.append(Readout(id: "progress." + kind.rawValue, title: TimeProgress.title(kind), value: TimeProgress.text(kind, percent: p), updatedAt: t, source: .timeProgress,
                               today: inToday ? .timeProgress : nil, bar: TimeProgress.barText(kind, percent: p)))
        }
        return out
    }

    func dayNameReadout(now t: Date) -> Readout? {
        guard settings.showDayName else { return nil }
        let names = DayNames.names(on: t, tz: timeZone(), language: language())
        guard let text = DayNames.text(names), let bar = DayNames.barText(names) else { return nil }
        return Readout(id: "dayname", title: L("今天的日子"), value: text, updatedAt: t, source: .timeProgress, today: .dayName, bar: bar)
    }

    func worldClockReadout(now t: Date) -> Readout? {
        guard let text = WorldClock.text(zoneIDs: settings.worldClocks, now: t, language: language()) else { return nil }
        let bar = WorldClock.barText(zoneIDs: settings.worldClocks, now: t, language: language()) ?? text
        return Readout(id: "worldclock", title: L("世界时钟"), value: text, updatedAt: t, staleAfter: 120, source: .systemReadout, bar: bar)
    }

    func registerReadouts() {
        readouts.register(ReadoutProvider(id: "system.meters", plugin: .systemReadout) { [weak self] t in
            guard let self else { return [] }
            return [self.hub.netReadout(now: t), self.hub.cpuReadout(now: t), self.hub.memoryReadout(now: t)] + (self.worldClockReadout(now: t).map { [$0] } ?? [])
        })
        readouts.register(ReadoutProvider(id: "system.time", plugin: .timeProgress) { [weak self] t in
            guard let self else { return [] }
            return self.progressReadouts(now: t) + (self.dayNameReadout(now: t).map { [$0] } ?? [])
        })
    }

    // MARK: 面板口令里的读数结果

    func registerReadoutProviders() {
        // 「网速」「cpu」「内存」：先占位，现采两次（隔 1.2 秒）再回填，不等调度
        let meterWords: [String: MeterKind] = ["网速": .net, "实时网速": .net, "net speed": .net, "network speed": .net,
                                               "cpu": .cpu, "处理器": .cpu, "cpu 占用": .cpu, "内存": .memory, "内存占用": .memory, "memory": .memory, "ram": .memory]
        registry.register(PanelProvider(id: "system.meters", plugin: .systemReadout, match: .keyword(Array(meterWords.keys))) { [weak self] rest, _ in
            MainActor.assumeIsolated {
                guard let self, let kind = meterWords[rest.lowercased()] else { return nil }
                let title: String
                switch kind { case .net: title = L("网速"); case .cpu: title = L("处理器"); case .memory: title = L("内存") }
                let hub = self.hub
                return .pending(placeholder: ProviderRow.placeholder(title: title, symbol: "gauge.with.dots.needle.33percent", score: 970), timeout: 6) { [weak self] in
                    await MainActor.run { hub.resetBaseline(); hub.sample(now: Date(), kinds: [kind]) }
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    if Task.isCancelled { return nil }
                    return await MainActor.run { () -> [ProviderRow]? in
                        hub.sample(now: Date(), kinds: [kind])
                        let t = Date()
                        let r: Readout
                        switch kind { case .net: r = hub.netReadout(now: t); case .cpu: r = hub.cpuReadout(now: t); case .memory: r = hub.memoryReadout(now: t) }
                        self?.shownOnce(kind == .memory ? "memory" : kind.rawValue)
                        return [ProviderRow(title: r.value, detail: r.title, symbol: "gauge.with.dots.needle.33percent", score: 970, copyPlain: r.value)]
                    }
                }
            }
        })
        // 年 / 月 / 周 / 人生进度
        let progressWords = ["年进度", "今年", "今年过了多少", "月进度", "本月", "周进度", "本周", "进度", "人生进度", "时间进度", "year progress", "life progress", "progress"]
        registry.register(PanelProvider(id: "system.progress", plugin: .timeProgress, match: .keyword(progressWords)) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self else { return nil }
                let t = self.now()
                var rows = self.progressReadouts(now: t).map { ProviderRow(title: $0.value, detail: $0.title, symbol: "hourglass", score: 970, copyPlain: $0.value) }
                if self.settings.birthYear == nil {
                    rows.append(ProviderRow(title: L("人生进度"), detail: L("在设置里填出生年，只存在这台 Mac 上"), symbol: "hourglass", score: 969, commandID: "system.timesettings"))
                }
                self.shownOnce("progress")
                return .rows(rows)
            }
        })
        // 「节气」「今天什么日子」
        registry.register(PanelProvider(id: "system.dayname", plugin: .timeProgress, match: .keyword(["节气", "二十四节气", "今天什么日子", "今天是什么日子", "今天是啥日子", "solar term", "solar terms", "what day is today"])) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self else { return nil }
                let t = self.now(), cal = TimeProgress.calendar(self.timeZone())
                self.shownOnce("day_name")
                if let r = self.dayNameReadout(now: t) ?? DayNames.text(DayNames.names(on: t, tz: self.timeZone(), language: self.language())).map({ Readout(id: "dayname", title: L("今天的日子"), value: $0, updatedAt: t) }) {
                    return .rows([ProviderRow(title: r.value, detail: L("今天的日子"), symbol: "calendar", score: 970, copyPlain: r.value)])
                }
                if let (i, date, days) = Self.nextTerm(after: t, cal: cal) {
                    let f = DateFormatter(); f.locale = Locale(identifier: self.language()); f.setLocalizedDateFormatFromTemplate("Md"); f.timeZone = cal.timeZone
                    return .rows([ProviderRow(title: L("下一个节气：%@", SolarTerms.localizedName(i)), detail: L("%@ · 还有 %lld 天", f.string(from: date), days), symbol: "calendar", score: 970)])
                }
                return nil
            }
        })
        // 「世界时钟」
        registry.register(PanelProvider(id: "system.worldclock", plugin: .systemReadout, match: .keyword(["世界时钟", "时钟", "时差", "world clock", "clocks"])) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self else { return nil }
                self.shownOnce("world_clock")
                guard let r = self.worldClockReadout(now: self.now()) else {
                    return .rows([ProviderRow(title: L("世界时钟"), detail: L("在设置里选 1～2 个城市"), symbol: "clock", score: 970, commandID: "system.readoutsettings")])
                }
                return .rows([ProviderRow(title: r.value, detail: r.title, symbol: "clock", score: 970, copyPlain: r.value)])
            }
        })
        // 设置入口（口令里「去设置」的两条隐藏命令）
        commands.register(CommandSpec(id: "system.timesettings", title: { L("时间进度设置") }, symbol: "hourglass", plugin: .timeProgress, canPin: false, canBind: false) { [weak self] _ in
            self?.openSettings(ToolPlugin.timeProgress.rawValue)
        })
        commands.register(CommandSpec(id: "system.readoutsettings", title: { L("系统读数设置") }, symbol: "gauge.with.dots.needle.33percent", plugin: .systemReadout, canPin: false, canBind: false) { [weak self] _ in
            self?.openSettings(ToolPlugin.systemReadout.rawValue)
        })
    }

    /// 下一个节气：序号、时刻、还有几天
    static func nextTerm(after t: Date, cal: Calendar) -> (Int, Date, Int)? {
        let y = cal.component(.year, from: t)
        var all: [(Int, Date)] = []
        for yy in [y, y + 1] { all += SolarTerms.instants(year: yy).enumerated().map { ($0.offset, $0.element) } }
        guard let n = all.filter({ $0.1 > t }).min(by: { $0.1 < $1.1 }) else { return nil }
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: t), to: cal.startOfDay(for: n.1)).day ?? 0
        return (n.0, n.1, days)
    }

    // MARK: 菜单栏读数（可选，默认关）

    /// 现在这一刻的菜单栏读数布局；没打开（或系统读数没加载）= nil，计时器 / 防休眠恢复各自的图标
    public func barLayout() -> BarLayout? {
        let enabled = settings.barEnabled && loaded(.systemReadout)
        let t = now()
        let selected: String? = enabled ? barSelectedText(now: t) : nil
        let symbol = BarCandidate.all(loaded: plugins()).first { $0.id == settings.barSelection }.map(Self.symbol(for:)) ?? "gauge.with.dots.needle.33percent"
        return BarComposer.layout(enabled: enabled, timer: timerText(), keepAwake: keepAwakeText(), selected: selected, selectedSymbol: symbol)
    }

    func barSelectedText(now t: Date) -> String? {
        guard let cand = BarCandidate.all(loaded: plugins()).first(where: { $0.id == settings.barSelection }) else { return nil }
        let all = readouts.readouts(now: t)
        return cand.pick(from: all)?.barText
    }

    static func symbol(for c: BarCandidate) -> String {
        switch c.id {
        case "net": "arrow.up.arrow.down"
        case "cpu": "cpu"
        case "memory": "memorychip"
        case "worldclock": "clock"
        case "quote": "chart.line.uptrend.xyaxis"
        case "countdown": "calendar.badge.clock"
        case "meeting": "video"
        default: "hourglass"
        }
    }

    /// 重算并交给 App 层放到菜单栏上。计时器 / 防休眠每秒也会调它（合并时它们不再自己更新图标）
    public func refreshBar() {
        let layout = barLayout()
        if layout != nil { shownOnce("bar") }
        barChanged(layout)
    }

    /// 计时器 / 防休眠要不要自己画图标：合并时不画
    public var barMergesTimer: Bool { barLayout()?.mergesTimer ?? false }
    public var barMergesKeepAwake: Bool { barLayout()?.mergesKeepAwake ?? false }
    public var barIsMerging: Bool { settings.barEnabled && loaded(.systemReadout) }
}
