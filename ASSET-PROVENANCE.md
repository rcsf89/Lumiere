# Asset provenance

This document records how project assets should be attributed and how new assets must be documented. It does not transfer rights in third-party material.

## AI-created Lumière material

The maintainer states that Lumière was created with AI assistance. Original Lumière code, documentation, tests, identity material, and visual assets should be treated as AI-generated or AI-assisted unless a file or accompanying record documents a different origin.

AI generation does not by itself establish copyright ownership, originality, or freedom from third-party rights. AI-generated or AI-assisted material can still reproduce protected expression, trademarks, personal likenesses, or other restricted material. Contributors must review assets before submission and must not present AI output as independently verified original work.

## Inherited and third-party assets

Lumière is derived from Versailles and includes or references third-party material. Inherited Versailles assets and other third-party assets are not covered by the maintainer's statement about AI-created Lumière material. They retain their original provenance, copyright, license, and notice requirements.

Known third-party attributions are recorded in [NOTICE](NOTICE), and the licensing boundary is defined in [LICENSING.md](LICENSING.md). Model weights are not distributed in this repository unless a future change expressly documents otherwise with source and license information.

Some existing asset origins, including aspects of icons, cursors, fixtures, and benchmark data, are not fully documented in the repository. Until provenance is recorded, treat uncertain material as inherited or third-party, preserve existing notices, and do not reuse it outside the terms that clearly apply.

## Requirements for new assets

Every new or replacement asset must include, in the pull request and where practical beside the asset:

- what the asset is and where it came from;
- whether it was AI-generated, AI-assisted, manually created, copied, or adapted;
- the tool or source used, when known;
- the license or permission relied on;
- any required attribution or notice;
- confirmation that it contains no secrets, private data, or unlicensed personal likeness;
- a check for confusing similarity to existing logos, trademarks, icons, or artwork.

Do not add assets copied from the web, generated from a prompt asking to imitate a protected work or brand, or derived from material whose license is unknown. Do not remove attribution or provenance records to make an asset appear original.

## Licensing

Original Lumière additions are licensed under the MIT License only to the extent of the rights held in their original and separable parts. Inherited and third-party assets remain under their respective licenses. See [LICENSE-MIT](LICENSE-MIT), [LICENSE](LICENSE), [NOTICE](NOTICE), and [LICENSING.md](LICENSING.md).
