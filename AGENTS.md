# Vein

Dictation for macOS: press the shortcut (right Command at first), speak, and the text is pasted where you are typing. Hold to talk, or tap to start and tap again to stop. Esc cancels.

- `app/*.blood`: the app, in Blood 0.0.27. It owns all state and decisions. `main.blood` holds the state and the main loop, `clean.blood` the text cleanup, `store.blood` the files, `look.blood` the saved settings, `models.blood` the speech models and their ratings, `pill.blood` the recording pill (a Blood window using Blood's own glass), and `screen.blood` what the main window shows.
- `app/native/host.m`: what Blood has no library for: shortcut, microphone, paste, menu bar. It loads `bridge/` at run time.
- `bridge/`: Swift library. It downloads, updates, deletes and runs the speech models, using FluidAudio for the Parakeet family, transcribe.cpp for Cohere's and TinyASR for Telegram's. `Window.swift` draws the History and Settings window with macOS controls, because Blood has no native or glass buttons.
- The window holds no state of its own: after every change Blood sends it `Screen` as JSON (`vein_window`), and its buttons send back "name value" (`EV_ACTION`, `on_action`). Fields in `screen.blood` and `Window.swift` must match, and so must model ids in `models.blood` and `Models.swift`.
- `sounds/`: the start, stop and error sounds, made by `sounds/make.py`.
- `docs/`: the website, https://disolaterx.github.io/vein/, plain HTML, CSS and JavaScript. GitHub Pages serves it from `main`. Its accent scores are a copy of `accents()` in `models.blood`. Its download button needs a `Vein.zip` in every GitHub release.
- `tools/accents.md`: how the accent scores in `models.blood` were measured.
- `tools/import-voiceink.py`: one-time copy of history and dictionary from VoiceInk. It refuses to run once Vein has data.

## Build

`./build.sh` builds `build/Vein.app`. `./build.sh install` also replaces `/Applications/Vein.app` and opens it.

- The compiler is `vendor/toolchain/blood` (not on `PATH`, not in git). Its guide: `vendor/toolchain/blood guide list`.
- Run `blood check`, `blood lint` and `blood pkg` inside `app/`.
- `vendor/tinyasr/libtinyasr.a` is not in git. To rebuild it: check out `dkaraush/tinyasr` at `c2e03f26442ab2e4b9e14c3919a85eede2f86d84`, run `MACOSX_DEPLOYMENT_TARGET=15.0 cargo build --release --features c-api`, then copy `target/release/libtinyasr.a` and `LICENSE` there, and `include/tinyasr.h` to `bridge/Sources/CTinyASR/include/`.
- `VEIN_IDENTITY` in `local.env` (not in git) is the signing identity; without it the build is signed ad hoc. Sign with the same identity every time: macOS ties the microphone and paste permissions to it.

## Data

`~/Library/Application Support/Vein`: `history.jsonl` (append only), `dictionary.txt` (read at the start of every dictation), `last-recording.f32` (only the latest recording, for Retry), `settings.json` (missing or damaged means defaults).

Parakeet models are in `~/Library/Application Support/FluidAudio/Models`; Parakeet Unified, Cohere's and TinyASR's are in `Vein/Models`. `parakeet-ultra` is the default and is shared with VoiceInk. If the chosen model is missing, Vein opens Settings and asks for a download.

macOS prepares each new model once per app, which can take a minute. `prepare` in `Engine.swift` does that beside the current model, so dictation keeps working.

## Keys and paste

The shortcut needs no permission: `watch_keys` in `host.m` hears modifier keys only, a combination such as ⌥Space is a hotkey, and so is Esc while recording. The picker in `Keys.swift` reads keys in its own window. Don't add an event tap or the Accessibility API; the App Store sandbox refuses both.

Pasting needs event posting access. Without it Vein copies the text. On macOS 27.3 that is System & App Protection Override with "Override System Protections".

## App Store build

`./store.sh VERSION BUILD` makes the signed, sandboxed package in `build/store` from a committed tree. It needs `vendor/vein.provisionprofile` and `VEIN_INSTALLER_KEYCHAIN` in `local.env`.

## Licence

VoiceInk is GPL-3.0. Vein was written without its code; keep it that way.
