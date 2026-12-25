# Local transcription with Parakeet

Code: `Sources/LumiereMac/Speech/Parakeet/`. Nothing downloads at startup, on a state query, or when creating a session: only `download()` accesses the network, after an explicit user action.

## Usage

```swift
let manager = ParakeetModelManager()
let estado = await manager.state      // .notDownloaded | .downloading | .ready | .error
try await manager.download()          // começa ou retoma; emite progresso
await manager.cancelDownload()        // conserva os bytes para retomar
try await manager.remove()
let provider = ParakeetSpeechToTextProvider(modelManager: manager)  // id "parakeet-local"
try await provider.warmUp()           // carrega os modelos; cancelável
```

- Models live under `~/Library/Application Support/Lumiere/Models/parakeet-ultra-coreml/`.
- Downloads use `Range` and `.partial`. Files with the wrong SHA-256 are rejected. Absolute manifest paths, paths containing `..`, and paths with symlinks are rejected before any write.
- `state` computes the SHA once per process, then compares only size, mtime, and inode. A change preserving all three goes unnoticed until the next full verification.
- TDT works in batches without partials: `finishInput()` transcribes the entire utterance and emits one final result. With no audio, it emits nothing.
- Models load on demand and unload after 60 s idle. CPU and Neural Engine are preferred, with all compute units as a fallback if loading fails.
- Canceling while loading returns control immediately. The in-flight `MLModel.load` finishes in the background and the next call reuses it without loading twice.

## Model and license

`FluidInference/parakeet-ultra-coreml`, pinned revision `5656a47892b4a1f6fa2d4234d1f08abc4900a23a`, derived from `moondream/parakeet-ultra` and `nvidia/parakeet-tdt-0.6b-v3`. CC-BY-4.0; 632,163,378 bytes. Parts of the pipeline adapt FluidAudio (Apache-2.0). See `NOTICE` for attributions.

## pt-BR measurements (Apple Silicon M1 Mac, 8 GB)

A small synthetic sample (nine short sentences and one 15 s recording, voices from `say`). Suitable for regression testing and comparing the same files, not for estimating real-world error. WER is measured in words, ignoring case and punctuation; “numbers” treats spelled-out numbers and digits as equivalent.

| Set | Parakeet Ultra: raw / numbers | Apple Speech: raw / numbers |
|---|---|---|
| Mean across 9 short sentences | 19.0% / 9.3% | 30.2% / 32.2% |
| 15 s recording | 3.0% / 3.0% | 9.1% / 9.1% |

With a warm model, the final result took 0.08 to 0.55 s for short sentences.

| Memory, Parakeet-only process | First final result | Peak footprint | Maximum RSS |
|---|---:|---:|---:|
| Cold load | ~19 to 20 s | ~705 MB | 747 to 852 MB |
| Warm load | 0.3 to 0.4 s | ~675 MB | ~745 MB |

With Apple Speech in the same process, the footprint reached 1.31 GB. On an 8 GB system, budget for up to about 1.3 GB. Unloading after idle reduces footprint by ~290 MB but RSS drops little.

## Personal words

The model does not receive a word list. `ParakeetWordFixer` checks afterward: where the model was uncertain and its output sounds like a listed word (`PersonalWords`), it computes the probability of producing that word over the same already-encoded segment. It replaces the output only if that probability is close to the original text's probability. If two listed words tie, neither is used.

Measurements with `bench/WordsBench`, a 50-word list, synthetic voices, and an 8 GB M1:

| Recordings | Correct words, without → with | Unspoken words inserted |
|---|---|---|
| 1,152 used to choose thresholds | 491 → 631 of 864 | 0 |
| 768 with another 24 words | 402 → 544 of 768 | 0 |
| 1,095 everyday requests, almost all without a listed word | 91 → 102 of 111 | 1 (“Lumierre”, the town, became “Lumiere”) |

Other approaches using the recordings in the first row:

| Approach | Correct | Invented |
|---|---|---|
| Text similarity only, 0.7 / 0.8 / 0.9 | 675 / 608 / 549 of 864 | 52 / 17 / 7 |
| Scoring during decoding, 1 / 2 / 3 (half the recordings) | 259 → 273 / 290 / 298 of 432 | 0, but changed 9 / 25 / 39 sentences without a listed word |

- **Tighter threshold:** preventing “Lumierre” from becoming “Lumiere” would reduce correct matches in the first row from 631 to 533. The two words sound the same.
- **Cost with 50 words:** average 2 ms per read, worst 15 ms at Mac load 5. At loads of 7 to 15, average 3 to 6 ms, up to 25% of reads over 10 ms, worst 74 ms. Model queries are capped (`mostCalls`).
- **First read with a list:** prepares the words once.
- **Memory:** about 1.5 MB extra.
- **Empty list:** none of this runs, and the text is unchanged from before.

## Speech engine recommendation

Nothing is preselected. `SpeechRecommendation` recommends:

| Situation | Recommendation |
|---|---|
| Apple Silicon with Neural Engine and 16 GB or more | Parakeet |
| Other Macs running macOS 26+ | Apple Speech |
| macOS earlier than 26, Apple Silicon, and 8 GB or more | Parakeet |
| Other cases | Cloud with the user's own key |

Parakeet is available only on Apple Silicon with a Neural Engine and at least 7.5 GiB, and can be selected only after the model is downloaded and verified.
