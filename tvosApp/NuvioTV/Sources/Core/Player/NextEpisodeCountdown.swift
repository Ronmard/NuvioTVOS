import Foundation

/// The countdown before the next episode: the last `seconds` of playback before the switch point,
/// shown as a clockwise ring on the Next Episode card, and the switch when it runs out.
///
/// The switch point is the start of the ending (IntroDB / chapter outro) when the episode has one,
/// otherwise the end of the episode. The countdown follows the playback position, so a pause holds
/// it and a seek moves it. Off (0 s) keeps today's behaviour: the next episode starts only once the
/// current one has ended.
enum NextEpisodeCountdown {
    static let options = [0, 3, 5, 10, 15]
    static let defaultSeconds = 0

    struct State: Equatable {
        /// Whole seconds left, shown in the ring (never below 1 while counting).
        var secondsLeft: Int
        /// 0 at the start of the countdown, 1 at the switch.
        var progress: Double
        /// The position reached the switch point: start the next episode.
        var shouldSwitch: Bool
    }

    /// The switch point in seconds, nil without a usable duration.
    static func switchTime(duration: Double, endingStart: Double?) -> Double? {
        guard duration.isFinite, duration > 0 else { return nil }
        if let endingStart, endingStart.isFinite, endingStart > 0, endingStart < duration {
            return endingStart
        }
        return duration
    }

    /// The countdown at `position`, nil outside it (off, before it starts, or no duration).
    static func state(position: Double, duration: Double, endingStart: Double?, seconds: Int) -> State? {
        guard seconds > 0, position.isFinite,
              let target = switchTime(duration: duration, endingStart: endingStart) else { return nil }
        let length = min(Double(seconds), target)
        guard length > 0 else { return nil }
        let start = target - length
        guard position >= start else { return nil }
        let remaining = target - position
        if remaining <= 0.05 {
            return State(secondsLeft: 0, progress: 1, shouldSwitch: true)
        }
        let progress = min(max((length - remaining) / length, 0), 1)
        return State(secondsLeft: max(1, Int(remaining.rounded(.up))), progress: progress, shouldSwitch: false)
    }

    // MARK: Setting

    static func label(forSeconds seconds: Int) -> String {
        seconds <= 0 ? "Off" : "\(seconds) s"
    }

    static func seconds(fromLabel label: String) -> Int {
        if label == "Off" { return 0 }
        return Int(label.replacingOccurrences(of: " s", with: "")) ?? defaultSeconds
    }

    static func sanitized(_ stored: Int?) -> Int {
        guard let stored, options.contains(stored) else { return defaultSeconds }
        return stored
    }
}
