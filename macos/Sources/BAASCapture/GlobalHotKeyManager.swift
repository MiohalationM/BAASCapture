import AppKit
import Carbon
import Foundation
import BAASCaptureCore

/// Native Carbon global hotkey manager (works globally across apps without macOS Accessibility permission).
@MainActor
final class GlobalHotKeyManager {
    private static let signature: OSType = 0x42434150 // 'BCAP'

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [HotKeyAction: EventHotKeyRef] = [:]
    private var onTrigger: ((HotKeyAction) -> Void)?

    init(onTrigger: @escaping (HotKeyAction) -> Void) {
        self.onTrigger = onTrigger
        installEventHandler()
    }

    func teardown() {
        unregisterAll()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }

    private func installEventHandler() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, userData -> OSStatus in
                guard let eventRef, let userData else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr else { return status }
                let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                let cid = hotKeyID.id
                DispatchQueue.main.async {
                    manager.handleCarbonHotKey(id: cid)
                }
                return noErr
            },
            1,
            &eventSpec,
            selfPtr,
            &eventHandlerRef
        )
    }

    private func handleCarbonHotKey(id: UInt32) {
        guard let action = HotKeyAction.allCases.first(where: { $0.carbonID == id }) else { return }
        onTrigger?(action)
    }

    @discardableResult
    func register(map: ShortcutMap) -> [HotKeyAction] {
        unregisterAll()
        var failed: [HotKeyAction] = []
        for action in HotKeyAction.allCases {
            let spec = map.spec(for: action)
            guard spec.hasModifier else { continue }
            var modifiers: UInt32 = 0
            if spec.option { modifiers |= UInt32(optionKey) }
            if spec.shift { modifiers |= UInt32(shiftKey) }
            if spec.command { modifiers |= UInt32(cmdKey) }
            if spec.control { modifiers |= UInt32(controlKey) }

            let hotKeyID = EventHotKeyID(signature: Self.signature, id: action.carbonID)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                spec.keyCode,
                modifiers,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                hotKeyRefs[action] = ref
            } else {
                failed.append(action)
            }
        }
        return failed
    }

    func unregisterAll() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
    }
}

@MainActor
enum SoundFeedback {
    private static let shutterPaths = [
        "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif",
        "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Shutter.aif",
        "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Grab.aif"
    ]

    private static let shutter: NSSound? = {
        if let path = shutterPaths.first(where: { FileManager.default.isReadableFile(atPath: $0) }),
           let sound = NSSound(contentsOfFile: path, byReference: false) {
            sound.volume = 0.85
            return sound
        }
        return NSSound(named: NSSound.Name("Tink"))
    }()

    static func playShutter() {
        if shutter?.isPlaying == true { shutter?.stop() }
        shutter?.play()
    }

    static func playWarning() {
        NSSound(named: NSSound.Name("Basso"))?.play()
    }

    static func playStep() {
        NSSound(named: NSSound.Name("Pop"))?.play()
    }
}
