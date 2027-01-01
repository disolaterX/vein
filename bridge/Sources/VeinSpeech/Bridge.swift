import Foundation

public typealias Id = UnsafePointer<CChar>
public typealias Done = @convention(c) (Int32) -> Void

private let engine = Engine.shared
private func offer(_ id: Id) -> Offer? { Offer.all[String(cString: id)] }

@_cdecl("vein_speech_select")
public func select(_ id: Id) { engine.wanted = String(cString: id) }

@_cdecl("vein_speech_language")
public func language(_ code: Id) { engine.spoken = String(cString: code) }

@_cdecl("vein_speech_load")
public func load() -> Int32 { engine.warm() ? 1 : 0 }

@_cdecl("vein_speech_prepare")
public func prepare(_ id: Id) -> Int32 { engine.prepare(String(cString: id)) ? 1 : 0 }

@_cdecl("vein_speech_adopt")
public func adopt() { engine.adopt() }

@_cdecl("vein_speech_unload")
public func unload() { engine.unload() }

@_cdecl("vein_speech_transcribe")
public func transcribe(_ pcm: UnsafePointer<Float>, _ count: Int, _ words: Id) -> UnsafeMutablePointer<CChar>? {
    let samples = Array(UnsafeBufferPointer(start: pcm, count: count))
    let terms = String(cString: words).split(separator: "\n").map(String.init)
    return engine.transcribe(samples, words: terms).flatMap { strdup($0) }
}

@_cdecl("vein_speech_error")
public func speechError() -> UnsafeMutablePointer<CChar>? { strdup(engine.lastError) }

@_cdecl("vein_speech_installed")
public func installed(_ id: Id) -> Int32 { offer(id)?.installed == true ? 1 : 0 }

@_cdecl("vein_speech_outdated")
public func outdated(_ id: Id) -> Int32 { engine.stale.contains(String(cString: id)) ? 1 : 0 }

@_cdecl("vein_speech_bytes")
public func bytes(_ id: Id) -> UInt64 { offer(id)?.bytes ?? 0 }

@_cdecl("vein_speech_remove")
public func remove(_ id: Id) -> Int32 { engine.remove(String(cString: id)) ? 1 : 0 }

@_cdecl("vein_speech_download")
public func download(_ id: Id, _ done: @escaping Done) { engine.download(String(cString: id)) { done($0) } }

@_cdecl("vein_speech_check")
public func check(_ done: @escaping Done) { engine.checkForUpdates { done($0) } }

@_cdecl("vein_speech_stop")
public func stop() { engine.stop() }

@_cdecl("vein_speech_download_error")
public func downloadError() -> UnsafeMutablePointer<CChar>? { strdup(engine.downloadError) }
