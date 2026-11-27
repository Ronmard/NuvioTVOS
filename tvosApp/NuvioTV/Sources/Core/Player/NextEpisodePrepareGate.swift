import Foundation

/// When the next episode's stream is prepared (searched, picked with the usual smart-selection and
/// binge-group rules, and resolved, without playing it): at a percentage of the current episode.
///
/// - Normal playback crossing the mark prepares at once.
/// - A seek or resume that lands past the mark prepares only after `settleSeconds` of uninterrupted
///   playback there, so scrubbing through the end of an episode does not start a search per stop.
/// - A seek back below the mark drops the preparation; crossing the mark again prepares again.
/// - A preparation older than `staleAfterSeconds` is re-resolved at the transition: debrid and
///   add-on links expire.
///
/// Pure: the player view model feeds it positions and seeks and acts on what it answers.
struct NextEpisodePrepareGate: Equatable {
    static let settleSeconds: TimeInterval = 10
    static let staleAfterSeconds: TimeInterval = 15 * 60
    /// The largest step between two position samples still read as playback, not a jump.
    static let playbackStepLimit: TimeInterval = 5

    /// 0 turns the percentage mark off (the player keeps its near-the-end preparation).
    static let percentOptions = [0, 50, 60, 70, 80, 90]
    static let defaultPercent = 70

    enum Action: Equatable {
        case none
        case prepare
        case discard
    }

    var percent: Int
    private(set) var lastPosition: Double?
    /// Since when playback has run uninterrupted past the mark after a jump, nil otherwise.
    private(set) var settledSince: Date?

    init(percent: Int) {
        self.percent = percent
    }

    /// The mark in seconds, nil when the gate is off or there is no duration yet.
    func markTime(duration: Double) -> Double? {
        guard percent > 0, percent < 100, duration.isFinite, duration > 0 else { return nil }
        return duration * Double(percent) / 100
    }

    /// A seek the user committed. Below the mark it drops the preparation.
    mutating func noteSeek(to target: Double, duration: Double) -> Action {
        lastPosition = target
        settledSince = nil
        guard let mark = markTime(duration: duration) else { return .none }
        return target < mark ? .discard : .none
    }

    /// One position sample from the playback clock.
    mutating func observe(position: Double, duration: Double, isPlaying: Bool, now: Date) -> Action {
        let previous = lastPosition
        lastPosition = position
        guard let mark = markTime(duration: duration), position.isFinite else {
            settledSince = nil
            return .none
        }
        if position < mark {
            settledSince = nil
            // Back below the mark without a committed seek (a chapter jump, a reload): same rule.
            if let previous, previous >= mark { return .discard }
            return .none
        }
        guard isPlaying else {
            settledSince = nil
            return .none
        }
        if let previous, previous < mark, position >= previous,
           position - previous <= Self.playbackStepLimit {
            return .prepare
        }
        if settledSince == nil { settledSince = now }
        return now.timeIntervalSince(settledSince ?? now) >= Self.settleSeconds ? .prepare : .none
    }

    static func isStale(preparedAt: Date?, now: Date) -> Bool {
        guard let preparedAt else { return false }
        return now.timeIntervalSince(preparedAt) >= staleAfterSeconds
    }

    // MARK: Setting

    static func label(forPercent percent: Int) -> String {
        percent <= 0 ? "Off" : "\(percent)%"
    }

    static func percent(fromLabel label: String) -> Int {
        if label == "Off" { return 0 }
        return Int(label.replacingOccurrences(of: "%", with: "")) ?? defaultPercent
    }

    /// A stored value the options do not offer (a future build, a synced profile) maps to the default.
    static func sanitized(_ stored: Int?) -> Int {
        guard let stored else { return defaultPercent }
        return percentOptions.contains(stored) ? stored : defaultPercent
    }
}
