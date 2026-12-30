import AppKit
import SwiftUI

typealias Say = @convention(c) (UnsafePointer<CChar>) -> Void

/// Sends one choice back to the Blood app, as "name value".
@MainActor var say: Say = { _ in }
@MainActor func tell(_ name: String, _ value: String = "") { say("\(name) \(value)") }

extension Color {
    init(rgb: Int) {
        self.init(red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

func appearance(_ look: String) -> NSAppearance? {
    look == "system" ? nil : NSAppearance(named: look == "dark" ? .darkAqua : .aqua)
}

func decode<T: Decodable>(_ type: T.Type, _ json: Id) -> T? {
    try? JSONDecoder().decode(type, from: Data(String(cString: json).utf8))
}

@_cdecl("vein_ui_start")
public func uiStart(_ callback: @escaping @convention(c) (UnsafePointer<CChar>) -> Void) {
    DispatchQueue.main.async { say = callback }
}

@_cdecl("vein_ui_window")
public func uiWindow(_ json: Id, _ front: Bool) {
    guard let screen = decode(Screen.self, json) else { return }
    DispatchQueue.main.async { MainWindow.shared.show(screen, front: front) }
}
