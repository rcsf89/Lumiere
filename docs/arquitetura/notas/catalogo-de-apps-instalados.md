# Local catalog of installed applications

The Mac can resolve requests such as “abre tal app” locally, without sending the list anywhere.

- Scanning reads `/Applications`, `/System/Applications`, `Utilities`, `~/Applications`, and apps registered with Spotlight, with live updates. It excludes helpers inside other `.app` bundles, background-only apps, and duplicates by bundle ID. Apps outside the standard folders depend on the Spotlight index.
- Search ignores case and diacritics and accepts unambiguous prefixes, minor typos, bundle IDs, and aliases. An explicit alias is authoritative: a missing target or a tie does not fall back to another app.
- FastPath emits the display name to preserve risk classification. The resolved bundle ID accompanies the step through the gate to the executor, which opens the app strictly by identity.
- Icons load only on request.

Measurement (20/12/2026, development Mac running macOS 27.3, debug build): 163 apps in 681 ms on the first scan, including initial Spotlight collection, and ~170 ms on subsequent scans. Results are not guaranteed for other machines or indexes.
