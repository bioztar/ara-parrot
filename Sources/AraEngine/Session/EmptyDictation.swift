import Foundation

/// Why an utterance produced no text — PLACEHOLDER DOC.
public enum EmptyDictation: Equatable, Sendable {
    case noAudio
    case silence
    case tooShort(lateStart: Bool)
    case unrecognised

    /// Whisper's floor, in seconds.
    public static let minimumSeconds: Double = 1.0

    /// The RMS below which a buffer carries no sound.
    public static let silenceRMS: Float = 0.005

    /// Leading silence worth mentioning.
    public static let lateStartSeconds: Double = 0.25

    public var message: String {
        switch self {
        case .noAudio: return "no audio captured"
        case .silence: return "only silence — check your microphone"
        case .tooShort(lateStart: false): return "too short — hold the key while you speak"
        case .tooShort(lateStart: true): return "too short — your mic starts late; hold the key longer"
        case .unrecognised: return "couldn't make out any words"
        }
    }

    public var reason: String {
        switch self {
        case .noAudio: return "no audio captured"
        case .silence: return "silence"
        case .tooShort(lateStart: false): return "too short"
        case .tooShort(lateStart: true): return "too short, late start"
        case .unrecognised: return "nothing recognised"
        }
    }

    /// Why this utterance produced nothing worth typing, or `nil` when it did.
    ///
    /// ## The audio outranks the transcript
    ///
    /// Whisper does not answer silence with silence. It was trained on
    /// captioned video, so a buffer with nothing in it comes back as "Thank
    /// you." or "Thanks for watching!" — confident, well-formed, and entirely
    /// invented. Reported from use as ara saying thank you to a recording
    /// nobody spoke into.
    ///
    /// This used to open with a guard that returned `nil` for any non-blank
    /// transcript, which meant every check below it — including the rms that
    /// says the microphone heard nothing — was only ever reached when Whisper
    /// had already admitted it had nothing. The moment it invented something
    /// instead, the evidence was skipped and the invention was typed.
    ///
    /// So the sound comes first. If the buffer carried none, anything derived
    /// from it was made up, however plausible it reads.
    ///
    /// `rms` is the *loudest window*, not the mean — see `peakRMS` for the
    /// false "only silence" the mean produced on long utterances.
    ///
    /// ## Why not a list of known phrases
    ///
    /// Matching "thank you" and its friends would need one list per language
    /// Whisper speaks, would fail on the next wording it invents, and would
    /// eventually reject a user who really did dictate "thank you" into a live
    /// microphone. The rms is language-neutral and describes the recording
    /// rather than guessing at the words.
    public static func diagnose(sampleCount: Int, seconds: Double, rms: Float,
                                leadingSilence: Double,
                                transcript: String) -> EmptyDictation? {
        if sampleCount == 0 { return .noAudio }
        if rms < silenceRMS { return .silence }
        guard transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        if seconds < minimumSeconds {
            return .tooShort(lateStart: leadingSilence >= lateStartSeconds)
        }
        return .unrecognised
    }

    /// The loudest 100 ms in the recording.
    ///
    /// The silence check used to read the mean rms of the whole buffer, which
    /// is a measure of how much of the recording was speech rather than of
    /// whether any speech happened. Mean square dilutes with length: the same
    /// voice, the same microphone, held for a minute with ordinary pauses in
    /// it, averages down towards the floor until an utterance the user
    /// actually spoke is rejected as "only silence". Reported from use as the
    /// error arriving after talking for a while, with the level meter — which
    /// reads per-buffer rms and so never diluted — visibly moving throughout.
    ///
    /// The loudest window does not dilute. A buffer with real speech anywhere
    /// in it has one window above the floor however long the recording is, and
    /// a buffer of genuine silence has none, which is the question this
    /// measure is asked.
    public static func peakRMS(_ samples: [Float], sampleRate: Double) -> Float {
        guard !samples.isEmpty, sampleRate > 0 else { return 0 }
        let window = max(1, Int(sampleRate / 10))   // 100 ms
        var peak: Double = 0
        var index = 0
        while index < samples.count {
            let end = min(index + window, samples.count)
            var sum: Double = 0
            for i in index..<end { sum += Double(samples[i] * samples[i]) }
            peak = max(peak, (sum / Double(end - index)).squareRoot())
            index = end
        }
        return Float(peak)
    }

    /// Seconds of silence before the first sound.
    public static func leadingSilence(_ samples: [Float],
                                      sampleRate: Double) -> Double {
        guard !samples.isEmpty, sampleRate > 0 else { return 0 }
        let frame = max(1, Int(sampleRate / 100))   // 10 ms
        var index = 0
        while index < samples.count {
            let end = min(index + frame, samples.count)
            var sum: Double = 0
            for i in index..<end { sum += Double(samples[i] * samples[i]) }
            if (sum / Double(end - index)).squareRoot() >= Double(silenceRMS) {
                break
            }
            index = end
        }
        return Double(index) / sampleRate
    }
}
