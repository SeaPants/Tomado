import CoreAudio
import Foundation

/// ほかのアプリがマイクを使っているか（＝通話中か）。使っているかどうかだけを見て、音は聞かないので許可は要らない
enum MicrophoneMonitor {
    static let quietKey = "quietDuringCalls"
    /// 「通話中は音を鳴らさない」設定（既定はオン）
    static var isQuietEnabled: Bool { UserDefaults.standard.object(forKey: quietKey) as? Bool ?? true }

    /// Siri の呼びかけを待つ常駐プロセスは、通話でなくてもマイクを開いている
    private static let ignored: Set<String> = ["com.apple.CoreSpeech", "com.apple.corespeechd", "com.apple.assistantd", "com.apple.siri"]

    static var isInUse: Bool { !activeProcesses().isEmpty }

    /// マイクから音を取り込んでいるアプリ。
    /// 機器ごとの「使用中」だと、ヘッドセットで音楽を聴いているだけでも真になるので、プロセスごとに見る
    static func activeProcesses() -> [String] {
        var address = property(kAudioHardwarePropertyProcessObjectList)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size).compactMap { id in
            var running: UInt32 = 0
            var length = UInt32(MemoryLayout<UInt32>.size)
            var input = property(kAudioProcessPropertyIsRunningInput)
            guard AudioObjectGetPropertyData(id, &input, 0, nil, &length, &running) == noErr, running != 0 else { return nil }
            let name = bundleId(of: id)
            return ignored.contains(name) || name == Bundle.main.bundleIdentifier ? nil : name
        }
    }

    private static func bundleId(of process: AudioObjectID) -> String {
        var address = property(kAudioProcessPropertyBundleID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value) == noErr else { return "" }
        return value?.takeRetainedValue() as String? ?? ""
    }

    private static func property(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }
}
