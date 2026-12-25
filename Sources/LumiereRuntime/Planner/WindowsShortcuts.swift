import LumiereCore

extension KeyCombo {
    /// The Windows start/end-of-text shortcuts by the canonical name the safety gate already
    /// knows (upstream af1296e): Ctrl+Home and Ctrl+End are read as Command+Up and
    /// Command+Down, and `WindowsInputDriver.windowsChord` types them back as Ctrl+Home/End.
    ///
    /// Deliberately narrow: this isolated patch does not import upstream's wholesale
    /// Windows-shortcut translation, so every other shortcut keeps the canonical name
    /// Lumiere's planner prompt, confirmation policy and PT-PT wording already use.
    var fromWindows: KeyCombo {
        switch (key, modifiers) {
        case ("home", [.control]):
            return (try? KeyCombo(key: "up", modifiers: [.command])) ?? self
        case ("end", [.control]):
            return (try? KeyCombo(key: "down", modifiers: [.command])) ?? self
        default:
            return self
        }
    }
}
