import XCTest
@testable import NuvioTV

final class NextEpisodeCountdownTests: XCTestCase {
    private typealias C = NextEpisodeCountdown

    func testDefaultsToOffWithTheOfferedLengths() {
        XCTAssertEqual(C.defaultSeconds, 0)
        XCTAssertEqual(C.options, [0, 3, 5, 10, 15])
        XCTAssertNil(C.state(position: 2_699, duration: 2_700, endingStart: nil, seconds: 0))
    }

    func testCountsDownToTheStartOfTheEnding() {
        // Ending at 2580 s, 10 s countdown: it runs from 2570 to 2580.
        XCTAssertNil(C.state(position: 2_569.9, duration: 2_700, endingStart: 2_580, seconds: 10))
        let start = C.state(position: 2_570, duration: 2_700, endingStart: 2_580, seconds: 10)
        XCTAssertEqual(start?.secondsLeft, 10)
        XCTAssertEqual(start?.progress ?? -1, 0, accuracy: 0.0001)
        XCTAssertEqual(start?.shouldSwitch, false)

        let middle = C.state(position: 2_575.5, duration: 2_700, endingStart: 2_580, seconds: 10)
        XCTAssertEqual(middle?.secondsLeft, 5)
        XCTAssertEqual(middle?.progress ?? -1, 0.55, accuracy: 0.0001)

        let last = C.state(position: 2_579.8, duration: 2_700, endingStart: 2_580, seconds: 10)
        XCTAssertEqual(last?.secondsLeft, 1)
        XCTAssertEqual(last?.shouldSwitch, false)

        XCTAssertEqual(C.state(position: 2_580, duration: 2_700, endingStart: 2_580, seconds: 10)?.shouldSwitch, true)
    }

    func testWithoutAnEndingItCountsDownToTheEndOfTheEpisode() {
        XCTAssertEqual(C.switchTime(duration: 2_700, endingStart: nil), 2_700)
        XCTAssertEqual(C.state(position: 2_696, duration: 2_700, endingStart: nil, seconds: 5)?.secondsLeft, 4)
        XCTAssertEqual(C.state(position: 2_700, duration: 2_700, endingStart: nil, seconds: 5)?.shouldSwitch, true)
    }

    func testAnUnusableEndingFallsBackToTheEnd() {
        XCTAssertEqual(C.switchTime(duration: 2_700, endingStart: 0), 2_700)
        XCTAssertEqual(C.switchTime(duration: 2_700, endingStart: 2_800), 2_700)
        XCTAssertNil(C.switchTime(duration: 0, endingStart: 10))
    }

    func testProgressRisesMonotonicallyClockwise() {
        var last = -1.0
        for tenth in 0...150 {
            let position = 2_685 + Double(tenth) / 10
            guard let state = C.state(position: position, duration: 2_700, endingStart: nil, seconds: 15) else {
                return XCTFail("no countdown at \(position)")
            }
            XCTAssertGreaterThanOrEqual(state.progress, last)
            last = state.progress
        }
        XCTAssertEqual(last, 1)
    }

    func testAShortEpisodeCapsTheCountdownAtItsLength() {
        let state = C.state(position: 0, duration: 2, endingStart: nil, seconds: 15)
        XCTAssertEqual(state?.secondsLeft, 2)
    }

    func testSettingLabelsRoundTripAndSanitize() {
        for seconds in C.options {
            XCTAssertEqual(C.seconds(fromLabel: C.label(forSeconds: seconds)), seconds)
        }
        XCTAssertEqual(C.label(forSeconds: 0), "Off")
        XCTAssertEqual(C.sanitized(nil), 0)
        XCTAssertEqual(C.sanitized(7), 0)
        XCTAssertEqual(C.sanitized(15), 15)
    }
}
