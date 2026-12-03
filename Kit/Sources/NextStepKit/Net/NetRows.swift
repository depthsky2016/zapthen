import Foundation

// 0.44.0（卡 46）网络小工具：报告 → 面板结果行。每一行 = 一个事实（标题是值，说明是名字），回车复制这一项；
// 第一行展开（→）里有「复制全部」和下一步（查这个 IP、看解析、看证书、ping…），把几个查询串起来。

public enum NetCommand {
    /// 回车 / 展开动作：复制 payload（纯文本）
    public static let copy = "net.copy"
    /// 原地命令：用户按了回车，确认这句话可以联网（payload = 原句）；面板不关
    public static let run = "net.run"
    /// 原地命令：把输入换成 payload 并直接查（展开里的「下一步」，点它就是用户的确认）
    public static let goTo = "net.goto"
    public static let watchAdd = "net.watch.add"
    public static let watchRemove = "net.watch.remove"
    /// 原地命令：现在检查这个关注的域名（payload = 域名）
    public static let checkNow = "net.checknow"
}

public enum NetRows {
    static func score(_ i: Int) -> Double { 120 - Double(i) * 0.01 }

    static func fact(_ title: String, _ label: String, symbol: String, _ i: Int, copy: String? = nil, trailing: ProviderTrailing? = nil) -> ProviderRow {
        ProviderRow(title: title, detail: label, symbol: symbol, score: score(i), commandID: NetCommand.copy, payload: copy ?? title, trailing: trailing)
    }

    static func goTo(_ title: String, _ symbol: String, _ query: String) -> ProviderAction { ProviderAction(title: title, symbol: symbol, commandID: NetCommand.goTo, payload: query) }

    /// 「复制全部」：所有事实行写成「名字：值」，一行一项
    public static func plainText(_ rows: [ProviderRow]) -> String {
        rows.filter { $0.commandID == NetCommand.copy }.map { r in
            var line = r.detail.isEmpty ? r.title : "\(r.detail)：\(r.title)"
            if let t = r.trailing, !t.value.isEmpty { line += "（\(t.value)\(t.sub.isEmpty ? "" : " · " + t.sub)）" }
            return line
        }.joined(separator: "\n")
    }

    /// 给第一行装上「复制全部」和下一步；其余行不动
    static func finish(_ rows: [ProviderRow], next: [ProviderAction]) -> [ProviderRow] {
        guard var first = rows.first else { return rows }
        first.actions = [ProviderAction(title: L("复制全部"), symbol: "doc.on.doc", commandID: NetCommand.copy, payload: plainText(rows))] + next
        var out = rows; out[0] = first
        return out
    }

    public static func countryName(_ code: String?) -> String? {
        guard let code, code.count == 2 else { return nil }
        let name = Locale(identifier: Localizer.effectiveLanguage).localizedString(forRegionCode: code)
        return name.map { "\($0)（\(code)）" } ?? code
    }

    static func joined(_ list: [String], limit: Int = 4) -> String {
        if list.count <= limit { return list.joined(separator: ", ") }
        return list.prefix(limit).joined(separator: ", ") + " … " + L("共 %lld 条", list.count)
    }

    // MARK: 回车确认行

    /// 带目标的查询在用户按回车之前不联网：先给一行说明，回车才发
    public static func prompt(_ intent: NetIntent, raw: String) -> [ProviderRow] {
        let (title, symbol, note): (String, String, String) = {
            switch intent {
            case .ip(let a): return (L("查这个 IP：%@", a.text), "network", L("回车后才会联网，把这个 IP 发给归属查询服务"))
            case .domain(let d): return (L("查域名信息：%@", d), "globe", L("回车后才会联网，向官方注册信息服务查询"))
            case .dns(let h, let t): return (L("看 %@ 的 %@ 解析", h, t.rawValue), "point.3.connected.trianglepath.dotted", L("回车后才会联网，对比本机和公共解析"))
            case .cert(let h): return (L("看 %@ 的证书", h), "lock.shield", L("回车后才会连这台主机的 443 端口"))
            case .ping(let h): return ("ping \(h)", "waveform.path.ecg", L("回车开始，发 4 个包，约 3 秒"))
            case .port(let h, let p): return (L("测试 %@ 的 %lld 端口", h, p), "square.grid.3x3", L("回车开始，5 秒内没连上就算失败"))
            case .http(let u): return (L("发一个 HEAD 请求：%@", u.absoluteString), "arrow.left.arrow.right", L("回车开始，只取响应头，会跟随跳转"))
            default: return ("", "", "")
            }
        }()
        return [ProviderRow(title: title, detail: note, symbol: symbol, score: 120, commandID: NetCommand.run, payload: raw)]
    }

    // MARK: 我的 IP

    public static func myIP(_ r: MyIPReport) -> [ProviderRow] {
        var rows: [ProviderRow] = []
        var next: [ProviderAction] = []
        if let pub = r.publicIP {
            let country = countryName(pub.country)
            rows.append(fact(pub.ip.text, [L("公网出口 IP"), country].compactMap { $0 }.joined(separator: " · "), symbol: "network", rows.count))
            next.append(goTo(L("查这个 IP"), "magnifyingglass", "ip " + pub.ip.text))
            if let a = r.asn {
                rows.append(fact("AS\(a.asn) · \(a.holder)", [L("运营商 / 机房（ASN）"), a.prefix].compactMap { $0 }.joined(separator: " · "), symbol: "building.2", rows.count))
            }
            switch r.kind {
            case .datacenter: rows.append(fact(L("出口像是代理或机房"), L("只按 ASN 类型推测，不一定准"), symbol: "exclamationmark.shield", rows.count, copy: L("出口像是代理或机房")))
            case .residential: rows.append(fact(L("出口像是家用宽带"), L("只按 ASN 类型推测，不一定准"), symbol: "house", rows.count, copy: L("出口像是家用宽带")))
            case .unknown: if r.asn != nil { rows.append(fact(L("看不出出口类型"), L("ASN 的名字分不出是机房还是宽带"), symbol: "questionmark.circle", rows.count, copy: L("看不出出口类型"))) }
            }
        } else {
            rows.append(ProviderRow(title: L("取不到公网 IP"), detail: L("网络不通，或查询服务暂时不可用，过会再试"), symbol: "network", score: score(0)))
        }
        for a in r.local.sorted(by: { ($0.address.family == .v4 ? 0 : 1, $0.interface) < ($1.address.family == .v4 ? 0 : 1, $1.interface) }).prefix(3) {
            rows.append(fact(a.address.text, L("内网 IP · %@", a.interface), symbol: "wifi", rows.count))
        }
        return finish(rows, next: next)
    }

    // MARK: 查 IP

    public static func ip(_ r: IPReport) -> [ProviderRow] {
        var rows: [ProviderRow] = []
        var next: [ProviderAction] = []
        guard r.scope.isPublic else {
            return finish([fact(r.ip.text, r.scope.explanation, symbol: "network", 0, copy: r.ip.text)], next: [])
        }
        let owner = r.network?.org ?? r.asn?.holder ?? r.network?.name
        let country = countryName(r.network?.country)
        rows.append(fact(r.ip.text, [owner, country].compactMap { $0 }.joined(separator: " · "), symbol: "network", 0))
        if r.lookupFailed {
            rows.append(ProviderRow(title: L("取不到归属信息"), detail: L("查询服务暂时不可用，过会再试"), symbol: "exclamationmark.triangle", score: score(1)))
        }
        if let a = r.asn { rows.append(fact("AS\(a.asn) · \(a.holder)", "ASN", symbol: "building.2", rows.count)) }
        if let n = r.network {
            rows.append(fact([n.name, n.range].compactMap { $0 }.joined(separator: " · "), L("归属网络"), symbol: "point.3.connected.trianglepath.dotted", rows.count))
        }
        rows.append(fact(r.ptr.isEmpty ? L("没有反向解析记录") : joined(r.ptr), L("反向解析"), symbol: "arrow.uturn.backward", rows.count, copy: r.ptr.isEmpty ? nil : r.ptr.joined(separator: ", ")))
        if let host = r.ptr.first, let d = NetHost.domain(host) {
            let parts = d.split(separator: ".")
            let registrable = parts.count > 2 ? parts.suffix(2).joined(separator: ".") : d
            next.append(goTo(L("反查域名"), "globe", "域名 " + registrable))
        }
        return finish(rows, next: next)
    }

    // MARK: 域名信息

    static func daysText(_ days: Int) -> String {
        if days > 0 { return L("还剩 %lld 天", days) }
        if days == 0 { return L("今天到期") }
        return L("已过期 %lld 天", -days)
    }

    public static func domain(_ lookup: DomainLookup, name: String, now: Date, watched: Bool) -> [ProviderRow] {
        switch lookup {
        case .notFound: return [ProviderRow(title: L("没有注册这个域名"), detail: name, symbol: "globe", score: score(0))]
        case .unsupported: return [ProviderRow(title: L("这个后缀没有公开的注册信息服务"), detail: name, symbol: "globe", score: score(0))]
        case .failed: return [ProviderRow(title: name, detail: L("取不到，过会再试"), symbol: "globe", score: score(0))]
        case .found(let i):
            var rows: [ProviderRow] = []
            var trailing: ProviderTrailing?
            if let e = i.expires {
                let d = NetDates.daysLeft(until: e, now: now)
                trailing = ProviderTrailing(value: daysText(d), sub: L("到期 %@", NetDates.dayText(e)), tone: d <= 30 ? .warning : .neutral)
            }
            rows.append(fact(i.name, [L("域名"), i.registrar].compactMap { $0 }.joined(separator: " · "), symbol: "globe", 0, trailing: trailing))
            if let r = i.registrar { rows.append(fact(r, L("注册商"), symbol: "person.text.rectangle", rows.count)) }
            if i.registered != nil || i.expires != nil {
                let a = i.registered.map { NetDates.dayText($0) } ?? "—", b = i.expires.map { NetDates.dayText($0) } ?? "—"
                rows.append(fact("\(a) → \(b)", L("注册 → 到期"), symbol: "calendar", rows.count))
            }
            if !i.status.isEmpty { rows.append(fact(joined(i.status, limit: 3), L("状态"), symbol: "checkmark.seal", rows.count, copy: i.status.joined(separator: ", "))) }
            if !i.nameservers.isEmpty { rows.append(fact(joined(i.nameservers, limit: 3), L("域名服务器"), symbol: "server.rack", rows.count, copy: i.nameservers.joined(separator: ", "))) }
            if i.registrantHidden { rows.append(fact(L("已隐藏"), L("注册人信息"), symbol: "eye.slash", rows.count, copy: L("已隐藏"))) }
            let next: [ProviderAction] = [
                goTo(L("看解析"), "point.3.connected.trianglepath.dotted", "dns " + i.name),
                goTo(L("看证书"), "lock.shield", "证书 " + i.name),
                goTo("ping", "waveform.path.ecg", "ping " + i.name),
                watched ? ProviderAction(title: L("取消关注到期提醒"), symbol: "bell.slash", commandID: NetCommand.watchRemove, payload: i.name)
                        : ProviderAction(title: L("关注到期提醒"), symbol: "bell", commandID: NetCommand.watchAdd, payload: i.name)]
            return finish(rows, next: next)
        }
    }

    // MARK: DNS 对照

    public static func dns(_ r: DNSReport) -> [ProviderRow] {
        func line(_ a: DNSAnswer) -> String {
            switch a.status {
            case .ok: return joined(a.records)
            case .noRecords: return L("没有这类记录")
            case .nxdomain: return L("域名不存在")
            case .failed: return L("没有答案")
            }
        }
        var rows: [ProviderRow] = []
        let (title, hint, symbol): (String, String, String) = {
            switch r.verdict {
            case .consistent: (L("本机和公共解析一致"), "", "checkmark.circle")
            case .publicsDiffer: (L("国内外公共解析不同"), L("本机和其中一家一致"), "info.circle")
            case .localDiffers: (L("本机解析和公共解析不一样"), L("可能被代理改写或被污染"), "exclamationmark.triangle")
            case .localFakeIP: (L("本机解析到了代理的内部地址段（198.18.x.x）"), L("这个域名走了代理分流"), "exclamationmark.triangle")
            case .localFailed: (L("本机解析不出来，公共解析有答案"), "", "exclamationmark.triangle")
            case .publicFailed: (L("公共解析这次没取到，只能看本机的结果"), "", "questionmark.circle")
            case .nothing: (L("本机和公共解析都没有这类记录"), "", "minus.circle")
            }
        }()
        let target = "\(r.host) · \(r.type.rawValue)"
        var summary = ProviderRow(title: title, detail: hint.isEmpty ? target : "\(hint) · \(target)", symbol: symbol, score: score(0), commandID: NetCommand.copy, payload: [title, hint].filter { !$0.isEmpty }.joined(separator: "，"))
        if [.localDiffers, .localFakeIP, .localFailed].contains(r.verdict) { summary.trailing = ProviderTrailing(value: "", sub: L("不一致"), tone: .warning) }
        rows.append(summary)
        rows.append(fact(line(r.local), L("本机解析"), symbol: "desktopcomputer", rows.count, copy: r.local.records.joined(separator: ", ")))
        rows.append(fact(line(r.domestic), L("国内公共解析 · %@", r.domesticProvider.title), symbol: "cloud", rows.count, copy: r.domestic.records.joined(separator: ", ")))
        rows.append(fact(line(r.foreign), L("国外公共解析 · %@", r.foreignProvider.title), symbol: "cloud", rows.count, copy: r.foreign.records.joined(separator: ", ")))
        var next: [ProviderAction] = []
        if r.type == .a || r.type == .aaaa {
            var seen = Set<String>()
            for ip in (r.local.records + r.domestic.records + r.foreign.records) where IPAddress(ip) != nil && seen.insert(ip).inserted && next.count < 3 {
                next.append(goTo(L("查这个 IP：%@", ip), "magnifyingglass", "ip " + ip))
            }
        }
        return finish(rows, next: next)
    }

    // MARK: 证书

    public static func cert(_ result: CertResult, host: String, now: Date) -> [ProviderRow] {
        switch result {
        case .failed(let why):
            let reason: String = switch why {
            case "refused": L("对方拒绝连接 443 端口")
            case "timeout": L("连接超时")
            case "unreachable": L("网络不通")
            case "resolve": L("解析不了这个主机名")
            default: L("没读到证书")
            }
            return [ProviderRow(title: reason, detail: host, symbol: "lock.slash", score: score(0))]
        case .ok(let c):
            let d = NetDates.daysLeft(until: c.notAfter, now: now)
            let mismatch = !c.hostMatches
            let problem = d < 0 || mismatch
            var sub = L("到期 %@", NetDates.dayText(c.notAfter))
            if d >= 0, mismatch { sub = L("证书不覆盖这个域名") }
            var rows = [fact(c.host, [L("证书"), c.issuer].filter { !$0.isEmpty }.joined(separator: " · "), symbol: "lock.shield", 0, trailing: ProviderTrailing(value: daysText(d), sub: sub, tone: problem || d <= 14 ? .warning : .neutral))]
            rows.append(fact(c.issuer.isEmpty ? "—" : c.issuer, L("签发者"), symbol: "checkmark.seal", rows.count))
            rows.append(fact("\(NetDates.dayText(c.notBefore)) → \(NetDates.dayText(c.notAfter))", L("有效期"), symbol: "calendar", rows.count))
            rows.append(fact(c.names.isEmpty ? "—" : joined(c.names, limit: 3), mismatch ? L("覆盖的域名（不含 %@）", c.host) : L("覆盖的域名"), symbol: "list.bullet", rows.count, copy: c.names.joined(separator: ", ")))
            return finish(rows, next: [goTo(L("看域名信息"), "globe", "域名 " + c.host), goTo(L("看解析"), "point.3.connected.trianglepath.dotted", "dns " + c.host)])
        }
    }

    // MARK: 连通

    public static func ping(_ r: PingResult, host: String) -> [ProviderRow] {
        if let e = r.error, r.sent == 0 {
            let t: String = switch e {
            case "resolve": L("解析不了这个主机名")
            case "route": L("没有到这台主机的路由")
            default: L("ping 没跑起来")
            }
            return [ProviderRow(title: t, detail: host, symbol: "waveform.path.ecg", score: score(0))]
        }
        let loss = String(format: "%.0f%%", r.lossPercent)
        let title = r.received == 0 ? L("全部丢失（丢包 %@）", loss) : L("平均 %@ ms · 丢包 %@", String(format: "%.1f", r.avgMs ?? 0), loss)
        var rows = [fact(title, "ping \(host)", symbol: "waveform.path.ecg", 0, trailing: r.received == 0 || r.lossPercent > 0 ? ProviderTrailing(value: "", sub: L("有丢包"), tone: .warning) : nil)]
        if let mn = r.minMs, let mx = r.maxMs { rows.append(fact(String(format: "%.1f / %.1f ms", mn, mx), L("最快 / 最慢"), symbol: "speedometer", rows.count)) }
        rows.append(fact(L("%lld 个包，收到 %lld 个", r.sent, r.received), L("次数"), symbol: "number", rows.count))
        return finish(rows, next: [goTo(L("看域名信息"), "globe", "域名 " + host)].filter { _ in NetHost.domain(host) != nil })
    }

    public static func port(_ r: PortResult, host: String, port: Int) -> [ProviderRow] {
        if r.open {
            return [fact(L("%lld 端口开着", port), "\(host) · " + L("连上用了 %@ ms", String(format: "%.0f", r.ms ?? 0)), symbol: "checkmark.circle", 0)]
        }
        let why: String = switch r.error ?? "" {
        case "refused": L("对方拒绝连接：端口没开，或被防火墙拒绝")
        case "timeout": L("5 秒内没有回应：可能被防火墙丢弃")
        case "unreachable": L("网络不通，到不了这台主机")
        case "resolve": L("解析不了这个主机名")
        default: L("连不上")
        }
        return [ProviderRow(title: L("%lld 端口连不上", port), detail: "\(host) · \(why)", symbol: "xmark.circle", score: score(0), commandID: NetCommand.copy, payload: "\(host):\(port) \(why)")]
    }

    public static func http(_ r: HTTPResult, url: URL) -> [ProviderRow] {
        guard let last = r.hops.last else {
            let t: String = switch r.error ?? "" {
            case "refused": L("对方拒绝连接")
            case "timeout": L("连接超时")
            case "resolve": L("解析不了这个主机名")
            case "tls": L("TLS 握手失败（证书可能有问题）")
            default: L("没取到响应")
            }
            return [ProviderRow(title: t, detail: url.absoluteString, symbol: "xmark.circle", score: score(0), commandID: NetCommand.copy, payload: url.absoluteString)]
        }
        let bad = last.status >= 400
        var rows = [fact("\(last.status) · " + L("共 %@ ms", String(format: "%.0f", r.totalMs)), url.absoluteString, symbol: bad ? "exclamationmark.triangle" : "arrow.left.arrow.right", 0,
                         trailing: r.hops.count > 1 ? ProviderTrailing(value: L("%lld 次跳转", r.hops.count - 1), sub: "", tone: .neutral) : nil)]
        if r.hops.count > 1 {
            for (i, h) in r.hops.enumerated().prefix(5) {
                rows.append(fact(h.location.map { "\(h.status) · \($0)" } ?? "\(h.status)", L("第 %lld 跳 · %@ ms", i + 1, String(format: "%.0f", h.ms)), symbol: "arrow.turn.down.right", rows.count, copy: h.location ?? h.url))
            }
        }
        for h in r.headers.prefix(max(0, 9 - rows.count)) { rows.append(fact(h.value, h.name, symbol: "text.alignleft", rows.count)) }
        if let e = r.error { rows.append(ProviderRow(title: L("没取完：%@", e), detail: "", symbol: "exclamationmark.triangle", score: score(rows.count))) }
        let host = url.host ?? ""
        return finish(rows, next: NetHost.domain(host) != nil ? [goTo(L("看证书"), "lock.shield", "证书 " + host), goTo(L("看解析"), "point.3.connected.trianglepath.dotted", "dns " + host)] : [])
    }

    /// 本机把这个名字解析到了代理的假 IP 段：连通类的结果测的是到代理的那一段
    public static func proxyNote(at i: Int) -> ProviderRow {
        ProviderRow(title: L("这个名字在本机被解析到了代理的内部地址段"), detail: L("这里测到的是到代理的这一段，不是到目标；要测真实线路，直接填它的 IP"), symbol: "exclamationmark.triangle", score: score(i),
                    trailing: ProviderTrailing(value: "", sub: L("经过代理"), tone: .warning))
    }

    // MARK: 子网

    public static func subnet(_ s: Subnet) -> [ProviderRow] {
        let hostBits = s.totalBits - s.prefix
        var rows: [ProviderRow] = []
        if s.family == .v4 {
            rows.append(fact("\(s.network.text)/\(s.prefix)", L("网段"), symbol: "squareshape.split.3x3", 0))
            rows.append(fact(s.mask ?? "", L("子网掩码"), symbol: "number", rows.count, copy: s.mask))
            rows.append(fact(Subnet.countText(s.usableHosts, hostBits: hostBits) + " " + L("个"), L("可用地址数"), symbol: "number", rows.count))
            rows.append(fact(s.prefix >= 31 ? "\(s.network.text) – \(s.last.text)" : "\(s.firstUsable.text) – \(s.lastUsable.text)", L("可用地址范围"), symbol: "arrow.left.and.right", rows.count))
            if s.prefix < 31 { rows.append(fact(s.last.text, L("广播地址"), symbol: "dot.radiowaves.left.and.right", rows.count)) }
            rows.append(fact(s.wildcard ?? "", L("反掩码"), symbol: "number", rows.count, copy: s.wildcard))
        } else {
            rows.append(fact("\(s.network.text)/\(s.prefix)", L("网段"), symbol: "squareshape.split.3x3", 0))
            rows.append(fact("\(s.network.text) – \(s.last.text)", L("地址范围"), symbol: "arrow.left.and.right", rows.count))
            rows.append(fact(Subnet.countText(s.totalAddresses, hostBits: hostBits), L("地址总数"), symbol: "number", rows.count))
        }
        let scope = IPClassifier.scope(of: s.network)
        if scope != .publicNet { rows.append(fact(scope.explanation, L("这个网段"), symbol: "info.circle", rows.count, copy: scope.explanation)) }
        return finish(rows, next: [])
    }

    // MARK: 我的域名

    public static func watched(_ list: [WatchedDomain], now: Date) -> [ProviderRow] {
        guard !list.isEmpty else {
            return [ProviderRow(title: L("还没有关注的域名"), detail: L("打「域名 example.com」，在结果里选「关注到期提醒」"), symbol: "bell", score: score(0))]
        }
        let sorted = list.sorted { (a, b) in
            switch (a.nearestDays(now: now), b.nearestDays(now: now)) {
            case let (x?, y?): return x != y ? x < y : a.name < b.name
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.name < b.name
            }
        }
        return sorted.enumerated().map { i, w in
            var parts: [String] = []
            if let e = w.expires { parts.append(L("域名 %@", daysText(NetDates.daysLeft(until: e, now: now)))) }
            if let c = w.certExpires { parts.append(L("证书 %@", daysText(NetDates.daysLeft(until: c, now: now)))) }
            let near = w.nearestDays(now: now)
            let trailing = near.map { ProviderTrailing(value: daysText($0), sub: parts.joined(separator: " · "), tone: $0 <= 30 ? .warning : .neutral) }
            var row = ProviderRow(title: w.name, detail: w.checkedAt == nil ? L("还没检查，每天检查一次") : L("上次检查 %@", NetDates.dayText(w.checkedAt!)), symbol: "bell", score: score(i),
                                  commandID: NetCommand.goTo, payload: "域名 " + w.name, trailing: trailing)
            row.actions = [ProviderAction(title: L("现在检查一次"), symbol: "arrow.clockwise", commandID: NetCommand.checkNow, payload: w.name),
                           goTo(L("看域名信息"), "globe", "域名 " + w.name), goTo(L("看证书"), "lock.shield", "证书 " + w.name),
                           ProviderAction(title: L("取消关注"), symbol: "bell.slash", commandID: NetCommand.watchRemove, payload: w.name)]
            return row
        }
    }

    // MARK: 到期通知文案

    public static func notice(_ n: WatchNotice) -> (title: String, body: String) {
        let when = n.daysLeft > 0 ? L("还剩 %lld 天到期", n.daysLeft) : (n.daysLeft == 0 ? L("今天到期") : L("已经过期"))
        return (n.kind == .domain ? L("域名快到期了") : L("证书快到期了"), "\(n.domain) · \(when)")
    }

    public static func watchBucket(_ n: Int) -> String { n <= 0 ? "0" : (n <= 3 ? "1-3" : (n <= 10 ? "4-10" : "10+")) }
}
