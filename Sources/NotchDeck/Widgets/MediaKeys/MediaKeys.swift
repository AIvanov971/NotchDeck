import AppKit
import ApplicationServices
import AudioToolbox
import CoreAudio

/// Intercepts the volume and brightness keys, applies the change itself, and
/// shows the level inside the notch instead of the system HUD.
/// Requires Accessibility permission; without it the system HUD is left alone.
final class MediaKeyController {
    private let vm: NotchViewModel
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var retryTimer: Timer?

    // NX_KEYTYPE_* values from IOKit/hidsystem/ev_keymap.h
    private enum AuxKey: Int {
        case soundUp = 0, soundDown = 1, brightnessUp = 2, brightnessDown = 3, mute = 7
    }
    // Keycodes some keyboards send for brightness as ordinary key events.
    private let brightnessUpKeyCode: Int64 = 144
    private let brightnessDownKeyCode: Int64 = 145

    init(vm: NotchViewModel) {
        self.vm = vm
    }

    var isActive: Bool { tap != nil }

    func start(promptForPermission: Bool) {
        if promptForPermission {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        }
        if AXIsProcessTrusted() {
            installTap()
        } else {
            // Wait for the user to grant Accessibility, then install the tap.
            retryTimer?.invalidate()
            retryTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] timer in
                guard AXIsProcessTrusted() else { return }
                timer.invalidate()
                self?.retryTimer = nil
                self?.installTap()
            }
        }
    }

    func stop() {
        retryTimer?.invalidate()
        retryTimer = nil
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }

    private func installTap() {
        guard tap == nil else { return }
        let systemDefined: CGEventMask = 1 << 14 // NX_SYSDEFINED
        let keys: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap,
                                          place: .headInsertEventTap,
                                          options: .defaultTap,
                                          eventsOfInterest: systemDefined | keys,
                                          callback: mediaKeyTapCallback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            NSLog("NotchDeck: could not create media key event tap")
            return
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
    }

    fileprivate func reenable() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    /// Returns true when the event was handled and should be swallowed.
    fileprivate func handle(type: CGEventType, event: CGEvent) -> Bool {
        guard vm.settings.replaceSystemHUD else { return false }

        if type == .keyDown || type == .keyUp {
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            guard code == brightnessUpKeyCode || code == brightnessDownKeyCode else { return false }
            guard DisplayBrightness.isAvailable else { return false }
            if type == .keyDown {
                changeBrightness(up: code == brightnessUpKeyCode, fine: isFine(event.flags))
            }
            return true
        }

        guard type.rawValue == 14,
              let ns = NSEvent(cgEvent: event),
              ns.type == .systemDefined,
              ns.subtype.rawValue == 8 else { return false }

        let data1 = ns.data1
        guard let key = AuxKey(rawValue: (data1 & 0xFFFF_0000) >> 16) else { return false }
        let flags = data1 & 0x0000_FFFF
        let isDown = ((flags & 0xFF00) >> 8) == 0x0A
        let fine = isFine(event.flags)

        switch key {
        case .soundUp, .soundDown, .mute:
            guard SystemAudio.canControlVolume else { return false }
            if isDown {
                switch key {
                case .mute: toggleMute()
                default: changeVolume(up: key == .soundUp, fine: fine)
                }
            }
            return true
        case .brightnessUp, .brightnessDown:
            guard DisplayBrightness.isAvailable else { return false }
            if isDown { changeBrightness(up: key == .brightnessUp, fine: fine) }
            return true
        }
    }

    private func isFine(_ flags: CGEventFlags) -> Bool {
        flags.contains(.maskAlternate) && flags.contains(.maskShift)
    }

    private func changeVolume(up: Bool, fine: Bool) {
        let step: Float = fine ? 1 / 64 : 1 / 16
        let current = SystemAudio.volume ?? 0
        let next = max(0, min(1, current + (up ? step : -step)))
        SystemAudio.setVolume(next)
        if up && SystemAudio.isMuted { SystemAudio.setMuted(false) }
        vm.showTransient(.volume(level: next, muted: SystemAudio.isMuted))
    }

    private func toggleMute() {
        let muted = !SystemAudio.isMuted
        SystemAudio.setMuted(muted)
        vm.showTransient(.volume(level: SystemAudio.volume ?? 0, muted: muted))
    }

    private func changeBrightness(up: Bool, fine: Bool) {
        let step: Float = fine ? 1 / 64 : 1 / 16
        let current = DisplayBrightness.brightness ?? 0.5
        let next = max(0, min(1, current + (up ? step : -step)))
        DisplayBrightness.setBrightness(next)
        vm.showTransient(.brightness(level: next))
    }
}

private func mediaKeyTapCallback(proxy: CGEventTapProxy,
                                 type: CGEventType,
                                 event: CGEvent,
                                 refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let controller = Unmanaged<MediaKeyController>.fromOpaque(refcon).takeUnretainedValue()
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        controller.reenable()
        return Unmanaged.passUnretained(event)
    }
    return controller.handle(type: type, event: event) ? nil : Unmanaged.passUnretained(event)
}

// MARK: - CoreAudio volume

enum SystemAudio {
    private static func address(_ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static var outputDevice: AudioDeviceID? {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return status == noErr && id != 0 ? id : nil
    }

    static var canControlVolume: Bool {
        guard let device = outputDevice else { return false }
        var addr = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(device, &addr),
              AudioObjectIsPropertySettable(device, &addr, &settable) == noErr else { return false }
        return settable.boolValue
    }

    static var volume: Float? {
        guard let device = outputDevice else { return nil }
        var value = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        var addr = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        return AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value) == noErr ? value : nil
    }

    static func setVolume(_ newValue: Float) {
        guard let device = outputDevice else { return }
        var value = Float32(newValue)
        var addr = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
    }

    static var isMuted: Bool {
        guard let device = outputDevice else { return false }
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        var addr = address(kAudioDevicePropertyMute)
        return AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value) == noErr && value != 0
    }

    static func setMuted(_ muted: Bool) {
        guard let device = outputDevice else { return }
        var value = UInt32(muted ? 1 : 0)
        var addr = address(kAudioDevicePropertyMute)
        AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
    }
}

// MARK: - Built-in display brightness (private DisplayServices framework)

enum DisplayBrightness {
    private typealias GetFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static let getFn: GetFn? = symbol("DisplayServicesGetBrightness")
    private static let setFn: SetFn? = symbol("DisplayServicesSetBrightness")

    private static func symbol<T>(_ name: String) -> T? {
        guard let handle, let sym = dlsym(handle, name) else { return nil }
        return unsafeBitCast(sym, to: T.self)
    }

    private static var builtInDisplay: CGDirectDisplayID? {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return nil }
        return displays.first { CGDisplayIsBuiltin($0) != 0 }
    }

    static var isAvailable: Bool { getFn != nil && setFn != nil && builtInDisplay != nil && brightness != nil }

    static var brightness: Float? {
        guard let getFn, let display = builtInDisplay else { return nil }
        var value: Float = 0
        return getFn(display, &value) == 0 ? value : nil
    }

    static func setBrightness(_ value: Float) {
        guard let setFn, let display = builtInDisplay else { return }
        _ = setFn(display, value)
    }
}
