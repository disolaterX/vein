import CryptoKit
import FluidAudio
import Foundation

/// One model Vein offers. Ids match `app/models.blood`.
struct Offer {
    enum Kind {
        case parakeet(AsrModelVersion)
        case unified
        case cohere
        case tiny(language: String)
    }
    let kind: Kind
    let repo: String
    var revision = "main"
    /// The part of the repository this model lives in: a folder, or one file for Cohere and TinyASR.
    var path = ""

    static let all: [String: Offer] = [
        "ultra": Offer(kind: .parakeet(.ultra), repo: "FluidInference/parakeet-ultra-coreml"),
        "phonon25": Offer(
            kind: .parakeet(.phonon25), repo: "ferdinandl007/phonon-2.5-ane-coreml",
            revision: "a3de99843d5a0c69ea83ba83aa2ff60f28783da8"),
        "bark": Offer(kind: .parakeet(.bark3Clean), repo: "FluidInference/bark-3.0-coreml", path: "bark-3.0-clean/"),
        "v2": Offer(kind: .parakeet(.v2), repo: "FluidInference/parakeet-tdt-0.6b-v2-coreml"),
        "redux": Offer(kind: .parakeet(.redux), repo: "FluidInference/parakeet-redux-coreml"),
        "110m": Offer(kind: .parakeet(.tdtCtc110m), repo: "FluidInference/parakeet-tdt-ctc-110m-coreml"),
        "tiny-en": Offer(kind: .tiny(language: "en"), repo: "TelegramMessenger/TinyASR", path: "models/en-ru-uk.tzf"),
        "tiny-hi": Offer(kind: .tiny(language: "hi"), repo: "TelegramMessenger/TinyASR", path: "models/hi-mr-ur.tzf"),
        "unified": Offer(kind: .unified, repo: "FluidInference/parakeet-unified-en-0.6b-coreml"),
        "cohere-nano": Offer(
            kind: .cohere, repo: "handy-computer/cohere-transcribe-2.0-nano-gguf",
            path: "cohere-transcribe-2.0-nano-Q4_K_M.gguf"),
        "cohere": Offer(
            kind: .cohere, repo: "handy-computer/cohere-transcribe-2.0-gguf", path: "cohere-transcribe-2.0-Q4_K_M.gguf"),
    ]

    private static let own = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Vein/Models")
    static let voiceDetector = own.appendingPathComponent("silero_vad.onnx")

    private static let transfer = Transfer()

    /// Where the model lives: a folder, or a single file for Cohere and TinyASR.
    var place: URL {
        switch kind {
        case .parakeet(let version): AsrModels.defaultCacheDirectory(for: version)
        case .unified: Self.own.appendingPathComponent(Repo.parakeetUnified.folderName)
        case .cohere, .tiny: Self.own.appendingPathComponent(URL(fileURLWithPath: path).lastPathComponent)
        }
    }

    private var staged: URL { Self.own.appendingPathComponent("incoming/\(place.lastPathComponent)") }
    /// The checksum a single-file model was downloaded with, because TinyASR's is kept unpacked.
    private var note: URL { place.appendingPathExtension("sha256") }

    var installed: Bool {
        switch kind {
        case .parakeet(let version): AsrModels.modelsExist(at: place, version: version)
        case .unified, .cohere: exists(place)
        case .tiny: exists(place) && exists(Self.voiceDetector)
        }
    }

    /// Bytes on disk so far, counting an update that is still coming in.
    var bytes: UInt64 {
        switch kind {
        case .parakeet: size(exists(staged) ? staged : place)
        case .unified, .tiny: size(staged)
        case .cohere: UInt64(Self.transfer.task?.countOfBytesReceived ?? 0)
        }
    }

    func remove() throws {
        try FileManager.default.removeItem(at: place)
        try? FileManager.default.removeItem(at: note)
    }

    /// Downloads the model, or its newer version. An installed model is replaced only once the new one is complete.
    func download() async throws {
        switch kind {
        case .parakeet(let version):
            guard installed else { _ = try await AsrModels.download(version: version); return }
            _ = try await AsrModels.download(to: staged, version: version)
            _ = try FileManager.default.replaceItemAt(place, withItemAt: staged)
        case .unified:
            try await ModelHub.download(.parakeetUnified, to: staged.deletingLastPathComponent(), variant: "offline")
            _ = try FileManager.default.replaceItemAt(place, withItemAt: staged)
        case .cohere:
            let (file, sum) = try await fetch(path, try await listing())
            defer { try? FileManager.default.removeItem(at: file) }
            _ = try Cohere(model: file)
            try FileManager.default.createDirectory(at: staged.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: staged)
            try FileManager.default.moveItem(at: file, to: staged)
            _ = try FileManager.default.replaceItemAt(place, withItemAt: staged)
            try sum.write(to: note, atomically: true, encoding: .utf8)
        case .tiny(let language):
            let files = try await listing()
            if !exists(Self.voiceDetector) { _ = try await unpack("models/silero_vad.onnx", files, to: Self.voiceDetector) }
            let sum = try await unpack(path, files, to: staged)
            _ = try TinyASR(model: staged, language: language)
            _ = try FileManager.default.replaceItemAt(place, withItemAt: staged)
            try sum.write(to: note, atomically: true, encoding: .utf8)
        }
    }

    /// True when the published files differ from the ones on this Mac.
    func outdated() async throws -> Bool {
        let files = try await listing()
        let saved = try? String(contentsOf: note, encoding: .utf8)
        switch kind {
        case .tiny: return files["\(path).gz"]?.lfs?.oid != saved
        case .cohere: return files[path]?.lfs?.oid != saved
        default: break
        }
        for (name, file) in files where name.hasPrefix(path) {
            let local = place.appendingPathComponent(String(name.dropFirst(path.count)))
            guard exists(local) else { continue }
            if size(local) != file.size { return true }
            if let sum = file.lfs?.oid, try checksum(local) != sum { return true }
        }
        return false
    }

    private struct Remote: Decodable {
        struct LFS: Decodable { let oid: String }
        let path: String
        let size: UInt64
        let lfs: LFS?
        let type: String
    }

    private func listing() async throws -> [String: Remote] {
        let folder = path.contains("/") ? "/" + path.prefix { $0 != "/" } : ""
        let url = URL(string: "https://huggingface.co/api/models/\(repo)/tree/\(revision)\(folder)?recursive=true")!
        let (data, response) = try await URLSession.shared.data(from: url)
        try check(response)
        let files = try JSONDecoder().decode([Remote].self, from: data).filter { $0.type == "file" }
        return Dictionary(uniqueKeysWithValues: files.map { ($0.path, $0) })
    }

    private func fetch(_ name: String, _ files: [String: Remote]) async throws -> (file: URL, sum: String) {
        guard let sum = files[name]?.lfs?.oid else { throw Problem("That model is no longer published.") }
        let url = URL(string: "https://huggingface.co/\(repo)/resolve/\(revision)/\(name)")!
        let (file, response) = try await URLSession.shared.download(from: url, delegate: Self.transfer)
        do {
            try check(response)
            guard try checksum(file) == sum else { throw Problem("The download was damaged. Try again.") }
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
        return (file, sum)
    }

    private func unpack(_ name: String, _ files: [String: Remote], to target: URL) async throws -> String {
        let (file, sum) = try await fetch("\(name).gz", files)
        defer { try? FileManager.default.removeItem(at: file) }
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try gunzip(Data(contentsOf: file)).write(to: target, options: .atomic)
        return sum
    }
}

/// The download that is running, for its progress.
private final class Transfer: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private(set) weak var task: URLSessionTask?
    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) { self.task = task }
}

struct Problem: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

private func size(_ url: URL) -> UInt64 {
    let keys: Set<URLResourceKey> = [.fileSizeKey, .isDirectoryKey]
    guard let values = try? url.resourceValues(forKeys: keys) else { return 0 }
    if values.isDirectory != true { return UInt64(values.fileSize ?? 0) }
    let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys))
    var total: UInt64 = 0
    while let file = files?.nextObject() as? URL {
        let values = try? file.resourceValues(forKeys: keys)
        if values?.isDirectory != true { total += UInt64(values?.fileSize ?? 0) }
    }
    return total
}

private func checksum(_ url: URL) throws -> String {
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    var hash = SHA256()
    while let part = try file.read(upToCount: 8 << 20), !part.isEmpty { hash.update(data: part) }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
}

private func check(_ response: URLResponse) throws {
    guard let code = (response as? HTTPURLResponse)?.statusCode, code == 200 else {
        throw Problem("Hugging Face didn't answer properly. Try again later.")
    }
}

/// Unpacks a gzip file: a header, raw deflate data, then 8 bytes of checksum.
private func gunzip(_ data: Data) throws -> Data {
    let bad = Problem("The download was damaged. Try again.")
    guard data.count > 18, data[0] == 0x1f, data[1] == 0x8b else { throw bad }
    let flags = data[3]
    var at = 10
    if flags & 4 != 0 { at += 2 + Int(data[10]) + Int(data[11]) << 8 }
    for bit: UInt8 in [8, 16] where flags & bit != 0 {
        guard at < data.count, let end = data[at...].firstIndex(of: 0) else { throw bad }
        at = end + 1
    }
    if flags & 2 != 0 { at += 2 }
    guard at < data.count - 8 else { throw bad }
    return try (data.subdata(in: at..<data.count - 8) as NSData).decompressed(using: .zlib) as Data
}
