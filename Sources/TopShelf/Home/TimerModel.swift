import AppKit
import Combine

/// A simple countdown / focus timer.
final class TimerModel: NSObject, ObservableObject {
    enum Phase: Equatable {
        case idle
        case running(end: Date)
        case paused(remaining: TimeInterval)
        case finished
    }

    @Published var phase: Phase = .idle
    /// Length of the next (or current) session, in seconds.
    @Published var duration: TimeInterval {
        didSet { UserDefaults.standard.set(duration, forKey: "timerDuration") }
    }

    /// Minute presets shown in the widget. Edit to taste.
    static let presets = [5, 15, 25, 50]

    /// Called on the main queue when the countdown reaches zero.
    var onFinish: (() -> Void)?
    private var timer: Timer?

    override init() {
        let saved = UserDefaults.standard.double(forKey: "timerDuration")
        duration = saved >= 60 ? saved : 25 * 60
        super.init()
    }

    var isRunning: Bool {
        if case .running = phase { return true }
        return false
    }

    /// Running or paused: something worth showing in the collapsed notch.
    var isActive: Bool {
        switch phase {
        case .running, .paused: return true
        case .idle, .finished: return false
        }
    }

    func remaining(at now: Date) -> TimeInterval {
        switch phase {
        case .idle: return duration
        case .running(let end): return max(0, end.timeIntervalSince(now))
        case .paused(let remaining): return remaining
        case .finished: return 0
        }
    }

    /// 0 at the start, 1 when done.
    func progress(at now: Date) -> Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, 1 - remaining(at: now) / duration))
    }

    func setMinutes(_ minutes: Int) {
        // Up to twelve hours: the ruler goes as far as you drag it.
        duration = TimeInterval(min(max(minutes, 1), 720) * 60)
        if phase == .finished { phase = .idle }
    }

    func start() {
        schedule(remaining: duration)
    }

    func pause() {
        guard case .running(let end) = phase else { return }
        timer?.invalidate()
        phase = .paused(remaining: max(0, end.timeIntervalSinceNow))
    }

    func resume() {
        guard case .paused(let remaining) = phase else { return }
        schedule(remaining: remaining)
    }

    func reset() {
        timer?.invalidate()
        phase = .idle
    }

    private func schedule(remaining: TimeInterval) {
        timer?.invalidate()
        let end = Date().addingTimeInterval(remaining)
        phase = .running(end: end)
        let timer = Timer(fireAt: end, interval: 0, target: self, selector: #selector(fired), userInfo: nil, repeats: false)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @objc private func fired() {
        guard isRunning else { return }
        phase = .finished
        NSSound(named: "Glass")?.play()
        onFinish?()
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.up))
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
