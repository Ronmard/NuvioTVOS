import Foundation

/// How long `StreamsRepository.collectStreams` waits for add-ons before it answers.
///
/// Today's wait, kept for every manual pick, source switch and failover: return 2.5 s after the
/// first playable stream arrives (so one hung add-on cannot hold a start), and give up at 12 s.
///
/// The next episode's early resolve runs while the current episode is still playing, so it can
/// afford to wait for a slow add-on (an AIOStreams instance answering after several seconds) instead
/// of giving up at 12 s with nothing and leaving the viewer at the details screen when the episode
/// ends. It waits up to the end of the episode, never less than the manual 12 s and never more than
/// `nextEpisodeHardCap`. The 2.5 s grace after the first playable stream still applies, so a fast
/// answer is used as soon as it arrives.
struct StreamCollectionWait: Equatable, Sendable {
    /// After the first playable stream, how long to keep waiting for better ones.
    var playableGracePeriod: TimeInterval
    /// How long to wait in total before answering with whatever has arrived.
    var maxWait: TimeInterval

    static let manual = StreamCollectionWait(playableGracePeriod: 2.5, maxWait: 12)

    /// The longest a background next-episode resolve waits, however long the episode still runs.
    static let nextEpisodeHardCap: TimeInterval = 120

    /// The wait for the next episode's background resolve, given how much of the current episode is
    /// left. nil or a non-finite value (no duration yet) falls back to the manual wait.
    static func nextEpisode(secondsUntilEpisodeEnd: TimeInterval?) -> StreamCollectionWait {
        guard let remaining = secondsUntilEpisodeEnd, remaining.isFinite else { return .manual }
        let bounded = min(max(remaining, manual.maxWait), nextEpisodeHardCap)
        return StreamCollectionWait(playableGracePeriod: manual.playableGracePeriod, maxWait: bounded)
    }

    enum Decision: Equatable {
        case keepWaiting
        /// Every add-on answered.
        case allAnswered
        /// A playable stream arrived and the grace period after it ran out.
        case gracePeriodElapsed
        /// `maxWait` passed.
        case timedOut

        var returnsStreams: Bool { self != .keepWaiting }
    }

    /// One poll of the search. `sinceFirstPlayable` is how long ago the first playable stream was
    /// seen, nil while there is none.
    func decide(
        elapsed: TimeInterval,
        hasResolvedTargets: Bool,
        isAnyLoading: Bool,
        sinceFirstPlayable: TimeInterval?
    ) -> Decision {
        if hasResolvedTargets {
            if !isAnyLoading { return .allAnswered }
            if let sinceFirstPlayable, sinceFirstPlayable >= playableGracePeriod { return .gracePeriodElapsed }
        }
        if elapsed >= maxWait { return .timedOut }
        return .keepWaiting
    }
}
