# Vein privacy policy

Last updated: 31 December 2026

Vein does not collect or share any personal information. There are no accounts, no ads and no tracking. What it keeps, it keeps on your Mac or iPhone. This page covers Vein for Mac and Vein for iPhone.

## Vein for Mac: what stays on your Mac

- Your voice. Speech is turned into text on your Mac. The last recording is kept on your Mac so you can retry it, and the next one replaces it.
- Your history, dictionary and settings.

None of this is sent to us or to anyone else.

## When Vein uses the internet

Only when you download a speech model or check for model updates. Those requests go to [Hugging Face](https://huggingface.co/privacy), which hosts the models. It sees what any website sees, such as your IP address, but never your voice or your text.

## Permissions

- Microphone: used only while you dictate.
- Pasting (optional): lets Vein press ⌘V for you. Vein puts your text on the clipboard, pastes it, and puts back what was there before. Without this permission Vein only copies the text and you paste it. With it, Vein also presses Play/Pause to stop music and videos while you speak, unless you turn that off in Settings.

When you start speaking, Vein checks which apps are playing sound or using the microphone, so that it can pause music, mute other sound and leave calls alone. It never hears that sound and keeps no record of it.

Vein notices the shortcut you chose (right ⌘ at first). If it is made of keys such as ⌘ or fn alone, Vein also checks, while you hold it, whether another key is pressed, so that shortcuts such as ⌘C don't start a dictation. While you choose a new shortcut in Settings, Vein reads the keys you press in its own window. It does not record what you type.

## Deleting your data

Delete Vein's folder. In Finder choose Go › Go to Folder and enter:

- App Store version: `~/Library/Containers/com.disolaterx.vein`
- Version downloaded from GitHub or built from this repository: `~/Library/Application Support/Vein`, and `~/Library/Application Support/FluidAudio` for downloaded models

## Vein for iPhone

The app and its keyboard never use the internet, and nothing you type or say leaves your iPhone.

- **Your voice** is recorded only while you dictate, held in memory, turned into text on the iPhone and then dropped. It is never saved.
- **What you type** is not recorded. To suggest and correct words, the keyboard keeps the words you add, words you use that it didn't know, the emoji you use, and averages of where your finger lands on each key. In password fields iOS shows its own keyboard instead. It also asks iOS for your names and text shortcuts so that it can spell them. Those are held in memory only.
- **Allow Full Access** is needed because iOS doesn't let a keyboard use the microphone without it. Typing works without it.
- **The clipboard** is read when you tap Paste on the keyboard, and once when you tap Allow pasting in the app so that iOS shows its setting. If you leave the text field before your words are written, Vein copies them instead, on this iPhone only and for 10 minutes.

"Erase learned words" in the app removes the words and the finger averages. Deleting the app removes the rest, though iOS may keep the writing style you chose.

## Contact

Open an issue at [github.com/disolaterX/vein/issues](https://github.com/disolaterX/vein/issues).
