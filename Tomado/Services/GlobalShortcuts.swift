import AppKit
import Carbon.HIToolbox

/// ほかのアプリを使っていても効くショートカット（⌃⌥P 再生/一時停止、⌃⌥I クイックキャプチャ）
/// RegisterEventHotKey はアクセシビリティの許可がいらず、登録したキー以外は何も見ない
@MainActor
final class GlobalShortcuts {
    static let shared = GlobalShortcuts()
    static let enabledKey = "globalShortcuts"

    private static let signature: OSType = 0x544D_444F  // "TMDO"
    private var hotKeys: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?

    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    func apply() {
        hotKeys.forEach { UnregisterEventHotKey($0) }
        hotKeys = []
        guard Self.isEnabled else { return }
        installHandler()
        register(id: 1, keyCode: kVK_ANSI_P)
        register(id: 2, keyCode: kVK_ANSI_I)
    }

    private func register(id: UInt32, keyCode: Int) {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(keyCode), UInt32(controlKey | optionKey),
            EventHotKeyID(signature: Self.signature, id: id), GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref { hotKeys.append(ref) }
    }

    private func installHandler() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKey = EventHotKeyID()
            GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
            let id = hotKey.id
            Task { @MainActor in
                switch id {
                case 1: TomadoAppDelegate.shared?.toggleTimer()
                case 2: QuickCaptureController.shared.show()
                default: break
                }
            }
            return noErr
        }, 1, &spec, nil, &handler)
    }
}
