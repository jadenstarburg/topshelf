import AudioToolbox
import Combine
import CoreAudio
import Foundation

/// A speaker, headphones, AirPods, display or AirPlay device sound can go to.
struct AudioOutput: Identifiable, Equatable {
    enum Kind { case builtIn, headphones, bluetooth, airPlay, display, usb, other }

    let id: AudioObjectID
    let name: String
    let kind: Kind

    var symbol: String {
        switch kind {
        case .builtIn: return "laptopcomputer"
        case .headphones: return "headphones"
        case .bluetooth: return name.localizedCaseInsensitiveContains("airpods") ? "airpods" : "headphones"
        case .airPlay: return "airplayaudio"
        case .display: return "display"
        case .usb: return "hifispeaker"
        case .other: return "speaker.wave.2"
        }
    }
}

/// Lists the Mac's sound outputs and switches between them, like the Sound
/// menu in the menu bar. Public CoreAudio, so no permission is needed.
///
/// AirPlay speakers (HomePods, Apple TVs) appear only as macOS lists them:
/// usually one "AirPlay" entry, or the speaker itself once you've used it.
/// Picking individual AirPlay speakers needs Apple's own picker.
final class AudioOutputModel: ObservableObject {
    @Published private(set) var outputs: [AudioOutput] = []
    @Published private(set) var currentID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)

    var current: AudioOutput? { outputs.first { $0.id == currentID } }

    private var listener: AudioObjectPropertyListenerBlock?
    private static var devicesAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    private static var defaultAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)

    func start() {
        guard listener == nil else { return }
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.refresh() }
        self.listener = listener
        let system = AudioObjectID(kAudioObjectSystemObject)
        var devices = AudioOutputModel.devicesAddress
        var output = AudioOutputModel.defaultAddress
        AudioObjectAddPropertyListenerBlock(system, &devices, .main, listener)
        AudioObjectAddPropertyListenerBlock(system, &output, .main, listener)
        refresh()
    }

    func stop() {
        guard let listener else { return }
        let system = AudioObjectID(kAudioObjectSystemObject)
        var devices = AudioOutputModel.devicesAddress
        var output = AudioOutputModel.defaultAddress
        AudioObjectRemovePropertyListenerBlock(system, &devices, .main, listener)
        AudioObjectRemovePropertyListenerBlock(system, &output, .main, listener)
        self.listener = nil
    }

    func refresh() {
        let list = AudioOutputModel.readOutputs()
        if list != outputs { outputs = list }
        let id = AudioOutputModel.readDefault()
        if id != currentID { currentID = id }
    }

    /// Sends sound (and alert sounds) to this output.
    func select(_ output: AudioOutput) {
        var id = output.id
        let size = UInt32(MemoryLayout<AudioObjectID>.size)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioOutputModel.defaultAddress
        AudioObjectSetPropertyData(system, &address, 0, nil, size, &id)
        var alerts = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectSetPropertyData(system, &alerts, 0, nil, size, &id)
        refresh()
    }

    /// For smoke tests.
    func loadSample(_ outputs: [AudioOutput], current: AudioObjectID) {
        self.outputs = outputs
        currentID = current
    }

    // MARK: Reading CoreAudio

    private static func readDefault() -> AudioObjectID {
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = defaultAddress
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return id
    }

    private static func readOutputs() -> [AudioOutput] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = devicesAddress
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard hasOutput(id), !isHidden(id), let name = string(id, kAudioObjectPropertyName) else { return nil }
            return AudioOutput(id: id, name: name, kind: kind(id, name: name))
        }
    }

    private static func hasOutput(_ id: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
    }

    /// Virtual devices (aggregate helpers, screen-recording drivers) that the
    /// Sound menu hides too.
    private static func isHidden(_ id: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyIsHidden, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var hidden: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &hidden) == noErr else { return false }
        return hidden != 0
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func kind(_ id: AudioObjectID, name: String) -> AudioOutput.Kind {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(id, &address, 0, nil, &size, &transport)
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn:
            return name.localizedCaseInsensitiveContains("headphone") ? .headphones : .builtIn
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return .bluetooth
        case kAudioDeviceTransportTypeAirPlay: return .airPlay
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return .display
        case kAudioDeviceTransportTypeUSB: return .usb
        default: return .other
        }
    }
}
