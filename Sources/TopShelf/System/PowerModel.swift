import Foundation
import IOKit.ps

/// One look at the battery and charger.
struct PowerReading: Equatable {
    var hasBattery = false
    var onAC = false
    var percent = 0
    var charging = false
    /// macOS's estimate; nil while it's still working one out (right after a change).
    var minutesToEmpty: Int?
    var adapterWatts: Int?
}

/// Something about power worth a peek under the notch.
enum PowerEvent: Equatable {
    case pluggedIn(PowerReading)
    case unplugged(PowerReading)
    /// Crossed one of `lowThresholds` while on battery.
    case low(PowerReading)
}

/// Watches the battery and charger and reports the moments worth a glance:
/// plugging in (with the charger's wattage), unplugging (with time left), and
/// the battery running low. Uses IOKit's power-source notifications, which need
/// no permission. Macs without a battery never report anything.
final class PowerModel: ObservableObject {
    @Published private(set) var reading = PowerReading()

    /// Called on the main queue.
    var onEvent: ((PowerEvent) -> Void)?

    /// Battery percentages that trigger a "battery low" peek, once each per discharge.
    static let lowThresholds = [20, 10]

    private var source: CFRunLoopSource?
    private var alerted = Set<Int>()
    private var pending: DispatchWorkItem?

    func start() {
        guard source == nil else { return }
        reading = PowerModel.read()
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<PowerModel>.fromOpaque(context).takeUnretainedValue().changed()
        }, context)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        self.source = source
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode) }
        source = nil
    }

    private func changed() {
        let old = reading
        let new = PowerModel.read()
        reading = new
        guard new.hasBattery, old.onAC != new.onAC || PowerModel.event(from: old, to: new, alerted: alerted) != nil else { return }
        if old.onAC != new.onAC {
            // Wait a moment before announcing a plug change: the charger's wattage
            // and the new time estimate arrive just after the plug event, and a
            // cable wiggled in and out shouldn't announce anything at all.
            pending?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                let settled = PowerModel.read()
                self.reading = settled
                guard settled.onAC == new.onAC else { return }
                self.announce(PowerModel.event(from: old, to: settled, alerted: self.alerted))
            }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
        } else {
            announce(PowerModel.event(from: old, to: new, alerted: alerted))
        }
    }

    private func announce(_ event: PowerEvent?) {
        guard let event else { return }
        switch event {
        case .pluggedIn:
            alerted.removeAll()
        case .unplugged:
            break
        case .low(let reading):
            alerted.formUnion(PowerModel.lowThresholds.filter { reading.percent <= $0 })
        }
        onEvent?(event)
    }

    /// What, if anything, changed from `old` to `new` that is worth a peek.
    /// Plain logic so it can be checked without unplugging anything.
    static func event(from old: PowerReading, to new: PowerReading, alerted: Set<Int>) -> PowerEvent? {
        guard new.hasBattery else { return nil }
        if !old.onAC, new.onAC { return .pluggedIn(new) }
        if old.onAC, !new.onAC { return .unplugged(new) }
        if !new.onAC,
           lowThresholds.contains(where: { new.percent <= $0 && old.percent > $0 && !alerted.contains($0) }) {
            return .low(new)
        }
        return nil
    }

    static func read() -> PowerReading {
        var reading = PowerReading()
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return reading }
        for source in list {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            reading.hasBattery = true
            reading.onAC = description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            let current = description[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = description[kIOPSMaxCapacityKey] as? Int ?? 100
            reading.percent = max > 0 ? Int((Double(current) / Double(max) * 100).rounded()) : current
            reading.charging = description[kIOPSIsChargingKey] as? Bool ?? false
            if let minutes = description[kIOPSTimeToEmptyKey] as? Int, minutes > 0 {
                reading.minutesToEmpty = minutes
            }
        }
        if reading.onAC,
           let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any],
           let watts = adapter[kIOPSPowerAdapterWattsKey] as? Int, watts > 0 {
            reading.adapterWatts = watts
        }
        return reading
    }

    /// "about 4 h 45 min left", or nil when macOS has no estimate yet.
    static func timeLeft(_ minutes: Int?) -> String? {
        guard let minutes, minutes > 0 else { return nil }
        let hours = minutes / 60, rest = minutes % 60
        if hours == 0 { return "about \(rest) min left" }
        return rest == 0 ? "about \(hours) h left" : "about \(hours) h \(rest) min left"
    }
}
