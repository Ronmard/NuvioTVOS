import XCTest
@testable import NuvioTV

final class StreamCollectionWaitTests: XCTestCase {
    private typealias W = StreamCollectionWait

    // MARK: manual (unchanged behaviour)

    func testManualKeepsTodaysGraceAndTimeout() {
        XCTAssertEqual(W.manual.playableGracePeriod, 2.5)
        XCTAssertEqual(W.manual.maxWait, 12)
    }

    func testManualReturnsWhenEveryAddonAnswered() {
        XCTAssertEqual(W.manual.decide(elapsed: 0.3, hasResolvedTargets: true, isAnyLoading: false,
                                       sinceFirstPlayable: nil), .allAnswered)
    }

    func testManualReturnsTwoAndAHalfSecondsAfterTheFirstPlayableStream() {
        XCTAssertEqual(W.manual.decide(elapsed: 3, hasResolvedTargets: true, isAnyLoading: true,
                                       sinceFirstPlayable: 2.4), .keepWaiting)
        XCTAssertEqual(W.manual.decide(elapsed: 3, hasResolvedTargets: true, isAnyLoading: true,
                                       sinceFirstPlayable: 2.5), .gracePeriodElapsed)
    }

    func testManualGivesUpAtTwelveSecondsWithNothingPlayable() {
        XCTAssertEqual(W.manual.decide(elapsed: 11.9, hasResolvedTargets: true, isAnyLoading: true,
                                       sinceFirstPlayable: nil), .keepWaiting)
        XCTAssertEqual(W.manual.decide(elapsed: 12, hasResolvedTargets: true, isAnyLoading: true,
                                       sinceFirstPlayable: nil), .timedOut)
    }

    func testTargetsNotResolvedYetOnlyEndsOnTimeout() {
        XCTAssertEqual(W.manual.decide(elapsed: 5, hasResolvedTargets: false, isAnyLoading: false,
                                       sinceFirstPlayable: 9), .keepWaiting)
        XCTAssertEqual(W.manual.decide(elapsed: 12, hasResolvedTargets: false, isAnyLoading: false,
                                       sinceFirstPlayable: nil), .timedOut)
    }

    // MARK: next episode (slow add-ons)

    func testNextEpisodeWaitsUpToTheEndOfTheEpisode() {
        let wait = W.nextEpisode(secondsUntilEpisodeEnd: 45)
        XCTAssertEqual(wait.maxWait, 45)
        // A slow add-on (AIOStreams answering after 20 s) is still waited for.
        XCTAssertEqual(wait.decide(elapsed: 20, hasResolvedTargets: true, isAnyLoading: true,
                                   sinceFirstPlayable: nil), .keepWaiting)
        XCTAssertEqual(wait.decide(elapsed: 45, hasResolvedTargets: true, isAnyLoading: true,
                                   sinceFirstPlayable: nil), .timedOut)
    }

    func testNextEpisodeIsCappedAndNeverShorterThanManual() {
        XCTAssertEqual(W.nextEpisode(secondsUntilEpisodeEnd: 40 * 60).maxWait, W.nextEpisodeHardCap)
        XCTAssertEqual(W.nextEpisodeHardCap, 120)
        XCTAssertEqual(W.nextEpisode(secondsUntilEpisodeEnd: 3).maxWait, W.manual.maxWait)
        XCTAssertEqual(W.nextEpisode(secondsUntilEpisodeEnd: 0).maxWait, W.manual.maxWait)
    }

    func testNextEpisodeWithoutADurationFallsBackToManual() {
        XCTAssertEqual(W.nextEpisode(secondsUntilEpisodeEnd: nil), .manual)
        XCTAssertEqual(W.nextEpisode(secondsUntilEpisodeEnd: .infinity), .manual)
        XCTAssertEqual(W.nextEpisode(secondsUntilEpisodeEnd: .nan), .manual)
    }

    func testNextEpisodeStillTakesAFastAnswerAfterTheGracePeriod() {
        let wait = W.nextEpisode(secondsUntilEpisodeEnd: 600)
        XCTAssertEqual(wait.decide(elapsed: 4, hasResolvedTargets: true, isAnyLoading: true,
                                   sinceFirstPlayable: 2.5), .gracePeriodElapsed)
        XCTAssertEqual(wait.decide(elapsed: 1, hasResolvedTargets: true, isAnyLoading: false,
                                   sinceFirstPlayable: nil), .allAnswered)
    }

    // MARK: advance() bound on an in-flight background resolve

    @MainActor
    func testAwaitPreResolutionReturnsNilWhenTheBackgroundResolveIsTooSlow() async {
        let slow = Task<PreparedNextStream?, Never> {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            return nil
        }
        defer { slow.cancel() }
        let started = Date()
        let result = await PlayerViewModel.awaitPreResolution(slow, timeout: 0.2)
        XCTAssertNil(result)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }

    @MainActor
    func testAwaitPreResolutionReturnsAFinishedResult() async {
        let stream = PreparedNextStream(url: URL(string: "https://example.invalid/e2.mkv")!,
                                        subtitleLine: "S1 · E2 · Next", subtitles: [])
        let done = Task<PreparedNextStream?, Never> { stream }
        let result = await PlayerViewModel.awaitPreResolution(done, timeout: 5)
        XCTAssertEqual(result?.url, stream.url)
    }
}
