# Dormant Windows Whisper C++20 prompt compatibility

Baseline 456b7a7. The reviewed-but-disabled Whisper candidate assigned a
UTF-8 string literal directly to the C API's initial_prompt member.
The project uses C++20. The
[Whisper v1.7.6 reference header](https://github.com/ggml-org/whisper.cpp/blob/v1.7.6/include/whisper.h)
declares that member as a const char pointer; Microsoft's
[C++20 char8_t documentation](https://learn.microsoft.com/en-us/cpp/build/reference/zc-char8-t?view=msvc-170)
explains why a u8 literal no longer converts to it implicitly. This is
a real source-level build defect in the opt-in branch, not an observed
failure of the default refusal stub or a working recognizer.

Use a const-char view of the static UTF-8 literal at the C API boundary.
Its original Portuguese spelling and lifetime are unchanged. Keep
the C++20 standard, explicit Portuguese language code, no translation,
no automatic language detection and no cross-utterance context. The
Portuguese hint is not a dialect certification; the general Whisper
Portuguese language token does not distinguish Portugal from Brazil.
No engine enablement, model pin, package dependency, memory/residency
policy, model path handling or approval requirement changes.

## Verified without a decoder

- The exact baseline prompt assignment was extracted from 456b7a7 and
  tested with the reference member type in a minimal C++20 fixture.
  The installed clang++ syntax-only compiler returned exit 1 with the
  const-char versus char8_t incompatibility.
- The corrected assignment, extracted from the candidate and tested
  against the same minimal declaration, returned exit 0. Seventy
  compiler-evaluated code-unit assertions (including the NUL terminator)
  verified the original literal's UTF-8 bytes. This tests the boundary
  expression and spelling, not all of Whisper's ABI or inference.
- Six source checks in
  [lumiere-whisper-prompt-abi.Tests.ps1](../../scripts/tests/lumiere-whisper-prompt-abi.Tests.ps1)
  passed. The full default refusal-stub translation unit passed a
  clang-cl C++20 syntax-only check with the Windows SDK. No Whisper
  header, engine binary or weights were downloaded or loaded. The
  reviewed enabled translation unit was not compiled or linked against
  the actual upstream dependency.

For the other local candidate, the
[Sherpa v1.12.37 C API](https://github.com/k2-fsa/sherpa-onnx/blob/v1.12.37/sherpa-onnx/c-api/c-api.h)
has distinct model-family configurations: the offline transducer
configuration supplies encoder, decoder and joiner paths, whereas the
Whisper family has its own language field. A generic stream language
option is not evidence that the pinned
[NeMo transducer implementation](https://github.com/k2-fsa/sherpa-onnx/blob/v1.12.37/sherpa-onnx/csrc/offline-recognizer-transducer-nemo-impl.h)
honours it. Do not invent a PT-PT option or claim dialect verification.
The existing model pins, bounded utterance input, normalized float PCM,
local-only gates and separate approved static runtime remain unchanged.

## Remaining QA

After a separately reviewed and authorised static build supplies the
exact pinned dependencies, compile and link the enabled branch with
those real headers, then exercise the model approval/mismatch tests and
measure the first approved dummy Portuguese utterances with the selected
engine. Verify PT-PT command words, quiet and silent inputs, wrong
language/accent recordings, maximum-length utterance, cancellation,
model file/hash failures, and memory/latency on the approved isolated
Windows environment. No claim about word error rate, dialect quality,
runtime availability or download compatibility follows from this fix.
No application, VM, voice capture, credential or provider was used.
