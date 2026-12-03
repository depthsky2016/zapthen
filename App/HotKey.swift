import Carbon.HIToolbox

/// 全局快捷键（Carbon RegisterEventHotKey，不需要任何权限）
final class HotKey {
    private var ref: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private let handler: () -> Void
    private let id: UInt32
    /// 最近一次登记失败的系统返回码（写启动日志用；成功时不动）
    nonisolated(unsafe) static var lastFailureStatus: OSStatus = noErr

    /// id 区分同一个 App 里的多个全局快捷键：每个处理器会收到全部热键事件，只认自己 id 的那个
    init?(keyCode: UInt32, modifiers: UInt32, id: UInt32 = 1, handler: @escaping () -> Void) {
        self.handler = handler
        self.id = id
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let userData, let event else { return OSStatus(eventNotHandledErr) }
            var hk = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                    MemoryLayout<EventHotKeyID>.size, nil, &hk) == noErr else { return OSStatus(eventNotHandledErr) }
            let me = Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue()
            guard hk.id == me.id else { return OSStatus(eventNotHandledErr) }
            me.handler()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handlerRef)
        guard status == noErr else { Self.lastFailureStatus = status; return nil }
        let hkID = EventHotKeyID(signature: OSType(0x4E58_5350), id: id)   // 'NXSP'
        let registered = RegisterEventHotKey(keyCode, modifiers, hkID, GetApplicationEventTarget(), 0, &ref)
        guard registered == noErr else { Self.lastFailureStatus = registered; return nil }
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }
}
