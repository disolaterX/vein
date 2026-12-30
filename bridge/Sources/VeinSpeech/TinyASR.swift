import CTinyASR
import Foundation

final class TinyASR {
    private let models: OpaquePointer
    private let language: String

    init(model: URL, language: String) throws {
        var why = [CChar](repeating: 0, count: 512)
        guard let models = tinyasr_load_file(model.path, Offer.voiceDetector.path, &why, why.count) else {
            throw Problem(String(cString: why))
        }
        var cores: Int32 = 1
        var size = MemoryLayout<Int32>.size
        sysctlbyname("hw.perflevel0.physicalcpu", &cores, &size, nil, 0)
        tinyasr_set_threads(models, UInt32(min(cores, 4)))
        self.models = models
        self.language = language
    }

    deinit { tinyasr_free(models) }

    func transcribe(_ samples: [Float], words: [String]) throws -> String {
        var why = [CChar](repeating: 0, count: 512)
        guard let file = tinyasr_file_new(models, language, 0, &why, why.count) else { throw Problem(String(cString: why)) }
        defer { tinyasr_file_free(file) }
        if !words.isEmpty { tinyasr_file_set_context(file, words.joined(separator: " "), nil, nil, 0) }
        // Its voice detector misses speech that starts at the very first sample, so lead in with half a second of silence.
        tinyasr_file_push(file, [Float](repeating: 0, count: 8000), 8000)
        tinyasr_file_push(file, samples, samples.count)
        tinyasr_file_finish(file)
        struct Word: Decodable { let text: String; let join: Bool? }
        var text = ""
        while let part = tinyasr_file_next(file) {
            for word in try JSONDecoder().decode([Word].self, from: Data(String(cString: part).utf8)) {
                text += (word.join == true ? "" : " ") + word.text
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
