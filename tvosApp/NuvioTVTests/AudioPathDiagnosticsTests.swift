import XCTest
import AetherEngine
@testable import NuvioTV

final class AudioPathDiagnosticsTests: XCTestCase {
    private typealias D = AudioPathDiagnostics

    private let trueHDAtmos = D.TrackFacts(id: 1, codec: "truehd", channels: 8, sampleRate: 48_000, isAtmos: true)
    private let dtsX = D.TrackFacts(id: 2, codec: "dts", profile: "DTS-HD MA", channels: 8, sampleRate: 48_000, isDTSX: true)
    private let plainTrueHD = D.TrackFacts(id: 3, codec: "truehd", channels: 8, sampleRate: 48_000)
    private let eac3Atmos = D.TrackFacts(id: 4, codec: "eac3", channels: 6, sampleRate: 48_000, isAtmos: true)

    private func input(
        _ track: D.TrackFacts?,
        delivery: AudioDelivery,
        pipeline: String?,
        requested: ObjectAudioRendering = .render(.l916),
        shaping: AudioShaping = AudioShaping(),
        os: Bool = true,
        traits: Bool = true
    ) -> D.Input {
        D.Input(track: track, delivery: delivery, pipeline: pipeline, requested: requested, shaping: shaping,
                osSupportsRendering: os, trueHDTraitBuiltIn: traits, dtsxTraitBuiltIn: traits)
    }

    // MARK: classify

    func testRenderedBedLabelsClassifyAsSpatialWithTheirLayout() {
        XCTAssertTrue(D.classify(delivery: .bridged, pipeline: "TrueHD Atmos → PCM 9.1.6") == (.spatialPCM, "9.1.6"))
        XCTAssertTrue(D.classify(delivery: .bridged, pipeline: "DTS:X → PCM 9.1.6") == (.spatialPCM, "9.1.6"))
        XCTAssertTrue(D.classify(delivery: .bridged, pipeline: "TrueHD Atmos → APAC 7.1.4") == (.spatialAPAC, "7.1.4"))
        // Software host labels use the same wording.
        XCTAssertTrue(D.classify(delivery: .bridged, pipeline: "DTS:X → APAC 9.1.6") == (.spatialAPAC, "9.1.6"))
    }

    func testSystemAtmosDecoderIsNotAnObjectRender() {
        XCTAssertTrue(D.classify(delivery: .bridged, pipeline: "eac3 Atmos → PCM 7.1.4 (system decoder)")
            == (.systemAtmosDecoder, "7.1.4"))
    }

    func testChannelBridgeLabelsIncludingPCMBridge() {
        XCTAssertTrue(D.classify(delivery: .bridged, pipeline: "TrueHD → FLAC bridge") == (.channelBridge, nil))
        XCTAssertTrue(D.classify(delivery: .bridged, pipeline: "DTS-HD MA → PCM bridge") == (.channelBridge, nil))
        XCTAssertTrue(D.classify(delivery: .bridged, pipeline: "TrueHD → EAC3 bridge (shaped)") == (.channelBridge, nil))
        XCTAssertTrue(D.classify(delivery: .bridged, pipeline: nil) == (.channelBridge, nil))
    }

    func testStreamCopyAndOtherDeliveries() {
        XCTAssertTrue(D.classify(delivery: .streamCopy, pipeline: "Stream-copy (EAC3+JOC Atmos)") == (.streamCopyAtmos, nil))
        XCTAssertTrue(D.classify(delivery: .streamCopy, pipeline: "eac3 Atmos → renderer (compressed)") == (.streamCopyAtmos, nil))
        XCTAssertTrue(D.classify(delivery: .streamCopy, pipeline: "Stream-copy (AAC)") == (.streamCopy, nil))
        XCTAssertTrue(D.classify(delivery: .decoded, pipeline: "libavcodec opus → CoreAudio") == (.decoded, nil))
        XCTAssertTrue(D.classify(delivery: .playerManaged, pipeline: "AVPlayer") == (.playerManaged, nil))
        XCTAssertTrue(D.classify(delivery: .droppedNoPipeline, pipeline: nil) == (.dropped, nil))
        XCTAssertTrue(D.classify(delivery: .noAudioInSource, pipeline: nil) == (.noAudio, nil))
    }

    // MARK: spatial eligibility

    func testSpatialSourceNeedsAtmosTrueHDOrDTSX() {
        XCTAssertEqual(trueHDAtmos.spatialSource, .trueHDAtmos)
        XCTAssertEqual(dtsX.spatialSource, .dtsX)
        XCTAssertNil(plainTrueHD.spatialSource)
        XCTAssertNil(eac3Atmos.spatialSource)
        XCTAssertNil(D.TrackFacts(id: 5, codec: "dts", channels: 8).spatialSource)
    }

    /// Seen on device: the route was built while the track flags were still unset, but the profile
    /// already named the Atmos presentation.
    func testProfileStringMarksSpatialSourceBeforeTheFlagsSettle() {
        XCTAssertEqual(D.TrackFacts(id: 3, codec: "truehd", profile: "Dolby TrueHD + Dolby Atmos", channels: 8).spatialSource,
                       .trueHDAtmos)
        XCTAssertEqual(D.TrackFacts(id: 6, codec: "dts", profile: "DTS:X", channels: 8).spatialSource, .dtsX)
        XCTAssertNil(D.TrackFacts(id: 7, codec: "eac3", profile: "Dolby Digital Plus + Dolby Atmos", channels: 6).spatialSource)
        let report = D.report(input(
            D.TrackFacts(id: 3, codec: "truehd", profile: "Dolby TrueHD + Dolby Atmos", channels: 8, sampleRate: 48_000),
            delivery: .bridged, pipeline: "TRUEHD → EAC3 bridge",
            shaping: AudioShaping(loudnessTargetLUFS: -24)))
        XCTAssertTrue(report.message.contains("spatialSource=truehd-atmos"))
        XCTAssertTrue(report.warning?.contains("Audio Loudness Normalizer") == true)
    }

    // MARK: report / warnings

    func testRenderedTrackLogsWithoutWarning() {
        let report = D.report(input(trueHDAtmos, delivery: .bridged, pipeline: "TrueHD Atmos → PCM 9.1.6"))
        XCTAssertEqual(report.path, .spatialPCM)
        XCTAssertEqual(report.bedLayout, "9.1.6")
        XCTAssertNil(report.warning)
        XCTAssertTrue(report.message.contains("path=spatial-pcm bed=9.1.6 track=1 codec=truehd"))
        XCTAssertTrue(report.message.contains("requested=render(9.1.6)"))
        XCTAssertFalse(report.message.contains("WARNING"))
    }

    func testShapingThatBlocksTheRenderNamesEachSetting() {
        let cases: [(AudioShaping, String)] = [
            (AudioShaping(loudnessTargetLUFS: -24), "Audio Loudness Normalizer"),
            (AudioShaping(dialogueGainDB: 6), "Enhance Dialogue"),
            (AudioShaping(maxChannels: 2, lfeMixDB: 0), "Preserve Subwoofer Bass in Stereo"),
            (AudioShaping(compressor: .night), "Reduce Loud Sounds"),
        ]
        for (shaping, name) in cases {
            let report = D.report(input(dtsX, delivery: .bridged, pipeline: "DTS-HD MA → PCM bridge (shaped)", shaping: shaping))
            XCTAssertEqual(report.path, .channelBridge)
            let warning = try? XCTUnwrap(report.warning)
            XCTAssertTrue(warning?.contains("audio shaping (\(name))") == true, "\(name): \(warning ?? "nil")")
            XCTAssertTrue(warning?.contains("DTS:X spatial render") == true)
            XCTAssertTrue(report.message.contains("WARNING: audio shaping"))
        }
        let both = D.shapingBlockers(AudioShaping(dialogueGainDB: 3, loudnessTargetLUFS: -20))
        XCTAssertEqual(both, ["Audio Loudness Normalizer", "Enhance Dialogue"])
    }

    func testLFELevelAloneIsNotShaping() {
        XCTAssertEqual(D.shapingBlockers(AudioShaping(lfeMixDB: 0)), [])
        XCTAssertEqual(D.shapingBlockers(AudioShaping()), [])
    }

    func testNoWarningWhenRenderingIsOffOrTrackIsNotEligible() {
        XCTAssertNil(D.report(input(trueHDAtmos, delivery: .bridged, pipeline: "TrueHD → FLAC bridge", requested: .off)).warning)
        XCTAssertNil(D.report(input(plainTrueHD, delivery: .bridged, pipeline: "TrueHD → FLAC bridge")).warning)
        XCTAssertNil(D.report(input(eac3Atmos, delivery: .streamCopy, pipeline: "Stream-copy (EAC3+JOC Atmos)",
                                    shaping: AudioShaping(loudnessTargetLUFS: -24))).warning)
    }

    func testOtherFallbackReasons() {
        XCTAssertEqual(D.report(input(trueHDAtmos, delivery: .bridged, pipeline: "TrueHD → FLAC bridge", os: false)).warning,
                       "TrueHD Atmos spatial render needs tvOS 26 or later")
        XCTAssertTrue(D.report(input(trueHDAtmos, delivery: .bridged, pipeline: "TrueHD → FLAC bridge", traits: false))
            .warning?.contains("TrueHDObjectAudio") == true)
        var at96 = trueHDAtmos
        at96.sampleRate = 96_000
        XCTAssertEqual(D.report(input(at96, delivery: .bridged, pipeline: "TrueHD → FLAC bridge")).warning,
                       "TrueHD Atmos at 96000 Hz is not rendered (48 kHz only)")
        XCTAssertTrue(D.report(input(trueHDAtmos, delivery: .bridged, pipeline: "TrueHD → FLAC bridge"))
            .warning?.hasPrefix("the engine kept the channel-bridge path") == true)
    }

    // MARK: route

    private let hdmiMAT = D.RouteFacts(port: "HDMIOutput", maxChannels: 32, outputChannels: 32)
    private let hdmiLPCM = D.RouteFacts(port: "HDMIOutput", maxChannels: 8, outputChannels: 8)

    /// Seen on device: Apple TV Spatial Audio off left the HDMI route at 8 channels, and the soundbar
    /// showed LPCM 7.1 for a `spatial-pcm` 9.1.6 bed.
    func testSpatialPCMOnAnEightChannelRouteWarnsAboutAppleTVSpatialAudio() {
        var i = input(trueHDAtmos, delivery: .bridged, pipeline: "TRUEHD Atmos → PCM 9.1.6")
        i.route = hdmiLPCM
        let report = D.report(i)
        XCTAssertEqual(report.path, .spatialPCM)
        XCTAssertTrue(report.message.contains("route=HDMIOutput routeMax=8 routeOut=8"))
        XCTAssertTrue(report.warning?.contains("folds it to 7.1 PCM") == true)
        XCTAssertTrue(report.warning?.contains("Apple TV Settings > Audio > Spatial Audio") == true)
    }

    func testSpatialPCMOnAMATCapableRouteHasNoWarning() {
        var i = input(dtsX, delivery: .bridged, pipeline: "DTS:X → PCM 9.1.6")
        i.route = hdmiMAT
        let report = D.report(i)
        XCTAssertNil(report.warning)
        XCTAssertTrue(report.message.contains("route=HDMIOutput routeMax=32 routeOut=32"))
    }

    func testRouteWarningCoversTheSystemAtmosBedButNotOtherPaths() {
        var joc = input(eac3Atmos, delivery: .bridged, pipeline: "eac3 Atmos → PCM 7.1.4 (system decoder)")
        joc.route = hdmiLPCM
        XCTAssertNotNil(D.report(joc).warning)

        var apac = input(trueHDAtmos, delivery: .bridged, pipeline: "TrueHD Atmos → APAC 9.1.6")
        apac.route = D.RouteFacts(port: "AirPlay", maxChannels: 2, outputChannels: 2)
        XCTAssertNil(D.report(apac).warning, "APAC travels compressed; the route's PCM channel count does not apply")

        var bridge = input(plainTrueHD, delivery: .bridged, pipeline: "TrueHD → FLAC bridge")
        bridge.route = hdmiLPCM
        XCTAssertNil(D.report(bridge).warning)

        XCTAssertFalse(D.RouteFacts(port: "HDMIOutput", maxChannels: 0, outputChannels: 0).foldsHeights)
    }

    func testShapingWarningTakesPrecedenceOverTheRouteWarning() {
        var i = input(trueHDAtmos, delivery: .bridged, pipeline: "TrueHD → PCM bridge (shaped)",
                      shaping: AudioShaping(loudnessTargetLUFS: -24))
        i.route = hdmiLPCM
        XCTAssertTrue(D.report(i).warning?.contains("audio shaping") == true)
    }

    func testRequestedDescriptions() {
        XCTAssertEqual(D.describe(.off), "off")
        XCTAssertEqual(D.describe(.render(.l916)), "render(9.1.6)")
        XCTAssertEqual(D.describe(.lpcm(.l714)), "lpcm(7.1.4)")
        XCTAssertEqual(D.describe(.apac(.l512)), "apac(5.1.2)")
    }
}
