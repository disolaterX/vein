import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Shows the shortcut, and learns a new one from the next keys pressed.
struct KeysButton: View {
    let name: String
    @State private var monitor: Any?
    @State private var held = 0
    @State private var spoiled = false
    @State private var picked = ""
    @State private var hint = ""

    var body: some View {
        HStack {
            if !hint.isEmpty { Text(hint).font(.callout) }
            Button(monitor == nil ? title : "Press the keys…") {
                if monitor == nil { listen() } else { stop(); tell("keys_keep") }
            }
            .buttonStyle(.glass)
            .accessibilityLabel("Change the shortcut, now \(name)")
        }
        .onDisappear(perform: cancel)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in cancel() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { _ in cancel() }
    }

    private var title: String { name.hasPrefix("fn") ? name : name.prefix(1).uppercased() + name.dropFirst() }

    private func listen() {
        tell("keys_off")
        held = 0
        picked = ""
        spoiled = !NSEvent.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift, .function])
        hint = "Esc cancels"
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .keyUp]) { event in
            switch event.type {
            case .keyDown: press(event)
            case .keyUp: finish()
            default: change(event)
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        hint = ""
    }

    private func cancel() {
        guard monitor != nil else { return }
        stop()
        tell("keys_keep")
    }

    private func change(_ event: NSEvent) {
        let now = Int(event.modifierFlags.rawValue) & Modifier.all.reduce(0) { $0 | $1.bit }
        held |= now
        guard now == 0 else { return }
        if !picked.isEmpty { finish(); return }
        if spoiled { spoiled = false; held = 0; return }
        guard held != 0 else { return }
        let names = Modifier.all.filter { held & $0.bit != 0 }.map(\.name)
        picked = "m:\(held) \(names.joined(separator: " + "))"
        finish()
    }

    /// Waits for the keys to come up, so that a key still held doesn't start a dictation.
    private func finish() {
        guard !picked.isEmpty else { return }
        stop()
        tell("keys", picked)
    }

    private func press(_ event: NSEvent) {
        guard picked.isEmpty else { return }
        let flags = event.modifierFlags, code = Int(event.keyCode)
        let used: [(NSEvent.ModifierFlags, Int, String)] = [
            (.control, controlKey, "⌃"), (.option, optionKey, "⌥"), (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘"),
        ].filter { flags.contains($0.0) }
        if code == kVK_Escape && used.isEmpty { cancel(); return }
        guard isFunctionKey(code) || !flags.isDisjoint(with: [.control, .option, .command]) else {
            hint = "Add ⌘, ⌥ or ⌃"
            spoiled = held != 0
            return
        }
        if code == kVK_ANSI_V && used.map(\.1) == [cmdKey] {
            hint = "⌘V is for pasting"
            spoiled = true
            return
        }
        picked = "k:\(code):\(used.reduce(0) { $0 | $1.1 }) \(used.map(\.2).joined())\(keyName(event))"
    }
}

/// A key that can be a shortcut on its own. The bits match `MODIFIERS` in `host.m`.
private struct Modifier {
    let bit: Int, name: String
    static let all = [
        Modifier(bit: 0x800000, name: "fn"), Modifier(bit: 0x1, name: "left ⌃"), Modifier(bit: 0x2000, name: "right ⌃"),
        Modifier(bit: 0x20, name: "left ⌥"), Modifier(bit: 0x40, name: "right ⌥"), Modifier(bit: 0x2, name: "left ⇧"),
        Modifier(bit: 0x4, name: "right ⇧"), Modifier(bit: 0x8, name: "left ⌘"), Modifier(bit: 0x10, name: "right ⌘"),
    ]
}

private let functionKeys = [
    kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
    kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
]

private func isFunctionKey(_ code: Int) -> Bool { functionKeys.contains(code) }

private func keyName(_ event: NSEvent) -> String {
    let code = Int(event.keyCode)
    if let n = functionKeys.firstIndex(of: code) { return "F\(n + 1)" }
    let named = [
        kVK_Space: "Space", kVK_Return: "Return", kVK_ANSI_KeypadEnter: "Enter", kVK_Tab: "Tab", kVK_Delete: "Delete", kVK_ForwardDelete: "Forward Delete", kVK_Escape: "Esc",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "Home", kVK_End: "End", kVK_PageUp: "Page Up", kVK_PageDown: "Page Down",
    ]
    if let name = named[code] { return name }
    let typed = event.characters(byApplyingModifiers: [])?.uppercased() ?? ""
    let shown = typed.unicodeScalars.contains { $0.properties.generalCategory != .control && $0.properties.generalCategory != .privateUse }
    return shown ? typed : "key \(code)"
}
