import Testing
import Foundation
@testable import AetherEngine

/// AE#479: the `[SWDiag]` audio marker after a seek.
///
/// `lastAudioPts` is the newest audio the pump enqueued, written by the pump alone. A seek flushes the
/// audio queue on the main actor while the pump is still on the pre-seek generation: after a playing
/// seek the pump writes its stale local once more before it notices the generation, and a seek that
/// lands paused parks the pump in its pause wait, where it writes nothing until `play()`. Either way
/// the line printed the old PTS against the re-anchored clock (`aLead=475.49` on a backward scrub in
/// the field, `-23.89` on a forward one on the harness), for one tick or for the whole paused stretch.
@Suite("SWPlaybackDiagState")
struct SWPlaybackDiagStateTests {

    @Test("A write from before the flush cannot republish the flushed queue's PTS")
    func staleWriteIsRefusedForTheMarker() {
        let diag = SWPlaybackDiagState()
        diag.update(lastAudioPts: 16.11, parked: 95, rebuffering: false, generation: 0)
        // The seek path: bump to generation 1, flush, tell the box.
        diag.audioFlushed(generation: 1)
        #expect(diag.snapshot.lastAudioPts.isNaN)
        // The pump's one late write from the iteration that was in flight when the seek arrived.
        diag.update(lastAudioPts: 16.11, parked: 95, rebuffering: false, generation: 0)
        #expect(diag.snapshot.lastAudioPts.isNaN)
    }

    @Test("parked and rebuffering are the pump's own state and land regardless of generation")
    func pumpStateStaysUnconditional() {
        let diag = SWPlaybackDiagState()
        diag.audioFlushed(generation: 3)
        diag.update(lastAudioPts: 16.11, parked: 42, rebuffering: true, generation: 1)
        let s = diag.snapshot
        #expect(s.lastAudioPts.isNaN)
        #expect(s.parked == 42)
        #expect(s.rebuffering)
    }

    @Test("The first write on the post-seek generation publishes the fresh marker")
    func freshWriteLands() {
        let diag = SWPlaybackDiagState()
        diag.update(lastAudioPts: 16.11, parked: 95, rebuffering: false, generation: 0)
        diag.audioFlushed(generation: 1)
        diag.update(lastAudioPts: 44.01, parked: 12, rebuffering: false, generation: 1)
        #expect(diag.snapshot.lastAudioPts == 44.01)
    }

    @Test("A superseded seek's flush cannot undo the newer one")
    func olderFlushDoesNotRegress() {
        let diag = SWPlaybackDiagState()
        diag.audioFlushed(generation: 2)
        diag.update(lastAudioPts: 44.01, parked: 12, rebuffering: false, generation: 2)
        // A seek from generation 1 finishing its main-actor prologue late.
        diag.audioFlushed(generation: 1)
        #expect(diag.snapshot.lastAudioPts == 44.01)
    }

    @Test("A pump that started on a later generation than the box writes normally")
    func pumpAheadOfBoxWrites() {
        // A host seeks before its pump is up: the pump captures the current generation on entry and
        // must not be refused by a box that has never seen a flush.
        let diag = SWPlaybackDiagState()
        diag.update(lastAudioPts: 4.0, parked: 1, rebuffering: false, generation: 7)
        #expect(diag.snapshot.lastAudioPts == 4.0)
    }
}

/// AE#395: the DVR feeder arm delivers audio through the ring pump and never writes `demuxDiag`.
@Suite("SWDiag audio marker source")
struct SWDiagAudioMarkerSourceTests {

    @Test("A DVR session reads the pump's fed PTS, not the demux loop's empty marker")
    func dvrSessionReadsThePump() {
        let marker = SoftwarePlaybackHost.diagAudioMarker(
            demuxLoopPts: .nan, dvrPumpPts: 1234.5, isDVRSession: true)
        #expect(marker == 1234.5)
    }

    @Test("Every other session keeps the demux loop's marker")
    func otherSessionsKeepTheDemuxMarker() {
        let marker = SoftwarePlaybackHost.diagAudioMarker(
            demuxLoopPts: 16.11, dvrPumpPts: .nan, isDVRSession: false)
        #expect(marker == 16.11)
    }
}

/// The host's time-tick starvation hold after a seek whose new data was late. The demux loop
/// republished its own `rebuffering = false` on its next iteration, which dropped the hold while the
/// synchronizer stayed stopped: no resume ever ran, and playback sat at rate 0 until pause/play.
@Suite("SW starvation hold ownership")
struct SWStarvationHoldTests {

    @Test("A pump write of false does not drop a hold the host took")
    func pumpFalseKeepsHostHold() {
        let diag = SWPlaybackDiagState()
        #expect(diag.setRebuffering(true, generation: 0, byHost: true))
        diag.update(lastAudioPts: 113.2, parked: 84, rebuffering: false, generation: 0)
        #expect(diag.snapshot.rebuffering)
    }

    @Test("The host's own resume ends its hold, and the pump owns the flag again")
    func hostResumeEndsHold() {
        let diag = SWPlaybackDiagState()
        diag.setRebuffering(true, generation: 0, byHost: true)
        #expect(diag.setRebuffering(false, generation: 0))
        #expect(!diag.snapshot.rebuffering)
        diag.update(lastAudioPts: 120, parked: 1, rebuffering: true, generation: 0)
        #expect(diag.snapshot.rebuffering)
        diag.update(lastAudioPts: 121, parked: 1, rebuffering: false, generation: 0)
        #expect(!diag.snapshot.rebuffering)
    }

    @Test("A pump resume through setRebuffering also ends a host hold")
    func pumpResumeEndsHostHold() {
        let diag = SWPlaybackDiagState()
        diag.setRebuffering(true, generation: 0, byHost: true)
        // The pump synced the hold into its local and resumed the clock itself.
        #expect(diag.setRebuffering(false, generation: 0))
        diag.update(lastAudioPts: 121, parked: 1, rebuffering: false, generation: 0)
        #expect(!diag.snapshot.rebuffering)
    }

    @Test("A seek's flush ends a host hold")
    func flushEndsHostHold() {
        let diag = SWPlaybackDiagState()
        diag.setRebuffering(true, generation: 0, byHost: true)
        diag.audioFlushed(generation: 1)
        #expect(!diag.snapshot.rebuffering)
        diag.update(lastAudioPts: 5, parked: 0, rebuffering: false, generation: 1)
        #expect(!diag.snapshot.rebuffering)
    }

    @Test("A pump-owned hold still follows the pump")
    func pumpHoldUnchanged() {
        let diag = SWPlaybackDiagState()
        diag.update(lastAudioPts: 10, parked: 0, rebuffering: true, generation: 0)
        #expect(diag.snapshot.rebuffering)
        diag.update(lastAudioPts: 12, parked: 0, rebuffering: false, generation: 0)
        #expect(!diag.snapshot.rebuffering)
    }

    @Test("Once the hold is held, a recovered audio lead releases it")
    func recoveredLeadResumes() {
        let action = SWSoftwareClockStarvationPolicy.action(
            clockArmed: true, isPlaying: true, seekInFlight: false, sourceExhausted: false,
            hasAudio: true, rebuffering: true, now: 100, lastMediaProgressAt: 99,
            videoFrameGeneration: 5, rebufferVideoFrameGeneration: 5, audioLead: 4.04)
        #expect(action == .resume)
    }

    @Test("A stopped clock whose hold was cleared elsewhere is restarted; others are left alone")
    func orphanedHoldRestart() {
        typealias P = SWSoftwareClockStarvationPolicy
        #expect(P.shouldRestartOrphanedHold(holdPausedClock: true, rebuffering: false, seekInFlight: false, clockRate: 0))
        #expect(!P.shouldRestartOrphanedHold(holdPausedClock: true, rebuffering: true, seekInFlight: false, clockRate: 0))
        #expect(!P.shouldRestartOrphanedHold(holdPausedClock: true, rebuffering: false, seekInFlight: true, clockRate: 0))
        #expect(!P.shouldRestartOrphanedHold(holdPausedClock: true, rebuffering: false, seekInFlight: false, clockRate: 1))
        #expect(!P.shouldRestartOrphanedHold(holdPausedClock: false, rebuffering: false, seekInFlight: false, clockRate: 0))
    }
}
