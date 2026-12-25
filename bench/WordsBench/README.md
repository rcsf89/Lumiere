# WordsBench

Measures how accurately Parakeet writes the user's vocabulary (names of apps, people, and things) **with** and **without** their list, and whether the list introduces words nobody said. It does not open the microphone or play sound.

`Sources/WordsBench/FromTheApp` links to app files, so `check` and `cut` measure production code. The benchmark builds using only the command-line tools.

```sh
swift build -c release --package-path bench/WordsBench --scratch-path ~/.lumiere-build/words-bench
~/.lumiere-build/words-bench/release/words-bench voices --data <pasta>
~/.lumiere-build/words-bench/release/words-bench check --detail --data <pasta> --model <pasta parakeet-ultra-coreml>
```

| Command | Purpose |
|---|---|
| `voices` | Records sentences with `say` outside the repository |
| `check` | Runs app code with and without the list; measures per-word accuracy, incorrect substitutions, and cost |
| `cut <wav> --cut 5.2-6.4,…` | Does the same for segments of a real recording |
| `read` | Writes each segment resembling a word and its two probabilities to a file for threshold selection |
| `boost --bonus 1,2,3` | Evaluates the rejected alternative: adding points for the word during decoding |
| `pieces` | Shows how the model vocabulary represents each word |

`check` options: `--detail` shows every changed sentence, `--every 9` uses one in nine, `--once` decodes only once (less reliable timing), `--rotate` assigns one voice per sentence, `--texts` saves text without the list, and `--without` never passes the list, for memory comparison.

## Sentences

`frases.tsv` is tab-separated: word, sentence, and, if necessary, Brazilian pronunciation (for `say` only). A word without a sentence is on the list but never spoken. A sentence without a word must not change.

The 8 synthetic speakers use two voices (one Brazilian and one Portuguese) with different speeds, pitches, and noise. Check the voices installed on your Mac: `say` silently falls back to the default voice when the requested one is missing.
