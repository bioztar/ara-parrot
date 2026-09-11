import Foundation
import MLX
import Testing
@testable import AraCore

/// The measurement behind `MLXFormatter.gpuCacheLimitBytes`: what a day of
/// dictation does to the daemon's GPU memory.
///
/// **Opt-in**, for the same reason as `MLXLatencyBenchmark` — it loads the
/// 0.9 GB model and runs real generations:
///
/// ```
/// ARA_MLX_MEM=1 swift test --filter MLXMemory
/// ```
///
/// What it pins is the property the field footprint violated: MLX's held
/// memory must stop growing. Utterance lengths climb deliberately, because
/// that is what mints new KV-cache buckets — the field process had 3127
/// IOAccelerator regions and 3.2 GB in them, and a cache that keeps one
/// bucket per length it has ever seen is how a menu-bar app gets there.
@Suite("MLXMemory")
struct MLXMemoryBenchmark {
    /// The same sentence repeated, so each pass asks for a longer generation
    /// than the last: `maxTokens(forCharacters:)` scales with the transcript.
    static func transcript(sentences: Int) -> String {
        Array(repeating:
            "so the thing is i dont really know if we should ship on friday "
            + "i mean the tests are green but nobody has looked at the migration yet",
            count: sentences).joined(separator: " and then ")
    }

    @Test("held GPU memory stays inside the cache budget")
    func memoryIsBounded() async throws {
        guard ProcessInfo.processInfo.environment["ARA_MLX_MEM"] == "1" else { return }
        try #require(MLXModel.isPresent,
                     "run `\(MLXModel.downloadCommand)` first")

        // The daemon's own budget and the daemon's own utterance lengths: this
        // is a day of dictation, not a stress test. Twenty passes of one to
        // three sentences is what a working morning looks like, and the field
        // report is a footprint that grew across a working day.
        let formatter = MLXFormatter()
        try await formatter.warmUp()

        // stderr, not `print`: the swift-testing runner buffers stdout until
        // the test ends, and the whole point of these lines is watching the
        // number move while it is still moving.
        func line(_ label: String) {
            let snapshot = MLX.Memory.snapshot()
            FileHandle.standardError.write(Data(String(
                format: "MEM %-10@ active %6.0f MB · cache %6.0f MB · peak %6.0f MB\n",
                label as NSString,
                Double(snapshot.activeMemory) / 1_048_576,
                Double(snapshot.cacheMemory) / 1_048_576,
                Double(snapshot.peakMemory) / 1_048_576).utf8))
        }
        line("loaded")

        for pass in 1...20 {
            let sentences = (pass % 3) + 1
            _ = try? await formatter.format(Self.transcript(sentences: sentences),
                                            mode: ModeRegistry.defaultMode)
            if pass % 5 == 0 { line("pass \(pass)") }
        }

        // The cache is the thing that grew without bound — 792 MB to 3284 MB
        // over seven utterances before `releaseHeldMemory` existed. 256 MB is
        // far under that and far over the 21–91 MB the fixed path measures, so
        // it fails on a regression and not on ordinary variation.
        let cache = MLX.Memory.cacheMemory
        #expect(cache <= 256 * 1_048_576, "cache held \(cache / 1_048_576) MB")
    }
}
