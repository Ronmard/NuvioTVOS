import Foundation

/// The head start kept for the prepared next episode: the engine's prewarmed bytes
/// (`AetherEngine.prewarm`) and the saved range check (`PlaybackStreamRangeProbeMemo`), both keyed
/// by the prepared stream's exact URL.
///
/// When the switch loads that same URL, the head start is handed to the load instead of deleted, so
/// the disk-cache step can remap the warmed bytes to its local proxy and skip the range check.
/// Every other way the preparation ends drops it.
struct PreparedStreamWarmth: Equatable {
    /// How long the saved range check is kept: as long as a preparation is used before the link is
    /// resolved again (15 minutes), not the 15 s a Details-screen warm gets.
    static let lifetime: TimeInterval = 15 * 60

    let url: URL
    let probeToken: UUID?

    enum Ending: Equatable {
        /// The switch is loading `url`.
        case switchLoads(URL)
        /// The prepared link was too old and is being resolved again.
        case staleReResolve
        /// Playback went back below the prepare mark.
        case seekBelowMark
        /// The preparation was cancelled for any other reason (episode change, player closed, ...).
        case preparationDropped
    }

    enum Outcome: Equatable {
        /// Leave the bytes and the range check for the load that is about to read them.
        case handOff
        /// Delete them.
        case discard
    }

    /// Hand off only for a load of exactly the warmed URL (query and all): the warmed bytes and the
    /// range check describe that URL and nothing else.
    func outcome(for ending: Ending) -> Outcome {
        if case .switchLoads(let loading) = ending, loading.absoluteString == url.absoluteString {
            return .handOff
        }
        return .discard
    }
}
