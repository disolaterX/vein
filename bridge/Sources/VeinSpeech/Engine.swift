import FluidAudio
import Foundation

final class Engine: @unchecked Sendable {
    static let shared = Engine()

    private enum Model {
        case parakeet(AsrManager)
        case unified(UnifiedAsrManager)
        case cohere(Cohere)
        case tiny(TinyASR)
    }

    var wanted = "ultra"
    var spoken = "en"
    private var model: Model?
    private var loaded = ""
    private var next: (id: String, model: Model)?
    private var job: Task<Void, Never>?
    private(set) var stale: Set<String> = []
    private(set) var lastError = ""
    private(set) var downloadError = ""

    func load() -> Bool {
        let id = wanted
        if model != nil && loaded == id { return true }
        unload()
        guard let fresh = build(id) else { return false }
        model = fresh
        loaded = id
        return true
    }

    /// Gets ready while the user is still speaking. Cohere's first run after a pause is slow.
    func warm() -> Bool {
        guard load() else { return false }
        guard case .cohere(let cohere) = model else { return true }
        if (try? cohere.transcribe([Float](repeating: 0.01, count: 4800), language: "en")) != nil { return true }
        unload()
        return load()
    }

    /// Loads a model beside the current one, which stays in use until `adopt`.
    func prepare(_ id: String) -> Bool {
        next = build(id).map { (id, $0) }
        return next != nil
    }

    func adopt() {
        guard let ready = next else { return }
        next = nil
        unload()
        (wanted, loaded, model) = (ready.id, ready.id, ready.model)
    }

    private func build(_ id: String) -> Model? {
        var made: Model?
        let ok = run {
            let offer = Offer.all[id]
            switch offer?.kind {
            case .tiny(let language): made = .tiny(try TinyASR(model: offer!.place, language: language))
            case .cohere: made = .cohere(try Cohere(model: offer!.place))
            case .unified:
                let manager = UnifiedAsrManager()
                try await manager.loadModels(from: offer!.place)
                made = .unified(manager)
            case .parakeet, nil:
                let manager = AsrManager()
                try await manager.loadModels(try self.parakeet(id))
                made = .parakeet(manager)
            }
        }
        return ok ? made : nil
    }

    private func parakeet(_ id: String) throws -> AsrModels {
        if let offer = Offer.all[id], case .parakeet(let version) = offer.kind {
            return try AsrModels.loadLocal(from: offer.place, version: version)
        }
        let folder = URL(fileURLWithPath: id)
        for version in [AsrModelVersion.v3, .v2, .tdtCtc110m] {
            if let models = try? AsrModels.loadLocal(from: folder, version: version) { return models }
        }
        throw Problem("That folder doesn't hold a Parakeet Core ML model Vein can use.")
    }

    func transcribe(_ samples: [Float], words: [String]) -> String? {
        guard load(), let model else { return nil }
        var text: String?
        let ok = run {
            switch model {
            case .tiny(let tiny): text = try tiny.transcribe(samples, words: words)
            case .cohere(let cohere): text = try cohere.transcribe(samples, language: self.spoken == "en" ? "en" : nil)
            case .unified(let manager): text = try await manager.transcribe(samples)
            case .parakeet(let manager):
                await manager.setCustomVocabulary(words.map { CustomVocabularyTerm(text: $0) })
                var state = try TdtDecoderState(decoderLayers: await manager.decoderLayerCount)
                text = try await manager.transcribe(samples, decoderState: &state, language: self.spoken == "en" ? .english : nil).text
            }
        }
        if !ok { unload() }
        return ok ? text : nil
    }

    func unload() {
        guard let old = model else { return }
        model = nil
        switch old {
        case .parakeet(let manager): _ = run { await manager.cleanup() }
        case .unified(let manager): _ = run { await manager.cleanup() }
        case .cohere, .tiny: break
        }
    }

    func remove(_ id: String) -> Bool {
        do {
            try Offer.all[id]?.remove()
            stale.remove(id)
            return true
        } catch {
            downloadError = error.localizedDescription
            return false
        }
    }

    func download(_ id: String, done: @escaping @Sendable (Int32) -> Void) {
        start(done) {
            try await Offer.all[id]?.download()
            self.stale.remove(id)
        }
    }

    func checkForUpdates(done: @escaping @Sendable (Int32) -> Void) {
        start(done) {
            var found: Set<String> = []
            for (id, offer) in Offer.all where offer.installed {
                if try await offer.outdated() { found.insert(id) }
            }
            self.stale = found
        }
    }

    func stop() { job?.cancel() }

    private func start(_ done: @escaping @Sendable (Int32) -> Void, _ work: @escaping () async throws -> Void) {
        job = Task.detached(priority: .userInitiated) {
            do {
                try await work()
                done(1)
            } catch {
                self.downloadError = error.localizedDescription
                done(Task.isCancelled ? 2 : 0)
            }
        }
    }

    private func run(_ work: @escaping () async throws -> Void) -> Bool {
        let done = DispatchSemaphore(value: 0)
        var ok = true
        Task.detached(priority: .userInitiated) {
            do { try await work() } catch {
                self.lastError = error.localizedDescription
                ok = false
            }
            done.signal()
        }
        done.wait()
        return ok
    }
}
