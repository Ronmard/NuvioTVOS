import Foundation
import AetherEngine

/// Names the audio path AetherEngine took for the active track, so a playback log says whether a
/// TrueHD Atmos / DTS:X track was rendered to a spatial bed or fell back to the channel bridge, and why.
/// Pure: built from published engine facts, so it can be unit tested without a session.
enum AudioPathDiagnostics {
    enum Path: String, Equatable {
        /// Objects and heights rendered into a speaker bed, delivered as linear PCM (HDMI).
        case spatialPCM = "spatial-pcm"
        /// Objects and heights rendered into a speaker bed, delivered as APAC (AirPlay, or forced).
        case spatialAPAC = "spatial-apac"
        /// E-AC-3 JOC decoded to a PCM bed by the system's Atmos decoder (software host).
        case systemAtmosDecoder = "system-atmos-decoder"
        /// E-AC-3 JOC bitstream passed through unchanged; the sink decodes the Atmos.
        case streamCopyAtmos = "stream-copy-atmos"
        case streamCopy = "stream-copy"
        /// FLAC / E-AC-3 / PCM channel bridge: bed channels only, objects and heights are lost.
        case channelBridge = "channel-bridge"
        case decoded = "decoded"
        case playerManaged = "player-managed"
        case dropped = "dropped"
        case noAudio = "no-audio"
        case unknown = "unknown"

        var isSpatialRender: Bool { self == .spatialPCM || self == .spatialAPAC }
    }

    enum SpatialSource: String, Equatable {
        case trueHDAtmos = "truehd-atmos"
        case dtsX = "dts:x"
    }

    /// The facts about a track the classifier needs, separate from `TrackInfo` so tests can build them.
    struct TrackFacts: Equatable {
        var id: Int
        var codec: String
        var profile: String?
        var channels: Int
        var sampleRate: Int
        var isAtmos: Bool
        var isDTSX: Bool

        init(id: Int, codec: String, profile: String? = nil, channels: Int = 0, sampleRate: Int = 0,
             isAtmos: Bool = false, isDTSX: Bool = false) {
            self.id = id
            self.codec = codec
            self.profile = profile
            self.channels = channels
            self.sampleRate = sampleRate
            self.isAtmos = isAtmos
            self.isDTSX = isDTSX
        }

        init(_ track: TrackInfo) {
            self.init(
                id: track.id,
                codec: track.codec,
                profile: track.profile,
                channels: track.channels,
                sampleRate: track.sampleRate,
                isAtmos: track.isAtmos || track.trueHDAtmos == .atmos,
                isDTSX: track.isDTSX
            )
        }

        /// The sources `objectAudioRendering` applies to. Everything else keeps `audioBridgeMode`.
        /// The profile string counts too: `isAtmos` / `trueHDAtmos` can still be unset when the route
        /// is built, while FFmpeg already names the profile ("Dolby TrueHD + Dolby Atmos", "DTS:X").
        var spatialSource: SpatialSource? {
            let codec = codec.lowercased()
            let profile = profile?.lowercased() ?? ""
            if codec == "truehd", isAtmos || profile.contains("atmos") { return .trueHDAtmos }
            if (codec == "dts" || codec == "dca"), isDTSX || profile.contains("dts:x") { return .dtsX }
            return nil
        }
    }

    struct Input: Equatable {
        var track: TrackFacts?
        var delivery: AudioDelivery
        var pipeline: String?
        var requested: ObjectAudioRendering
        var shaping: AudioShaping
        var osSupportsRendering: Bool
        var trueHDTraitBuiltIn: Bool
        var dtsxTraitBuiltIn: Bool
        /// The output route the system reports, nil where there is no audio session (tests, macOS).
        var route: RouteFacts? = nil
    }

    /// `AVAudioSession`'s view of the output. On HDMI, `maxChannels` is the number that decides
    /// whether a rendered bed keeps its heights: tvOS offers 32 when it can wrap multichannel PCM as
    /// Dolby MAT (Apple TV Spatial Audio on, an Atmos sink), and 8 when it cannot, in which case a
    /// 9.1.6 bed is folded to 7.1 PCM before it leaves the box.
    struct RouteFacts: Equatable {
        var port: String
        var maxChannels: Int
        var outputChannels: Int

        /// A PCM bed with heights needs more than the eight channels of plain HDMI LPCM.
        var foldsHeights: Bool { maxChannels > 0 && maxChannels <= 8 }
    }

    struct Report: Equatable {
        var path: Path
        var bedLayout: String?
        /// Set when the track could have been rendered spatially and was not, for a reason the user
        /// can act on or should know about.
        var warning: String?
        var message: String
    }

    // MARK: Classification

    /// Reads the path off the engine's delivery class and its pipeline label
    /// (`activeAudioDecoder`, e.g. "TrueHD Atmos → PCM 9.1.6", "DTS-HD MA → FLAC bridge").
    static func classify(delivery: AudioDelivery, pipeline: String?) -> (path: Path, bedLayout: String?) {
        switch delivery {
        case .noAudioInSource: return (.noAudio, nil)
        case .droppedNoPipeline: return (.dropped, nil)
        case .playerManaged: return (.playerManaged, nil)
        case .none, .streamCopy, .bridged, .decoded: break
        }

        let label = pipeline?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if let bed = renderedBed(in: label) {
            if label.contains("(system decoder)") { return (.systemAtmosDecoder, bed.layout) }
            return (bed.format == "apac" ? .spatialAPAC : .spatialPCM, bed.layout)
        }
        if label.contains("atmos → renderer (compressed)") || label.contains("stream-copy (eac3+joc atmos)") {
            return (.streamCopyAtmos, nil)
        }
        if label.hasPrefix("stream-copy") { return (.streamCopy, nil) }
        if label.contains(" bridge") { return (.channelBridge, nil) }
        if label.contains("→ coreaudio") { return (.decoded, nil) }

        switch delivery {
        case .streamCopy: return (.streamCopy, nil)
        case .bridged: return (.channelBridge, nil)
        case .decoded: return (.decoded, nil)
        default: return (.unknown, nil)
        }
    }

    /// "… → pcm 9.1.6" / "… → apac 7.1.4": the rendered-bed form of the label. A channel bridge
    /// ("→ pcm bridge") carries no layout and does not match.
    private static func renderedBed(in label: String) -> (format: String, layout: String)? {
        guard let arrow = label.range(of: "→ ") else { return nil }
        let tail = label[arrow.upperBound...].split(separator: " ")
        guard tail.count >= 2 else { return nil }
        let format = String(tail[0])
        let layout = String(tail[1])
        guard format == "pcm" || format == "apac" else { return nil }
        let parts = layout.split(separator: ".")
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else { return nil }
        return (format, layout)
    }

    // MARK: Shaping

    /// The app settings whose shaping makes the engine skip object rendering (any active shaping
    /// sends the session through the PCM channel bridge). Empty when shaping is off.
    static func shapingBlockers(_ shaping: AudioShaping) -> [String] {
        guard shaping.isActive else { return [] }
        var blockers: [String] = []
        if shaping.loudnessTargetLUFS != nil { blockers.append("Audio Loudness Normalizer") }
        if shaping.dialogueGainDB > 0 { blockers.append("Enhance Dialogue") }
        if shaping.compressor != nil { blockers.append("Reduce Loud Sounds") }
        if let cap = shaping.maxChannels, cap < 8 { blockers.append("Preserve Subwoofer Bass in Stereo") }
        if blockers.isEmpty { blockers.append(shaping.summary) }
        return blockers
    }

    // MARK: Report

    static func report(_ input: Input) -> Report {
        let (path, bed) = classify(delivery: input.delivery, pipeline: input.pipeline)
        let source = input.track?.spatialSource
        let warning = spatialWarning(input: input, path: path, source: source)
            ?? routeWarning(route: input.route, path: path, bed: bed)

        var fields: [String] = ["path=\(path.rawValue)"]
        if let bed { fields.append("bed=\(bed)") }
        if let track = input.track {
            fields.append("track=\(track.id)")
            fields.append("codec=\(track.codec.isEmpty ? "?" : track.codec)")
            if let profile = track.profile, !profile.isEmpty { fields.append("profile=\"\(profile)\"") }
            if track.channels > 0 { fields.append("ch=\(track.channels)") }
            if track.sampleRate > 0 { fields.append("rate=\(track.sampleRate)") }
            fields.append("spatialSource=\(source?.rawValue ?? "none")")
        } else {
            fields.append("track=none")
        }
        fields.append("requested=\(describe(input.requested))")
        fields.append("delivery=\(input.delivery.rawValue)")
        fields.append("pipeline=\"\(input.pipeline ?? "")\"")
        fields.append("shaping=\"\(input.shaping.summary)\"")
        fields.append("traits=truehd:\(input.trueHDTraitBuiltIn ? "on" : "off"),dtsx:\(input.dtsxTraitBuiltIn ? "on" : "off")")
        if let route = input.route {
            fields.append("route=\(route.port) routeMax=\(route.maxChannels) routeOut=\(route.outputChannels)")
        }
        var message = "audio " + fields.joined(separator: " ")
        if let warning { message += " WARNING: \(warning)" }
        return Report(path: path, bedLayout: bed, warning: warning, message: message)
    }

    /// A rendered PCM bed (or the system decoder's Atmos bed) on a route of eight channels or fewer is
    /// folded to 7.1 by tvOS: the log says spatial, the soundbar shows LPCM 7.1 and plays no heights.
    /// Seen on device with Apple TV Spatial Audio off (route max=8; max=32 once it was on).
    private static func routeWarning(route: RouteFacts?, path: Path, bed: String?) -> String? {
        guard let route, route.foldsHeights,
              path == .spatialPCM || path == .systemAtmosDecoder else { return nil }
        return "the \(bed ?? "rendered") bed reaches a \(route.port) route of \(route.maxChannels) channels, "
            + "so tvOS folds it to 7.1 PCM and the heights are lost. Likely cause: Spatial Audio is off in "
            + "Apple TV Settings > Audio > Spatial Audio (turn it on for Dolby MAT / Atmos)."
    }

    private static func spatialWarning(input: Input, path: Path, source: SpatialSource?) -> String? {
        guard let source, input.requested != .off, !path.isSpatialRender else { return nil }
        // Still opening: nothing has been decided yet.
        guard input.delivery != .none else { return nil }
        let name = source == .trueHDAtmos ? "TrueHD Atmos" : "DTS:X"
        let blockers = shapingBlockers(input.shaping)
        if !blockers.isEmpty {
            return "audio shaping (\(blockers.joined(separator: ", "))) blocks the \(name) spatial render; "
                + "the track plays through the channel bridge without heights. Turn those off to render it."
        }
        if !input.osSupportsRendering {
            return "\(name) spatial render needs tvOS 26 or later"
        }
        if source == .trueHDAtmos, !input.trueHDTraitBuiltIn {
            return "this build lacks the TrueHDObjectAudio trait, so TrueHD Atmos cannot be rendered"
        }
        if source == .dtsX, !input.dtsxTraitBuiltIn {
            return "this build lacks the DTSXObjectAudio trait, so DTS:X cannot be rendered"
        }
        if let rate = input.track?.sampleRate, rate > 0, rate != 48_000 {
            return "\(name) at \(rate) Hz is not rendered (48 kHz only)"
        }
        return "the engine kept the \(path.rawValue) path for \(name) (live session or render failure; see the AetherEngine log)"
    }

    static func describe(_ rendering: ObjectAudioRendering) -> String {
        switch rendering {
        case .off: return "off"
        case .render(let layout): return "render(\(layout.rawValue))"
        case .apac(let layout): return "apac(\(layout.rawValue))"
        case .lpcm(let layout): return "lpcm(\(layout.rawValue))"
        }
    }
}
