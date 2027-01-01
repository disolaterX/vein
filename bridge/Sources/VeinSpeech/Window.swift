import AppKit
import SwiftUI

/// What the Vein window shows. The Blood app sends it whole after every change.
struct Screen: Decodable, Equatable {
    struct Settings: Decodable, Equatable { var look, colour, pill, size, model, folder, language, accent, keys, keys_name, trigger: String; var quiet: Bool }
    struct Choice: Decodable, Equatable, Identifiable { let id, label: String }
    struct Colour: Decodable, Equatable, Identifiable { let id: String; let rgb: Int }
    struct Model: Decodable, Equatable, Identifiable {
        let id, name, note, state: String
        let mb, percent, accuracy, speed, right, ms: Int
        let knows, best, fastest, update: Bool
    }
    struct Said: Decodable, Equatable, Identifiable { let id: Int; let text, when: String }

    var page: String
    var settings: Settings
    let triggers, looks, pills, sizes, languages, accents: [Choice]
    let how_to, keys_error: String
    let colours: [Colour]
    let models: [Model]
    let busy, loading, checking: Bool
    let updates, problem: String
    let can_paste, can_hear, mic_refused: Bool
    let today, week, all: Int
    let said: [Said]

    var offers_paste: Bool { can_hear && !can_paste && page == "settings" && all > 0 }
    var rgb: Int { colours.first { $0.id == settings.colour }?.rgb ?? 0 }
}

/// Quieter than the main text, but still easy to read on glass.
private let soft = Color.primary.opacity(0.72)

extension EnvironmentValues { @Entry var theme = Color.accentColor }

/// The same colour, bright enough to read on dark glass.
private func tone(_ rgb: Int, _ scheme: ColorScheme) -> Color {
    let colour = Color(rgb: rgb)
    return scheme == .dark ? colour.mix(with: .white, by: 0.32) : colour
}

/// The desktop through dark or light glass, with a glow of the chosen colour from the top.
struct Backdrop: View {
    let rgb: Int
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            Behind()
            (scheme == .dark ? Color.black.opacity(0.45) : Color.white.opacity(0.35))
            RadialGradient(
                colors: [Color(rgb: rgb).opacity(scheme == .dark ? 0.38 : 0.20), .clear],
                center: UnitPoint(x: 0.15, y: 0), startRadius: 0, endRadius: 620)
        }
        .ignoresSafeArea()
    }
}

/// The lighter glass behind settings rows.
struct Card: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View { scheme == .dark ? Color.white.opacity(0.07) : Color.white.opacity(0.6) }
}

@MainActor @Observable final class WindowModel { var screen: Screen? }

@MainActor final class MainWindow: NSObject, NSWindowDelegate {
    static let shared = MainWindow()
    private let model = WindowModel()
    private var window: NSWindow?

    func show(_ screen: Screen, front: Bool) {
        if model.screen != screen { model.screen = screen }
        if window == nil && front {
            let host = NSHostingController(rootView: WindowView(model: model))
            host.sceneBridgingOptions = [.toolbars, .title]
            let new = NSWindow(contentViewController: host)
            new.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            new.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            new.isReleasedWhenClosed = false
            new.delegate = self
            new.title = "Vein"
            new.titlebarAppearsTransparent = true
            new.setContentSize(NSSize(width: 600, height: 680))
            new.contentMinSize = NSSize(width: 520, height: 420)
            new.center()
            window = new
        }
        window?.appearance = appearance(screen.settings.look)
        guard front else { return }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ note: Notification) {
        window = nil
        tell("close")
    }
}

struct WindowView: View {
    @Bindable var model: WindowModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let screen = model.screen {
            NavigationStack {
                page(screen)
                    .safeAreaInset(edge: .top) { if screen.offers_paste || !screen.can_hear { SetupView(screen: screen) } }
                    .navigationTitle("Vein")
                    .toolbar { tabs(screen) }
            }
            .environment(\.theme, tone(screen.rgb, scheme))
            .environment(\.appearsActive, true)
            .background(Backdrop(rgb: screen.rgb))
            .frame(minWidth: 520, minHeight: 420)
        }
    }

    @ViewBuilder private func page(_ screen: Screen) -> some View {
        if screen.page == "settings" { SettingsView(screen: screen) } else { HistoryView(screen: screen) }
    }

    private func tabs(_ screen: Screen) -> some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker("Page", selection: Binding(get: { screen.page }, set: { tell("page", $0) })) {
                Text("History").tag("history")
                Text("Settings").tag("settings")
            }
            .pickerStyle(.segmented)
            .environment(\.appearsActive, true)
        }
    }
}

/// Lets the desktop show through the window.
struct Behind: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.state = .active
        view.blendingMode = .behindWindow
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

struct SetupView: View {
    let screen: Screen

    var body: some View {
        if !screen.can_hear {
            card("Let Vein use the microphone") {
                Text(screen.mic_refused
                    ? "Vein is off in System Settings. Turn it on under Privacy & Security, Microphone."
                    : "Vein listens only while you dictate. Your voice stays on this Mac.")
                action(screen.mic_refused ? "Open System Settings" : "Continue", "mic")
            }
        } else {
            card("Optional: let Vein paste for you") {
                Text("Without this, Vein copies your words and you press ⌘V. That works too.")
                if #available(macOS 27.3, *) {
                    Text("1.  Click Open System Settings, then the small + button under the app list.")
                    Text("2.  Choose Vein in Applications.")
                    Text("3.  Pick “Override System Protections” and allow it. “Choose Apps” won't work.")
                } else {
                    Text("Click Open System Settings and turn on Vein in the list.")
                }
                action("Open System Settings", "access")
            }
        }
    }

    private func card(_ title: String, @ViewBuilder _ rest: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.headline)
            rest()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .padding(.horizontal, screen.page == "settings" ? 20 : 16)
    }

    private func action(_ title: String, _ name: String) -> some View {
        Button { tell(name) } label: { Text(title).foregroundStyle(Color.white) }
            .buttonStyle(.glassProminent).buttonBorderShape(.capsule).tint(Color(rgb: screen.rgb)).padding(.top, 5)
    }
}

struct HistoryView: View {
    let screen: Screen
    @State private var query = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                total(screen.today, "words today")
                total(screen.week, "words in 7 days")
                total(screen.all, "words in all")
            }
            .padding(.horizontal, 16).padding(.top, 10)
            List {
                if screen.said.isEmpty {
                    Text(query.isEmpty ? screen.how_to : "Nothing matches.")
                        .foregroundStyle(soft).listRowSeparator(.hidden)
                }
                ForEach(screen.said) { SaidView(said: $0) }
            }
            .scrollContentBackground(.hidden)
        }
        .searchable(text: $query, prompt: "Search")
        .onChange(of: query) { tell("search", query) }
        .onDisappear { tell("search") }
    }

    private func total(_ count: Int, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(count, format: .number).font(.title2.weight(.semibold))
            Text(label).font(.callout).foregroundStyle(soft)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }
}

/// One dictation. Only the row under the pointer draws glass: two hundred live glass buttons make scrolling stutter.
struct SaidView: View {
    let said: Screen.Said
    @State private var hovered = false
    @State private var copied = false

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(said.text).lineLimit(20)
                Text(said.when).font(.caption).foregroundStyle(soft)
            }
            Spacer()
            if hovered || copied {
                Button("Copy", systemImage: copied ? "checkmark" : "doc.on.doc", action: copy)
                    .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
            }
        }
        .padding(.vertical, 5)
        .contentShape(.rect)
        .onHover { hovered = $0 }
        .onTapGesture(perform: copy)
        .accessibilityAction(named: "Copy", copy)
    }

    private func copy() {
        tell("copy", "\(said.id)")
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            copied = false
        }
    }
}

struct SettingsView: View {
    let screen: Screen
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Form {
            Section {
                LabeledContent("Keys") { KeysButton(name: screen.settings.keys_name) }
                choice("Start by", "trigger", screen.settings.trigger, screen.triggers)
                Toggle(isOn: Binding(get: { screen.settings.quiet }, set: { tell("quiet", $0 ? "on" : "off") })) {
                    Text("Mute other sound while I speak")
                    Text("Music, videos and calls keep running silently. People in a call still hear you.").foregroundStyle(soft)
                }
                .tint(theme)
                if !screen.keys_error.isEmpty { Label(screen.keys_error, systemImage: "exclamationmark.triangle") }
            } header: {
                Text("Shortcut")
            } footer: {
                Text(screen.how_to + (screen.settings.keys_name.contains("fn")
                    ? " If fn also opens something else, set “Press 🌐 key to” to Do Nothing in Keyboard settings." : "")).foregroundStyle(soft)
            }
            .listRowBackground(Card())
            Section {
                choice("Appearance", "look", screen.settings.look, screen.looks, filled: true).pickerStyle(.segmented)
                LabeledContent("Colour") {
                    HStack(spacing: 10) { ForEach(screen.colours) { swatch($0) } }
                }
                choice("Recording pill", "pill", screen.settings.pill, screen.pills, filled: true).pickerStyle(.segmented)
                choice("Pill size", "size", screen.settings.size, screen.sizes, filled: true).pickerStyle(.segmented)
            } header: {
                Text("Look")
            }
            .listRowBackground(Card())
            Section {
                choice("I dictate in", "language", screen.settings.language, screen.languages)
                if screen.settings.language == "en" { choice("My accent", "accent", screen.settings.accent, screen.accents) }
                if screen.loading {
                    Text("Getting the model ready. The first time can take a minute or more.").foregroundStyle(soft)
                }
                if !screen.problem.isEmpty { Label(screen.problem, systemImage: "exclamationmark.triangle") }
                ForEach(screen.models) { ModelView(model: $0, busy: screen.busy) }
                own
            } header: {
                HStack {
                    Text("Speech model")
                    Spacer()
                    if screen.checking { ProgressView().controlSize(.small) }
                    Text(screen.updates).font(.callout).foregroundStyle(soft)
                    Button("Check for model updates") { tell("check") }.buttonStyle(.glass).disabled(screen.busy)
                }
            } footer: {
                Text("Models run on this Mac. Your voice is never uploaded. All are free and come from Hugging Face. Cohere and TinyASR are under Apache 2.0, Parakeet Unified under the NVIDIA Open Model License, the rest under CC BY 4.0.")
                    .foregroundStyle(soft)
            }
            .listRowBackground(Card())
            Section {
                Link("Privacy Policy", destination: URL(string: "https://github.com/disolaterX/vein/blob/main/PRIVACY.md")!)
                Link("Help", destination: URL(string: "https://github.com/disolaterX/vein/blob/main/SUPPORT.md")!)
            }
            .tint(theme)
            .listRowBackground(Card())
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.02)], startPoint: .top, endPoint: .bottom))
        .buttonBorderShape(.capsule)
    }

    private func choice(_ title: String, _ name: String, _ chosen: String, _ all: [Screen.Choice], filled: Bool = false) -> some View {
        Picker(title, selection: Binding(get: { chosen }, set: { tell(name, $0) })) {
            ForEach(all) { Text($0.label).tag($0.id) }
        }
        .tint(filled ? Color(rgb: screen.rgb) : theme)
    }

    private func swatch(_ colour: Screen.Colour) -> some View {
        Button { tell("colour", colour.id) } label: {
            Circle().fill(tone(colour.rgb, scheme)).frame(width: 18, height: 18)
                .padding(3)
                .overlay { if colour.id == screen.settings.colour { Circle().strokeBorder(.primary, lineWidth: 2) } }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(colour.id.capitalized)
    }

    private var own: some View {
        LabeledContent {
            HStack {
                if screen.settings.model == "own" {
                    Text(screen.loading ? "Loading…" : "In use").foregroundStyle(soft)
                } else if !screen.settings.folder.isEmpty {
                    Button("Use") { tell("use", "own") }.buttonStyle(.glass).disabled(screen.busy)
                }
                Button("Choose folder…") { tell("folder") }.buttonStyle(.glass).disabled(screen.busy)
            }
        } label: {
            Text("Your own model")
            Text(screen.settings.folder.isEmpty ? "A folder with a Parakeet model in Core ML format." : screen.settings.folder)
                .foregroundStyle(soft)
        }
    }
}

struct ModelView: View {
    let model: Screen.Model
    let busy: Bool
    @Environment(\.theme) private var theme
    @State private var asking = false

    var body: some View {
        LabeledContent {
            HStack {
                switch model.state {
                case "downloading":
                    if model.percent > 0 && model.percent < 97 {
                        ProgressView(value: Double(model.percent), total: 100).frame(width: 90).tint(theme)
                    } else {
                        ProgressView().controlSize(.small)
                        Text(model.percent == 0 ? "Downloading…" : "Preparing…").foregroundStyle(soft)
                    }
                    Button("Cancel") { tell("stop") }.buttonStyle(.glass)
                case "missing":
                    Button("Download \(model.mb) MB") { tell("download", model.id) }.buttonStyle(.glass).disabled(busy)
                default:
                    if model.update { Button("Update") { tell("download", model.id) }.buttonStyle(.glass).disabled(busy) }
                    if model.state == "ready" {
                        Button("Delete", systemImage: "trash") { asking = true }
                            .labelStyle(.iconOnly).buttonStyle(.glass).disabled(busy)
                        Button("Use") { tell("use", model.id) }.buttonStyle(.glass).disabled(busy)
                    } else {
                        Text(model.state == "loading" ? "Loading…" : "In use").foregroundStyle(soft)
                    }
                }
            }
        } label: {
            HStack {
                Text(model.name).fontWeight(.medium)
                if model.best { badge("Best match") }
                if model.fastest { badge("Fastest") }
            }
            Text(model.note).foregroundStyle(soft)
            if model.knows {
                HStack(spacing: 14) {
                    meter("Accuracy", model.accuracy).help("About \(model.right) of 100 words right in casual talk")
                    meter("Speed", model.speed).help("About \(model.ms) thousandths of a second for an average dictation")
                }
                .padding(.top, 2)
            } else {
                Text("Not rated for this language.").foregroundStyle(soft)
            }
        }
        .confirmationDialog("Delete \(model.name)?", isPresented: $asking) {
            Button("Delete \(model.mb) MB", role: .destructive) { tell("delete", model.id) }
        } message: {
            Text("You can download it again later.")
        }
    }

    private func badge(_ text: String) -> some View {
        Text(text).font(.caption.weight(.medium))
            .padding(.horizontal, 7).padding(.vertical, 2).background(theme.opacity(0.25), in: .capsule)
    }

    private func meter(_ title: String, _ steps: Int) -> some View {
        HStack(spacing: 5) {
            Text(title).foregroundStyle(soft)
            HStack(spacing: 2) {
                ForEach(0..<5, id: \.self) { Capsule().fill($0 < steps ? AnyShapeStyle(theme) : AnyShapeStyle(.quaternary)).frame(width: 12, height: 4) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) \(steps) of 5")
    }
}
