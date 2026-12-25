import Foundation
import Testing

// Source-only policy checks for the invocation composer and the confirmation
// risk badge. Reads repository text only; it does not run the app, open a
// window, or touch the clipboard/IME.
@Suite("Caixa de escrita: Enter/Shift+Enter, foco e risco PT-PT")
struct WindowsInvocationComposerPolicyTests {
    private func repoText(_ relative: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // LumiereWindowsTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repository root
        return try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
    }

    @Test func shiftEnterInsertsNewlineAndPlainEnterSends() throws {
        let ui = try repoText("Sources/CWinNative/win_ui.cpp")
        // Shift+Enter replaces the selection with a newline, limit-checked
        // like paste, and never reaches the send command.
        #expect(ui.contains("const bool shift = (GetKeyState(VK_SHIFT) & 0x8000) != 0;"))
        #expect(ui.contains("length - (end - start) + 2 <= kInvocationLimit"))
        #expect(ui.contains(#"reinterpret_cast<LPARAM>(L"\r\n"))"#))
        // Only an unmodified Enter submits.
        #expect(ui.contains("else if (!shift && !other && msg == WM_KEYDOWN)"))
        #expect(ui.contains("MAKEWPARAM(ID_INV_SEND, BN_CLICKED)"))
        // The trailing WM_CHAR cannot insert a second newline or submit.
        #expect(ui.contains(#"msg == WM_CHAR && (wParam == L'\r' || wParam == L'\n')"#))
    }

    @Test func imeCompositionAndPasteStayUntouched() throws {
        let ui = try repoText("Sources/CWinNative/win_ui.cpp")
        // Enter during IME composition falls through to confirm a candidate.
        #expect(ui.contains("!e->invocationComposing"))
        #expect(ui.contains("msg == WM_IME_STARTCOMPOSITION"))
        // Validated paste path is preserved verbatim.
        #expect(ui.contains("e->pasteRefused = !pasteInvocationText(hwnd);"))
    }

    @Test func hintAndFocusOutlineAreVisible() throws {
        let ui = try repoText("Sources/CWinNative/win_ui.cpp")
        #expect(ui.contains(#"L"Enter envia \u00b7 Shift+Enter linha nova \u00b7 Esc fecha""#))
        #expect(ui.contains("GetFocus() == eng->invocationEdit"))
        #expect(ui.contains("roundRectPath(focusPath, focusRect"))
        #expect(ui.contains("COLOR_HIGHLIGHT"))
    }

    @Test func riskBadgeShowsPortugueseLabelNotWireValue() throws {
        let ui = try repoText("Sources/CWinNative/win_ui.cpp")
        #expect(ui.contains("std::wstring visibleRiskLabel(const std::string& wire)"))
        #expect(ui.contains(#"return L"M\u00c9DIO";"#))
        #expect(ui.contains(#"return L"BLOQUEADO";"#))
        #expect(ui.contains(#"return L"N\u00c3O INDICADO";"#))
        // Both layout measurement and badge painting use the visible label;
        // the raw wire value is never upper-cased onto the card.
        #expect(ui.components(separatedBy: "visibleRiskLabel(e->confirmRisk)").count == 3)
        #expect(!ui.contains(#"risk.find(L"HIGH")"#))
        #expect(!ui.contains(#"risk.find(L"LOW")"#))
        // Confirmation policy still keys off the untouched wire value.
        #expect(ui.contains(#"e->confirmRisk != "blocked""#))
        #expect(ui.contains(#"e->confirmRisk == "blocked""#))
    }
}
