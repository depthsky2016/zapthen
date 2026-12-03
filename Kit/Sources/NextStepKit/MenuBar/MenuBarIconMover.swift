import AppKit
import ApplicationServices

// 0.57.0 设置页里拖图标换组：系统没有挪别家图标的接口，只能替用户做一次 ⌘ 拖动。
// 只在用户亲手拖放之后触发，一次约 0.3 秒，做完光标回原位。直接把事件发给 MenuBarAgent 或图标所属进程不起作用（2026-11-07 探针）。

public enum MenuBarMoveResult: Sendable, Equatable {
    case moved
    /// 图标在系统的 « 里，读不到位置，拖不了
    case notInBar
    case failed
}

public enum MenuBarIconMover {
    private struct Item { let element: AXUIElement; let frame: CGRect }

    /// `ownerPID`：细线 / « 属于哪个进程。App 里就是自己；从测试进程里真机验证时传 Zapthen 的进程号
    public static func move(appPath: String, toHidden: Bool, ownerPID: pid_t = getpid()) -> MenuBarMoveResult {
        let app = URL(fileURLWithPath: appPath).deletingPathExtension().lastPathComponent
        guard AXIsProcessTrusted() else { Log.error("menubar", "挪图标 \(app) 没有辅助功能权限"); return .failed }
        var attempts = 0
        while attempts < 3 {
            let items = read(appPath)
            guard !items.isEmpty, let divider = dividerFrame(ownerPID) else {
                Log.info("menubar", "挪图标 \(app) 读不到 图标=\(items.count) 细线=\(dividerFrame(ownerPID) != nil)")
                return .notInBar
            }
            guard let item = items.first(where: { wrongSide($0.frame, divider, toHidden: toHidden) }) else { return .moved }
            attempts += 1
            let x = dropX(divider, toHidden: toHidden, attempt: attempts)
            Log.info("menubar", "挪图标 \(app) 第\(attempts)次 去\(toHidden ? "藏起" : "显示") 图标=\(span(item.frame)) 细线=\(span(divider)) 落点=\(Int(x)) 邻项=\(ownNeighbors(divider))")
            drag(item.frame, to: x)
            usleep(350_000)
        }
        let items = read(appPath)
        guard let divider = dividerFrame(ownerPID), !items.isEmpty else {
            Log.error("menubar", "挪图标 \(app) 拖完读不到 图标=\(items.count)")
            return .failed
        }
        let wrong = items.contains { wrongSide($0.frame, divider, toHidden: toHidden) }
        if wrong { Log.error("menubar", "挪图标 \(app) 三次没过线 图标=\(items.map { span($0.frame) }) 细线=\(span(divider))") }
        return wrong ? .failed : .moved
    }

    static func wrongSide(_ frame: CGRect, _ divider: CGRect, toHidden: Bool) -> Bool {
        toHidden ? frame.midX > divider.midX : frame.midX < divider.midX
    }

    /// 落点贴着细线；第二次起再往外一点，防止落在细线自己身上
    static func dropX(_ divider: CGRect, toHidden: Bool, attempt: Int) -> CGFloat {
        let gap = CGFloat(attempt) * 3
        return toHidden ? divider.minX - gap : divider.maxX + gap
    }

    private static func drag(_ frame: CGRect, to x: CGFloat) {
        let from = CGPoint(x: frame.midX, y: frame.midY), to = CGPoint(x: x, y: frame.midY)
        let saved = CGEvent(source: nil)?.location
        let source = CGEventSource(stateID: .hidSystemState)
        CGDisplayHideCursor(CGMainDisplayID())
        defer {
            if let saved { CGWarpMouseCursorPosition(saved) }
            CGDisplayShowCursor(CGMainDisplayID())
        }
        func post(_ type: CGEventType, _ point: CGPoint) {
            guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left) else { return }
            event.flags = .maskCommand
            event.post(tap: .cghidEventTap)
            usleep(25_000)
        }
        post(.mouseMoved, from)
        post(.leftMouseDown, from)
        for step in 1...6 {
            let t = CGFloat(step) / 6
            post(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y))
        }
        post(.leftMouseUp, to)
    }

    private static func read(_ appPath: String) -> [Item] {
        var out: [Item] = []
        for app in NSWorkspace.shared.runningApplications {
            guard let url = app.bundleURL ?? app.executableURL, MenuBarIconSplit.outerApp(url.path) == appPath else { continue }
            out += items(app.processIdentifier).compactMap { e in frame(e).map { Item(element: e, frame: $0) } }
        }
        return out.sorted { $0.frame.minX < $1.frame.minX }
    }

    private static func span(_ r: CGRect) -> String { "\(Int(r.minX))-\(Int(r.maxX))" }

    /// 分界左右 30 点内自己的其他项（主图标等）
    private static func ownNeighbors(_ divider: CGRect) -> Int {
        items(getpid()).compactMap(frame).filter { $0 != divider && abs($0.midX - divider.midX) < 30 }.count
    }

    /// 分界：细线，无刘海屏上连同紧挨它右边的填充段和 «（放出时宽 0 但各占一格）。落点按整段算，挪过去的图标不会夹进这三样中间
    private static func dividerFrame(_ ownerPID: pid_t) -> CGRect? {
        let ids: Set<String> = [MenuBarIconReader.dividerID, "zapthen-tidy-filler", "zapthen-tidy-chevron"]
        let frames = items(ownerPID).filter { ids.contains((value($0, kAXIdentifierAttribute) as? String) ?? "") }.compactMap(frame).filter { $0.minX > 0 }
        guard let first = frames.first else { return nil }
        return frames.dropFirst().reduce(first) { $0.union($1) }
    }

    private static func items(_ pid: pid_t) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let bar = value(app, "AXExtrasMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return [] }
        return (value(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    private static func value(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var out: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, key as CFString, &out) == .success ? out : nil
    }

    private static func frame(_ element: AXUIElement) -> CGRect? {
        guard let a = value(element, kAXPositionAttribute), let b = value(element, kAXSizeAttribute),
              CFGetTypeID(a) == AXValueGetTypeID(), CFGetTypeID(b) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        guard AXValueGetValue(a as! AXValue, .cgPoint, &p), AXValueGetValue(b as! AXValue, .cgSize, &s) else { return nil }
        return CGRect(origin: p, size: s)
    }
}
