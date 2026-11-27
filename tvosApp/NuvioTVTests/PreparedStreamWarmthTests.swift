import XCTest
@testable import NuvioTV

final class PreparedStreamWarmthTests: XCTestCase {
    private let prepared = URL(string: "https://cdn.example.com/stream/abc.mkv?token=1")!
    private var warmth: PreparedStreamWarmth { PreparedStreamWarmth(url: prepared, probeToken: UUID()) }

    func testASwitchToTheSameURLKeepsTheBytes() {
        XCTAssertEqual(warmth.outcome(for: .switchLoads(prepared)), .handOff)
    }

    func testASwitchToADifferentURLDropsThem() {
        let otherFile = URL(string: "https://cdn.example.com/stream/xyz.mkv?token=1")!
        let otherQuery = URL(string: "https://cdn.example.com/stream/abc.mkv?token=2")!
        let noQuery = URL(string: "https://cdn.example.com/stream/abc.mkv")!
        XCTAssertEqual(warmth.outcome(for: .switchLoads(otherFile)), .discard)
        XCTAssertEqual(warmth.outcome(for: .switchLoads(otherQuery)), .discard, "Only an exact match reuses them")
        XCTAssertEqual(warmth.outcome(for: .switchLoads(noQuery)), .discard)
    }

    func testAStaleReResolveDropsThem() {
        XCTAssertEqual(warmth.outcome(for: .staleReResolve), .discard)
    }

    func testASeekBackBelowTheMarkDropsThem() {
        XCTAssertEqual(warmth.outcome(for: .seekBelowMark), .discard)
    }

    func testADroppedPreparationDropsThem() {
        XCTAssertEqual(warmth.outcome(for: .preparationDropped), .discard)
    }

    func testTheRangeCheckLivesAsLongAsThePreparation() {
        XCTAssertEqual(PreparedStreamWarmth.lifetime, 15 * 60)

        let memo = PlaybackStreamRangeProbeMemo(capacity: 2)
        let probe = StreamProbeResult(supportsRange: true, contentLength: 1_000, etag: nil, lastModified: nil)
        XCTAssertTrue(memo.store(probe, url: prepared, headers: [:], profileID: "1", token: UUID(),
                                 ttl: PreparedStreamWarmth.lifetime))
        XCTAssertEqual(memo.take(url: prepared, headers: [:], profileID: "1")?.contentLength, 1_000)
    }
}
