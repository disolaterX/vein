# Accent scores

`accents()` in `app/models.blood` holds, for each accent, how many words in 1,000 each English model got right. Measured on 30 December 2026 with FluidAudio 0.18.8 and TinyASR `c2e03f2`. Parakeet Unified and both Cohere models were added on 1 January 2027, with transcribe.cpp 0.6.0 (Q4_K_M files) and the same 4,453 clips; Parakeet Ultra was run again and scored the same in every accent.

## How

1. Recordings: [EdAcc](https://huggingface.co/datasets/edinburghcstr/edacc) (CC BY-SA), video-call conversations between friends, each speaker labelled with an accent. Both the `validation` and `test` files.
2. Clips: 6 to 60 words, 2 to 25 seconds, no noise or overlap tags in the text, at most 40 random clips per speaker in each file (Python's `random.seed(7)`, files in name order, one shuffle per speaker), converted to 16 kHz mono.
3. Every clip goes through `vein_speech_transcribe` with no dictionary words.
4. Both texts pass through Whisper's English normaliser. Fillers (uh, um, mm…) and repeated words are dropped.
5. Score: 1,000 minus wrong, missing and extra words per 1,000 spoken.

Accents with fewer than two speakers or 60 clips are left out.

## Limits

- Two to sixteen speakers per accent, so gaps of a few words in 1,000 mean nothing.
- Casual talk with false starts is harder than dictation. Expect better results in real use, and trust the order more than the number.
- Bark 3.0 Clean drops false starts on purpose, and that counts against it here.
- TinyASR hears nothing in some short clips: 90 of 4,453 came back blank, and 637 with the Hindi model.

## Other languages

Published word error rates on FLEURS, not measured here.

- Hindi: TinyASR's README, 10.4 %.
- Other European: averages over 24 languages from FluidAudio's docs, Ultra 11.67 % and Redux 13.06 %. Phonon 2.5 has no such average. Its 87 of 100 is an estimate from the seven languages FluidAudio lists.
- Cohere knows 14 languages, 8 of them European, but not the other 16 in that average, so it has no score for Other European.

## Speed

`ms` in `models()` is the median time for 40 everyday dictations (about 20 words each) on a Mac with an Apple M5. TinyASR was timed later on a busier Mac, so its times are scaled by how much slower Ultra was then (67 instead of 46 ms). Parakeet Unified and Cohere were timed on 40 EdAcc clips of about 20 words and scaled the same way (88 instead of 46 ms).
