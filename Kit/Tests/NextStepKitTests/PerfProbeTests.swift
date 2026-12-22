import XCTest
@testable import NextStepKit

/// 2026-12-22 卡顿第二轮：把「每敲一个字」的同步搜索拆到各段，只打印数字。
/// 默认跳过；要跑时带上数据库副本：`ZAPTHEN_PERF_DB=<sqlite 副本> swift test -c release -Xswiftc -enable-testing --filter PerfProbeTests`
@MainActor
final class PerfProbeTests: XCTestCase {
    private func median(_ xs: [Double]) -> Double { let s = xs.sorted(); return s[s.count / 2] }
    private func time(_ n: Int = 15, _ body: () -> Void) -> Double {
        var out: [Double] = []
        for _ in 0..<n { let t = CFAbsoluteTimeGetCurrent(); body(); out.append((CFAbsoluteTimeGetCurrent() - t) * 1000) }
        return median(out)
    }

    func testSearchBreakdown() throws {
        guard let path = ProcessInfo.processInfo.environment["ZAPTHEN_PERF_DB"] else { throw XCTSkip("没给 ZAPTHEN_PERF_DB") }
        let store = try Store(path: path)
        let clips = (try? store.recentClips(limit: Store.clipFetchLimit)) ?? []
        let apps = AppIndexer.scan()
        _ = PanelSearch.prewarm(apps: apps)
        var s = PanelSearchSources(apps: apps, clips: clips)
        s.toolContext = ToolContext.live()
        let chars = clips.reduce(0) { $0 + $1.text.count }
        print("probe: apps=\(apps.count) clips=\(clips.count) clipChars=\(chars) maxClip=\(clips.map(\.text.count).max() ?? 0)")

        for q in ["w", "we", "wei", "fanyi", "jisuan", "合同", "zapthen", "xyzq"] {
            let full = time { _ = PanelSearch.run(query: q, sources: s) }
            var noClips = s; noClips.clips = []
            let withoutClips = time { _ = PanelSearch.run(query: q, sources: noClips) }
            var noApps = noClips; noApps.apps = []
            let withoutApps = time { _ = PanelSearch.run(query: q, sources: noApps) }
            let nq = Pinyin.normalizeQuery(q)
            let appsOnly = time { for a in apps { _ = NameMatch.best(query: nq, names: a.names) } }
            let settingsOnly = time { for it in s.settings { _ = NameMatch.best(query: nq, names: it.searchNames) } }
            let ownOnly = time { for it in ZapthenSettingsIndex.items { _ = NameMatch.best(query: nq, names: [it.title] + it.aliases) } }
            let loaded = s.toolContext!.enabled
            let providers = time { _ = s.providers.hits(for: q, loaded: loaded) }
            let parse = time { _ = ToolParser.parse(q, ctx: s.toolContext!) }
            let calc = time { _ = Calculator.evaluate(q) }
            let needle = q.lowercased()
            let clipLower = time { for c in clips where c.image == nil { _ = c.text.lowercased().contains(needle) } }
            print(String(format: "probe q=%@ full=%.1f 去掉剪贴板=%.1f 再去掉App=%.1f | App匹配=%.1f 系统设置=%.1f 自家设置=%.1f 提供者=%.1f 小工具解析=%.1f 算式=%.1f 剪贴板全扫=%.1f",
                         q, full, withoutClips, withoutApps, appsOnly, settingsOnly, ownOnly, providers, parse, calc, clipLower))
        }
    }
}
