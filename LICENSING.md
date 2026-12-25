# Lumière licensing

This repository contains material under more than one license. The MIT License applies only to Lumière's new/original code; it does not replace Versailles' Apache License 2.0 or third-party licenses.

## MIT: new Lumière code

Unless expressly stated otherwise in a file or separate agreement, the [MIT License](LICENSE-MIT) covers the original additions and modifications created by or for Rui Ferreira for Lumière, only to the extent of the rights held in those contributions and their original/separable portions. Examples include, in their original portions:

- new security, privacy, window-scoping, and confirmation code;
- new PT-PT voice, Azure Speech, and local model/provider integrations;
- original Lumière texts and documentation;
- new tests written for new Lumière behavior;
- Lumière's original visual identity and assets;
- original modifications introduced into inherited files, without changing the license of the inherited material present in those files.

The date or author of a commit does not, by itself, determine the license. The origin of the material is what matters: source code copied or adapted from upstream remains upstream material even when integrated into a later Lumière commit.

## Apache-2.0: Versailles and the inherited base

The following remain subject to the [Apache License 2.0](LICENSE), with attribution in [NOTICE](NOTICE):

- the original Versailles (`graseeel/Versailles`);
- the Windows adaptation in PR #406 (`danjour/Versailles:feat/windows-port`), whose base recorded in this project is `8bd9566f19f9fcd37a89172a530d1c38cf81b608`;
- any Versailles Mac or Windows code selectively integrated after that base, including upstream integrations on December 24–25, 2026;
- inherited files, structures, texts, and resources, even when renamed, reformatted, or translated, to the extent that they derive from upstream material.

## Third parties

Third-party material always retains the license of its respective rights holder. This includes, among others, FluidAudio/Parakeet, referenced models and weights, sherpa-onnx, ONNX Runtime, and any future third-party code, asset, or dependency. Known attributions are in [NOTICE](NOTICE). The reference to Sotto does not transfer code or rights from that project to Lumière.

## Mixed files

Many files contain both inherited code and new modifications. In these cases:

1. the inherited or upstream-adapted portion remains Apache-2.0;
2. only the original Lumière modification is MIT-licensed;
3. redistributing the file or a derivative work requires compliance with both licenses, including preserving `LICENSE`, `NOTICE`, and copyright notices, and marking modifications when Apache-2.0 requires it;
4. renaming, moving, reformatting, or translating an inherited file does not, by itself, turn it into an MIT-licensed file.

For new and entirely original Lumière files, the following header is recommended:

```text
Copyright (c) 2026 Rui Ferreira
SPDX-License-Identifier: MIT
```

That header must not be added, without qualification, to a mixed file or a file derived from upstream.

## Future contributions and trademarks

Unless expressly stated otherwise or agreed separately, original contributions submitted to Lumière are MIT-licensed; material copied or adapted from third parties must identify its origin and retain its original license. Neither of these licenses grants rights to names, trademarks, or logos belonging to Rui Ferreira, Versailles, or third parties, beyond the use permitted by the applicable license to describe the origin of the software.

If the origin of any excerpt is uncertain, it should be treated as upstream/third-party material until its provenance is established.
