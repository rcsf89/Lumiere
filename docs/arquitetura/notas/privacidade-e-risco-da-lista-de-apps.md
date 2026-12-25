# Installed app list: privacy and risk

- **The full list stays on the Mac.** `OnDeviceSpeechVocabulary` is not `Codable`, redacts its own description, and gives names only to on-device recognition. The planner prompt includes only the selected app.
- **Risk by bundle ID.** `RiskClassifier` identifies password managers and the installer as high-risk by identifier. The identifier takes precedence over a localized or misleading display name. Unknown identifiers fall back to name heuristics without lowering risk.
- **Ambiguity is not resolved automatically.** An exact name tie (including differences only in accents or case) does not select an app.
- **`NSMetadataQuery`** is created, configured, and started on its own serial queue outside locks.
