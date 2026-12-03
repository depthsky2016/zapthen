import Foundation

// 0.37.0（卡 37）：提醒到点之后「用什么形式出现」。引擎只管「到点了」；这里按每条规则选的形式（通知 / 柔光 / 遮罩）决定出什么：
//   - 通知：照旧走 `deliver`（NotificationGate 再过一次打扰策略）；
//   - 柔光、遮罩：只属于环境类，先过 `DisturbPolicy.decide`（开会、投屏、全屏、专注、夜间静默、非工作日一律不出，也不补发）；
//   - 护眼的柔光带一张角落小卡「看远处 N 秒」，倒计时走完记一次「看了」，点 × / 按 Esc 记一次「跳过」。
// 用户设定类（会前提醒、倒数日）永远只有通知。

extension ReminderCenter {
    func isHealthKind(_ kind: ReminderKind) -> Bool { (ReminderKindRegistry.shared.spec(kind)?.plugin ?? .health) == .health }

    /// 一条提醒到点：按形式放出去
    func present(_ n: Nudge, at t: Date) {
        let specs = n.kinds.compactMap { ReminderKindRegistry.shared.spec($0) }
        let ambient = specs.contains { $0.disturb == .ambient }
        var forms = Set(n.kinds.flatMap { engine.settings.rule($0).activeForms })
        // 0.54.1：柔光也进舞台：只亮 3 秒、人不看屏幕边就错过，护眼一直像没触发过。遮罩是用户明确要的强提醒，照旧
        let useStage = ambient && stageEnabled && engine.settings.noticeStyle == .pill && (forms.contains(.notify) || forms.contains(.glow)) && !forms.contains(.scrim)
        if useStage {
            let carryGlow = forms.contains(.glow)      // 柔光跟着胶囊第一次展开一起亮
            forms.remove(.glow)
            enterStage(n, glow: carryGlow, at: t)
        } else if forms.contains(.notify) || !ambient {
            deliver(Self.notice(for: n, settings: engine.settings))
        }
        if specs.contains(where: { $0.kind == .meeting }) { track(.meetingNudge) }
        guard ambient else { return }
        let verdict = DisturbPolicy.decide(.ambient, disturbState(at: t))
        let glow = forms.contains(.glow) && verdict.allowGlow
        let scrim = forms.contains(.scrim) && verdict.allowScrim
        guard glow || scrim else { return }
        // 护眼：柔光带小卡；看远处多少秒取护眼这条规则里设的
        let eyeKinds = specs.filter(\.usesBreakSeconds).map(\.kind)
        let seconds = eyeKinds.first.map { engine.settings.rule($0).breakSeconds } ?? 0
        let req = VisualRequest(id: n.id, kinds: eyeKinds, glow: glow, scrim: scrim && !eyeKinds.isEmpty, card: glow && !eyeKinds.isEmpty && !scrim, seconds: seconds)
        if scrim && eyeKinds.isEmpty {
            // 久坐等没有「看远处」倒计时的规则选了遮罩：当作只亮柔光（遮罩只给护眼和手动休息）
            visuals.present(VisualRequest(id: n.id, kinds: [], glow: true, scrim: false, card: false, seconds: 0)) { _, _ in }
            return
        }
        visuals.present(req) { [weak self] outcome, wasScrim in
            self?.visualResponded(outcome, kinds: eyeKinds, scrim: wasScrim)
        }
    }

    /// 小卡 / 遮罩的结果：走完 = 看了；× / Esc / 点击 = 跳过（遮罩的跳过当天累计，≥ 3 次提示一次「改用柔光？」）
    func visualResponded(_ outcome: VisualOutcome, kinds: [ReminderKind], scrim: Bool) {
        let t = now()
        lastResponseForm = scrim ? .overlay : .glow
        let events = engine.respond(outcome == .completed ? .done : .skip, kinds: kinds, now: t)
        for e in events { handle(e, at: t) }
        lastResponseForm = .notify
        if outcome == .skipped, scrim { noteScrimSkip(at: t) }
        persist(); refresh()
    }

    private func noteScrimSkip(at t: Date) {
        let key = engine.dayKey(t)
        var day = engine.days[key] ?? HealthDay(day: key)
        day.scrimSkips += 1
        let hint = day.scrimSkips >= 3 && !day.glowHinted
        if hint { day.glowHinted = true }
        engine.days[key] = day
        if hint { visuals.showGlowHint { [weak self] in self?.switchScrimToGlow() } }
    }

    /// 「改用柔光」：所有选了遮罩的规则，把遮罩换成柔光
    public func switchScrimToGlow() {
        modify { s in
            for (k, var r) in s.rules where r.forms.contains(.scrim) {
                r.forms = r.forms.filter { $0 != .scrim }
                if !r.forms.contains(.glow) { r.forms.append(.glow) }
                s.rules[k] = r
            }
        }
    }

    // MARK: 现在休息一下

    /// 手动开始一次休息：记一次休息，久坐和护眼从头计时；屏幕上放一张倒计时小卡（有规则选了遮罩就用遮罩）。默认 5 分钟
    public func restNow(minutes: Int = 5) {
        let t = now()
        let m = min(max(minutes, 1), 60)
        engine.recordRest(now: t)
        leaveStage([.sit, .eye], at: t, outcome: .done)
        let scrim = engine.settings.enabledKinds(in: engine.registry).contains { engine.settings.rule($0).forms.contains(.scrim) }
        visuals.startRest(seconds: m * 60, scrim: scrim) { _, _ in }
        persist(); refresh()
    }

    // MARK: 提醒舞台（0.54.0）

    /// 到点的提醒进舞台。舞台上已经有别的规则时合成一条（同样的合并文案和按钮）
    private func enterStage(_ n: Nudge, glow: Bool, at t: Date) {
        var kinds = n.kinds, details = n.details, keepGlow = glow
        if let old = stage.item, !old.preview {
            let reg = ReminderKindRegistry.shared
            kinds = (old.kinds + n.kinds.filter { !old.kinds.contains($0) }).sorted { (reg.spec($0)?.priority ?? 0) > (reg.spec($1)?.priority ?? 0) }
            details = old.details.merging(n.details) { _, new in new }
            keepGlow = glow || old.glow
        }
        stage.enter(stageItem(id: n.id, kinds: kinds, details: details, glow: keepGlow, at: t), now: t)
        Log.info("reminder", "提醒进舞台 规则=\(kinds.map(\.rawValue).joined(separator: "+")) 空闲=\(Int(idle()))s")
        stageSync()
    }

    private func stageItem(id: String, kinds: [ReminderKind], details: [String: NudgeDetail], glow: Bool, at t: Date) -> StageItem {
        let notice = Self.notice(for: Nudge(id: id, kinds: kinds, details: details, at: t), settings: engine.settings)
        return StageItem(id: id, kinds: kinds, details: details, notice: notice, buttons: ReminderNotice.buttons(notice.category), glow: glow)
    }

    /// 这几种规则有结果了，离开舞台。合并的提醒里还剩别的规则就接着留着
    func leaveStage(_ kinds: [ReminderKind], at t: Date, outcome: TelemetryEvent.HealthStageOutcome? = nil, ack: String? = nil) {
        guard let before = stage.item, let r = stage.resolve(kinds, now: t, ack: ack) else { return }
        if let outcome { Log.info("reminder", "提醒结束 结局=\(outcome.rawValue) 展开=\(r.rounds)次 等了=\(Int(r.wait))s") }
        if let outcome, !before.preview { track(.healthStage(outcome: outcome, rounds: .init(count: r.rounds), wait: .init(seconds: r.wait))) }
        if let left = stage.item { stage.enter(stageItem(id: left.id, kinds: left.kinds, details: left.details, glow: false, at: t), now: t) }
        stageSync()
    }

    /// 统一调度每秒一次（舞台上有东西才有活）
    public func stageTick() {
        let t = now()
        let blocked = stage.item?.preview == true ? false : engine.signals.current(at: t, calendar: calendar) != nil
        for e in stage.tick(now: t, idle: idle(), blocked: blocked, hovering: stageHovering()) {
            switch e {
            case .arrived(let item):
                Log.info("reminder", "提醒胶囊展开 规则=\(item.kinds.map(\.rawValue).joined(separator: "+"))")
                if item.glow { visuals.present(VisualRequest(id: item.id, kinds: [], glow: true, scrim: false, card: false, seconds: 0)) { _, _ in } }
            case .expired(let item, let rounds, let wait):
                if !item.preview { track(.healthStage(outcome: .expired, rounds: .init(count: rounds), wait: .init(seconds: wait))) }
            }
        }
        stageSync()
    }

    /// 点了小标记
    public func stageExpand() {
        stage.expandNow(now: now())
        stageSync()
    }

    /// 点了胶囊上的按钮。按钮和记账全部沿用通知那一套（注册表）
    public func stageButton(_ id: String) {
        let t = now()
        guard let item = stage.item else { return }
        if item.preview { stage.clear(); stage.showAck(L("到点时就是这样"), now: t); stageSync(); return }
        let spec = ReminderKindRegistry.shared.categorySpec(item.notice.category)?.items(0).first { $0.button.id == id }
        lastResponseForm = .pill
        let kinds = handleResponse(category: item.notice.category, actionID: id, info: item.notice.info)
        lastResponseForm = .notify
        var outcome = TelemetryEvent.HealthStageOutcome.done, ack = L("记下了")
        if case .checkIn(let r, _)? = spec?.action {
            switch r {
            case .done: if kinds == [.water] { ack = HealthText.progress(engine.snapshot(now: t)) }
            case .snooze: outcome = .snooze; ack = L("10 分钟后再提醒")
            case .skipToday: outcome = .skipToday; ack = L("今天不再提醒")
            }
        }
        leaveStage(kinds.isEmpty ? item.kinds : kinds, at: t, outcome: outcome, ack: ack)
    }

    /// 设置页每条规则的「试一下」：和真到点一模一样，只是不记账
    public func previewStage(_ kind: ReminderKind = .water) {
        let t = now()
        let r = engine.settings.rule(kind)
        let detail = NudgeDetail(minutes: engine.registry.spec(kind)?.usesBreakSeconds == true ? r.breakSeconds : r.intervalMinutes, done: 3, goal: r.goal)
        let notice = Self.notice(for: Nudge(id: "stage-preview", kinds: [kind], details: [kind.rawValue: detail], at: t), settings: engine.settings)
        stage.clear()
        stage.enter(StageItem(id: "stage-preview-\(Int(t.timeIntervalSince1970))", kinds: [kind], details: [:], notice: notice, buttons: ReminderNotice.buttons(notice.category),
                              glow: r.activeForms.contains(.glow), preview: true), now: t)
        stage.expandNow(now: t)
        stageSync()
        if r.activeForms.contains(.glow) { previewGlow() }      // 「试一下」不走到点事件，柔光在这里亮
    }

    /// 柔光预览（新功能清单的「试试」）：不记账、不过打扰策略（用户自己点的）
    public func previewGlow() {
        visuals.present(VisualRequest(id: "preview", kinds: [], glow: true, scrim: false, card: false, seconds: 0)) { _, _ in }
    }
}
