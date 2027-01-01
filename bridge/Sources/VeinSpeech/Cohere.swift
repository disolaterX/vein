import CTranscribe
import Foundation

final class Cohere {
    private let session: OpaquePointer

    private static let engine: Void = {
        transcribe_log_set(nil, nil)
        // Without this ggml wakes the processor every 5 ms until Vein quits, even with no model loaded.
        setenv("GGML_METAL_NO_RESIDENCY", "1", 1)
        _ = transcribe_device_count()
        // ggml's own cleanup at exit crashes while a model is loaded (ggml-metal-device.m, rsets assertion), so leave before it runs. Counting devices registers that cleanup first.
        atexit { _exit(0) }
    }()

    init(model: URL) throws {
        _ = Self.engine
        var session: OpaquePointer?
        let status = transcribe_open(model.path, nil, nil, &session)
        guard let session else { throw Problem("That model didn't load (\(String(cString: transcribe_status_string(Int32(status.rawValue))))). Delete it and download it again.") }
        self.session = session
    }

    deinit { transcribe_session_free(session) }

    func transcribe(_ samples: [Float], language: String?) throws -> String {
        // It makes up words when the microphone is muted and every sample is zero.
        guard samples.contains(where: { abs($0) > 0.001 }) else { return "" }
        var options = transcribe_run_params()
        transcribe_run_params_init(&options)
        options.timestamps = TRANSCRIBE_TIMESTAMPS_NONE
        let code = language.flatMap { strdup($0) }
        defer { free(code) }
        options.language = UnsafePointer(code)
        let status = transcribe_run(session, samples, Int32(samples.count), &options)
        guard [TRANSCRIBE_OK, TRANSCRIBE_ERR_OUTPUT_TRUNCATED, TRANSCRIBE_ERR_OUTPUT_REPETITION].contains(status) else {
            throw Problem(String(cString: transcribe_status_string(Int32(status.rawValue))))
        }
        return String(cString: transcribe_full_text(session)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
