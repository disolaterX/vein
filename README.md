<div align="center">
<img src="docs/icon.png" width="128" alt="Vein icon">

# Vein

**Press right ⌘, speak, and the text appears where you're typing.**

Private dictation for the Mac. Speech is turned into text on your Mac and never uploaded.

**[See it in action](https://disolaterx.github.io/vein/)** · [Download](https://github.com/disolaterX/vein/releases/latest/download/Vein.zip)
</div>

<p align="center"><a href="https://disolaterx.github.io/vein/#film"><img src="docs/site/film.webp" width="848" alt="A black keyboard whose keys rise on red light, with the words: Then talk."><br>Watch the film (30 seconds)</a></p>

<p align="center"><img src="docs/settings.png" width="420" alt="Settings in dark mode"> <img src="docs/history.png" width="420" alt="History in dark mode"></p>

## Download

**[Download Vein](https://github.com/disolaterX/vein/releases/latest)**, open the zip and drag Vein to Applications. It is signed and checked by Apple. You need a Mac with Apple silicon and macOS 26 or later.

On first start Vein asks for the microphone, and you download a speech model in Settings (38 MB to 1.4 GB). It copies what you said, so you can press ⌘V. Give it the optional paste permission and it pastes by itself; Vein shows the steps.

## What it does

- **Hold right ⌘ to talk**, or tap once to start and once to stop. Esc cancels.
- **Or choose your own shortcut**: one key such as fn, several such as right ⌘ + right ⌥, or a combination such as ⌥Space. Hold, tap, double tap, or tap and then hold.
- **Other sound is muted while you speak**, if your speakers or headphones allow it. Music, videos and calls keep running silently. People in a call still hear you. You can turn this off.
- **A small glass pill** shows that it's listening. Pick its size and colour.
- **Eleven open speech models** to choose from, with accuracy and speed ratings for your language and accent. Download, update or delete them in Settings, or use your own Parakeet model.
- **Recordings and videos** become text too: choose "Transcribe a file" in the menu bar. Up to 2 hours each.
- **History** of everything you dictated, with search. It stays on your Mac.
- **A dictionary** for names and words it gets wrong.

## Which model?

Words right out of 100, measured on casual conversation from the public [EdAcc](https://huggingface.co/datasets/edinburghcstr/edacc) recordings. Clear dictation should do better.

| Model | Size | All accents | Indian English |
| --- | --- | --- | --- |
| Cohere Transcribe 2 | 1.4 GB | 91 | 91 |
| Cohere Transcribe 2 Nano | 335 MB | 90 | 90 |
| Parakeet Ultra (default, an improved Parakeet v3) | 632 MB | 89 | 90 |
| Phonon 2.5 | 358 MB | 88 | 88 |
| Parakeet v2 | 465 MB | 88 | 89 |
| Parakeet Unified | 614 MB | 87 | 89 |
| Parakeet Redux | 220 MB | 86 | 86 |
| Parakeet 110M | 228 MB | 85 | 86 |
| Bark 3.0 Clean | 448 MB | 82 | 81 |
| TinyASR | 38 MB | 78 | 78 |
| TinyASR Hindi | 38 MB | for Hindi | for Hindi |

How this was measured, for 19 accents, and its limits: [tools/accents.md](tools/accents.md).

## Build it yourself

1. Install Xcode and [Blood](https://github.com/anomalyco/blood) 0.0.27, and put the toolchain folder at `vendor/toolchain`, so that `vendor/toolchain/blood` exists.
2. Build [TinyASR](https://github.com/dkaraush/tinyasr) with Rust:

   ```sh
   git clone https://github.com/dkaraush/tinyasr && cd tinyasr
   git checkout c2e03f26442ab2e4b9e14c3919a85eede2f86d84
   MACOSX_DEPLOYMENT_TARGET=15.0 cargo build --release --features c-api
   ```

   Copy `target/release/libtinyasr.a` and `LICENSE` into `vendor/tinyasr/`.
3. Optional: put `VEIN_IDENTITY="<your signing identity>"` in `local.env`. Without it macOS asks for the permissions again after every build.
4. Run `./build.sh install`.

## How it's made

The app is written in [Blood](https://github.com/anomalyco/blood): state, decisions, text cleanup and the recording pill. A small Swift library runs the speech models and draws the window with macOS controls. See [AGENTS.md](AGENTS.md).

## Credits

- [FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache 2.0) runs the Parakeet models.
- [transcribe.cpp](https://github.com/handy-computer/transcribe.cpp) (MIT) runs the Cohere models.
- [TinyASR](https://github.com/dkaraush/tinyasr) by Telegram (Apache 2.0). `bridge/Sources/CTinyASR/include/tinyasr.h` comes from it.
- Models are downloaded from Hugging Face under their own licences: CC BY 4.0, Apache 2.0 for Cohere Transcribe and TinyASR, and the [NVIDIA Open Model License](https://www.nvidia.com/en-us/agreements/enterprise-software/nvidia-open-model-license/) for Parakeet Unified.

## Licence

[MIT](LICENSE)
