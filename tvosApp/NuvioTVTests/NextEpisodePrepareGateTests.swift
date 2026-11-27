import XCTest
@testable import NuvioTV

final class NextEpisodePrepareGateTests: XCTestCase {
    private typealias G = NextEpisodePrepareGate
    private let duration = 2_700.0          // 45 min episode; the 70 % mark is at 1890 s
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    func testDefaultsAndOptions() {
        XCTAssertEqual(G.defaultPercent, 70)
        XCTAssertEqual(G.percentOptions, [0, 50, 60, 70, 80, 90])
        XCTAssertEqual(G(percent: 70).markTime(duration: duration), 1_890)
        XCTAssertNil(G(percent: 0).markTime(duration: duration))
        XCTAssertNil(G(percent: 70).markTime(duration: 0))
    }

    func testNormalPlaybackCrossingTheMarkPreparesAtOnce() {
        var gate = G(percent: 70)
        XCTAssertEqual(gate.observe(position: 1_889, duration: duration, isPlaying: true, now: at(0)), .none)
        XCTAssertEqual(gate.observe(position: 1_890.5, duration: duration, isPlaying: true, now: at(1)), .prepare)
    }

    func testSeekPastTheMarkWaitsTenSecondsOfPlayback() {
        var gate = G(percent: 70)
        _ = gate.observe(position: 600, duration: duration, isPlaying: true, now: at(0))
        XCTAssertEqual(gate.noteSeek(to: 2_000, duration: duration), .none)
        XCTAssertEqual(gate.observe(position: 2_000, duration: duration, isPlaying: true, now: at(1)), .none)
        XCTAssertEqual(gate.observe(position: 2_005, duration: duration, isPlaying: true, now: at(6)), .none)
        XCTAssertEqual(gate.observe(position: 2_010, duration: duration, isPlaying: true, now: at(11)), .prepare)
    }

    func testAPauseRestartsTheTenSecondWait() {
        var gate = G(percent: 70)
        _ = gate.noteSeek(to: 2_000, duration: duration)
        _ = gate.observe(position: 2_000, duration: duration, isPlaying: true, now: at(0))
        _ = gate.observe(position: 2_008, duration: duration, isPlaying: false, now: at(8))
        XCTAssertEqual(gate.observe(position: 2_008, duration: duration, isPlaying: true, now: at(30)), .none)
        XCTAssertEqual(gate.observe(position: 2_015, duration: duration, isPlaying: true, now: at(37)), .none)
        XCTAssertEqual(gate.observe(position: 2_018, duration: duration, isPlaying: true, now: at(40)), .prepare)
    }

    func testResumePastTheMarkWaitsTooButASeekThatLandsJustBeforeItDoesNot() {
        var resumed = G(percent: 70)
        XCTAssertEqual(resumed.observe(position: 2_200, duration: duration, isPlaying: true, now: at(0)), .none)
        XCTAssertEqual(resumed.observe(position: 2_210, duration: duration, isPlaying: true, now: at(10)), .prepare)

        var justBefore = G(percent: 70)
        _ = justBefore.noteSeek(to: 1_888, duration: duration)
        XCTAssertEqual(justBefore.observe(position: 1_891, duration: duration, isPlaying: true, now: at(3)), .prepare)
    }

    func testSeekBackBelowTheMarkDiscardsAndRearms() {
        var gate = G(percent: 70)
        _ = gate.observe(position: 1_889, duration: duration, isPlaying: true, now: at(0))
        XCTAssertEqual(gate.observe(position: 1_891, duration: duration, isPlaying: true, now: at(2)), .prepare)
        XCTAssertEqual(gate.noteSeek(to: 1_200, duration: duration), .discard)
        _ = gate.observe(position: 1_888, duration: duration, isPlaying: true, now: at(700))
        XCTAssertEqual(gate.observe(position: 1_890, duration: duration, isPlaying: true, now: at(702)), .prepare)
    }

    func testJumpBelowTheMarkWithoutASeekAlsoDiscards() {
        var gate = G(percent: 70)
        _ = gate.observe(position: 2_000, duration: duration, isPlaying: true, now: at(0))
        XCTAssertEqual(gate.observe(position: 900, duration: duration, isPlaying: true, now: at(1)), .discard)
    }

    func testSeekForwardWithinThePastMarkRegionKeepsThePreparation() {
        var gate = G(percent: 70)
        _ = gate.observe(position: 2_000, duration: duration, isPlaying: true, now: at(0))
        XCTAssertEqual(gate.noteSeek(to: 2_400, duration: duration), .none)
    }

    func testOffNeverPreparesOrDiscards() {
        var gate = G(percent: 0)
        XCTAssertEqual(gate.observe(position: 2_600, duration: duration, isPlaying: true, now: at(0)), .none)
        XCTAssertEqual(gate.observe(position: 2_690, duration: duration, isPlaying: true, now: at(90)), .none)
        XCTAssertEqual(gate.noteSeek(to: 10, duration: duration), .none)
    }

    func testPreparationsOlderThanFifteenMinutesAreStale() {
        XCTAssertFalse(G.isStale(preparedAt: nil, now: at(0)))
        XCTAssertFalse(G.isStale(preparedAt: at(0), now: at(14 * 60 + 59)))
        XCTAssertTrue(G.isStale(preparedAt: at(0), now: at(15 * 60)))
    }

    func testSettingLabelsRoundTripAndSanitize() {
        for percent in G.percentOptions {
            XCTAssertEqual(G.percent(fromLabel: G.label(forPercent: percent)), percent)
        }
        XCTAssertEqual(G.label(forPercent: 0), "Off")
        XCTAssertEqual(G.sanitized(nil), 70)
        XCTAssertEqual(G.sanitized(65), 70)
        XCTAssertEqual(G.sanitized(90), 90)
    }
}
