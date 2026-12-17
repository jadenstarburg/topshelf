import AudioToolbox
import CoreAudio
import CoreGraphics
import Foundation

enum LevelKind {
    case volume, brightness
}

struct LevelChange: Equatable {
    let kind: LevelKind
    /// 0...1
    let level: Double
    var muted = false
}

/// Watches system volume and the built-in display's brightness, so a slim level
/// bar can peek under the notch when you change either. Watch-only: Apple's own
/// on-screen indicator still appears too, because hiding it would mean
/// intercepting the keys (an event tap and the Accessibility permission).
///
/// Volume comes from CoreAudio, which says when it changes. Brightness has no
/// public API: it is read from the private DisplayServices framework five times
/// a second. If a macOS update removes that, brightness simply stops reporting.
final class LevelsModel {
    /// Called on the main queue.
    var onChange: ((LevelChange) -> Void)?
    /// Whether a level bar of this kind is on screen right now (lets smaller
    /// brightness steps through once the bar is already showing).
    var isShowing: (LevelKind) -> Bool = { _ in false }

    private var device = AudioObjectID(kAudioObjectUnknown)
    private var lastVolume: (level: Double, muted: Bool)?
    private var deviceListener: AudioObjectPropertyListenerBlock?
    private var volumeListener: AudioObjectPropertyListenerBlock?
    private var brightnessTimer: Timer?
    private var lastBrightness: Double?
    private var getBrightness: GetBrightness?
    private var display = CGDirectDisplayID(0)

    private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32

    func start() {
        startVolume()
        startBrightness()
    }

    func stop() {
        stopListening(to: device)
        if let deviceListener {
            var address = LevelsModel.defaultOutputAddress
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, deviceListener)
        }
        deviceListener = nil
        brightnessTimer?.invalidate()
        brightnessTimer = nil
    }

    // MARK: Volume

    private static var defaultOutputAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    /// The volume the menu bar shows, whatever the device's channel layout.
    private static var volumeAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain
    )
    private static var muteAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyMute,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain
    )

    private func startVolume() {
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.outputDeviceChanged() }
        deviceListener = listener
        var address = LevelsModel.defaultOutputAddress
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        outputDeviceChanged()
    }

    /// Headphones in, AirPods connected...: follow the new device. Its volume
    /// becomes the new baseline without a peek.
    private func outputDeviceChanged() {
        stopListening(to: device)
        device = LevelsModel.defaultOutputDevice()
        lastVolume = readVolume()
        guard device != kAudioObjectUnknown else { return }
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.volumeChanged() }
        volumeListener = listener
        var volume = LevelsModel.volumeAddress
        var mute = LevelsModel.muteAddress
        AudioObjectAddPropertyListenerBlock(device, &volume, .main, listener)
        AudioObjectAddPropertyListenerBlock(device, &mute, .main, listener)
    }

    private func stopListening(to device: AudioObjectID) {
        guard device != kAudioObjectUnknown, let volumeListener else { return }
        var volume = LevelsModel.volumeAddress
        var mute = LevelsModel.muteAddress
        AudioObjectRemovePropertyListenerBlock(device, &volume, .main, volumeListener)
        AudioObjectRemovePropertyListenerBlock(device, &mute, .main, volumeListener)
        self.volumeListener = nil
    }

    private func volumeChanged() {
        guard let now = readVolume() else { return }
        defer { lastVolume = now }
        // CoreAudio sometimes reports the same value twice.
        if let last = lastVolume, abs(last.level - now.level) < 0.001, last.muted == now.muted { return }
        onChange?(LevelChange(kind: .volume, level: now.level, muted: now.muted))
    }

    private func readVolume() -> (level: Double, muted: Bool)? {
        guard device != kAudioObjectUnknown else { return nil }
        var volume = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        var address = LevelsModel.volumeAddress
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &volume) == noErr else { return nil }
        var muted = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        var muteAddress = LevelsModel.muteAddress
        if AudioObjectGetPropertyData(device, &muteAddress, 0, nil, &size, &muted) != noErr { muted = 0 }
        return (Double(volume), muted != 0)
    }

    private static func defaultOutputDevice() -> AudioObjectID {
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = defaultOutputAddress
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return device
    }

    // MARK: Brightness

    private func startBrightness() {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
              let symbol = dlsym(handle, "DisplayServicesGetBrightness") else { return }
        getBrightness = unsafeBitCast(symbol, to: GetBrightness.self)
        // The built-in screen: the one with the notch and the brightness keys.
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        var count = UInt32(0)
        CGGetOnlineDisplayList(16, &displays, &count)
        guard let builtIn = displays.prefix(Int(count)).first(where: { CGDisplayIsBuiltin($0) != 0 }) else { return }
        display = builtIn
        lastBrightness = readBrightness()
        // Added in .common mode like the app's other timers, so the bar keeps up
        // while a menu is open.
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            self?.pollBrightness()
        }.relaxed()
        RunLoop.main.add(timer, forMode: .common)
        brightnessTimer = timer
    }

    private func pollBrightness() {
        // Screen off: nothing to show. Forget the last reading so the first one
        // after waking is taken as the starting point, not as a key press.
        guard ScreenAwake.shared.isAwake else {
            lastBrightness = nil
            return
        }
        guard let now = readBrightness() else { return }
        let last = lastBrightness
        lastBrightness = now
        if LevelsModel.isDeliberateBrightnessChange(from: last, to: now, barShowing: isShowing(.brightness)) {
            onChange?(LevelChange(kind: .brightness, level: now))
        }
    }

    private func readBrightness() -> Double? {
        guard let getBrightness else { return nil }
        var value = Float(0)
        guard getBrightness(display, &value) == 0 else { return nil }
        return Double(value)
    }

    /// A brightness key moves the screen by a sixteenth (about 6%) at a time;
    /// auto-brightness drifts by fractions of a percent per reading. So only a
    /// jump of 2.5% or more counts as you, except that once the bar is showing,
    /// every visible change keeps it up to date.
    static func isDeliberateBrightnessChange(from last: Double?, to now: Double, barShowing: Bool) -> Bool {
        guard let last else { return false }
        let change = abs(now - last)
        return change >= 0.025 || (barShowing && change >= 0.002)
    }
}
