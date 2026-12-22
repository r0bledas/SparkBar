import Foundation

/// A scheduled wake-up timer. When it fires it injects a wake message into the
/// chat and starts a fresh agent turn, so the model "wakes" without any user input.
public struct WakeTimer: Identifiable {
    public let id: UUID
    public let title: String
    public let seconds: Int
    public let createdAt: Date
    public let firesAt: Date
    public var fired: Bool

    public init(id: UUID = UUID(), title: String, seconds: Int, createdAt: Date = Date()) {
        self.id = id
        self.title = title
        self.seconds = seconds
        self.createdAt = createdAt
        self.firesAt = createdAt.addingTimeInterval(TimeInterval(seconds))
        self.fired = false
    }
}

/// Manages timers that auto-wake the model. Timers are in-memory only (cleared on quit).
@MainActor
public final class TimerManager: ObservableObject {
    public static let shared = TimerManager()

    @Published public private(set) var timers: [WakeTimer] = []

    private var tasks: [UUID: Task<Void, Never>] = [:]

    private init() {}

    @discardableResult
    public func schedule(title: String, seconds: Int) -> WakeTimer {
        let clamped = max(1, min(seconds, 86_400 * 7)) // 1s .. 7 days
        let timer = WakeTimer(title: title, seconds: clamped)
        timers.append(timer)

        let id = timer.id
        tasks[id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(clamped) * 1_000_000_000)
            guard let self = self, !Task.isCancelled else { return }
            self.fire(id: id)
        }
        return timer
    }

    @discardableResult
    public func cancel(id: UUID) -> Bool {
        tasks[id]?.cancel()
        tasks[id] = nil
        guard let idx = timers.firstIndex(where: { $0.id == id }) else { return false }
        timers.remove(at: idx)
        return true
    }

    public func cancelAll() {
        for (id, task) in tasks { task.cancel(); tasks[id] = nil }
        timers.removeAll()
    }

    private func fire(id: UUID) {
        guard let idx = timers.firstIndex(where: { $0.id == id }) else { return }
        timers[idx].fired = true
        let timer = timers[idx]
        tasks[id] = nil

        // Wake the model. `isWakeNotice` renders this as a connector row (icon + label),
        // not as a user chat bubble.
        let wake = "Timer \"\(timer.title)\" (\(timer.seconds)s) has completed. Check in and continue."
        ChatViewModel.shared.sendPrompt(wake, isWakeNotice: true)
    }

    public func formattedTimers() -> String {
        if timers.isEmpty { return "No active timers." }
        let lines = timers.map { t in
            let state = t.fired ? "fired" : "active"
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd HH:mm:ss"
            return "• \(t.id.uuidString) | \"\(t.title)\" | \(t.seconds)s | \(state) | fires \(df.string(from: t.firesAt))"
        }
        return lines.joined(separator: "\n")
    }
}
