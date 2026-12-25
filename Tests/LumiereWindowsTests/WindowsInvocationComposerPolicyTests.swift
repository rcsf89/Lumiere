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

    @Test func imeCompositionAndPasteStayGuarded() throws {
        let ui = try repoText("Sources/CWinNative/win_ui.cpp")
        // Enter during IME composition falls through to confirm a candidate.
        #expect(ui.contains("!e->invocationComposing"))
        #expect(ui.contains("msg == WM_IME_STARTCOMPOSITION"))
        #expect(ui.contains("const bool pasted=pasteInvocationText(e,hwnd,generation);"))
        #expect(ui.contains("if (invocationLifetimeCurrent(e,hwnd,generation))"))
        #expect(ui.contains("e->pasteRefused=!pasted;"))
    }

    @Test func clipboardRenderCannotReplaceAChangedDraftOrSelection() throws {
        let source = try repoText("Sources/CWinNative/win_ui.cpp")
        let begin = try #require(source.range(of: "bool pasteInvocationText(UiEngine* e"))
        let end = try #require(source.range(of: "LRESULT CALLBACK invocationEditSubclassProc", range: begin.upperBound..<source.endIndex))
        let paste = source[begin.lowerBound..<end.lowerBound]
        let read = try #require(paste.range(of: "GetClipboardData(CF_UNICODETEXT)"))
        let recheck = try #require(paste.range(of: "InvocationDraftSnapshot current;"))
        let replace = try #require(paste.range(of: "SendMessageW(edit,EM_REPLACESEL,TRUE"))
        #expect(read.lowerBound < recheck.lowerBound)
        #expect(recheck.lowerBound < replace.lowerBound)
        let validation = paste[recheck.lowerBound..<replace.lowerBound]
        #expect(validation.contains("e->invocationDraftRevision!=beforeRevision"))
        #expect(validation.contains("current.text!=before.text"))
        #expect(validation.contains("current.start!=before.start || current.end!=before.end"))
        #expect(validation.contains("canPasteIntoInvocation(e,edit,generation)"))
        #expect(paste.contains("~ClipboardScope() { CloseClipboard(); }"))
        #expect(paste.contains("~Locked() { GlobalUnlock(handle); }"))
        #expect(!paste.contains("EmptyClipboard("))
        #expect(!paste.contains("SetClipboardData("))
        #expect(paste.contains("looksLikePartialPaste(before.text,before.start,before.end,result,observed.text)"))
        #expect(paste.contains("restored.text==before.text && canPasteIntoInvocation(e,edit,generation)"))
    }

    @Test func pasteLifetimeAndReentrantSendAreBoundToOneComposer() throws {
        let ui = try repoText("Sources/CWinNative/win_ui.cpp")
        #expect(ui.contains("e->invocationEdit==edit && e->invocationGeneration==generation"))
        #expect(ui.contains("GetForegroundWindow()==e->invocationHwnd && GetFocus()==edit"))
        #expect(ui.contains("e->invocationPasteInProgress || !canPasteIntoInvocation(e,hwnd,generation)"))
        #expect(ui.contains("~PasteScope() { active=false; }"))
        #expect(ui.contains("e->invocationPasteGeneration==e->invocationGeneration"))
        let send = try #require(ui.range(of: "if (id == ID_INV_SEND && HIWORD(wParam)==BN_CLICKED"))
        let guardSend = try #require(ui.range(of: "if (invocationPasteBlocksSubmit(eng)) return 0;", range: send.upperBound..<ui.endIndex))
        let readText = try #require(ui.range(of: "const std::string text = editTextUtf8(eng->invocationEdit);", range: send.upperBound..<ui.endIndex))
        #expect(guardSend.lowerBound < readText.lowerBound)
        let hide = try #require(ui.range(of: "void hideInvocationBar(UiEngine* e) {"))
        let generation = try #require(ui.range(of: "++e->invocationGeneration;", range: hide.upperBound..<ui.endIndex))
        let nowHidden = try #require(ui.range(of: "e->invocationShown = false;", range: hide.upperBound..<ui.endIndex))
        #expect(generation.lowerBound < nowHidden.lowerBound)
        #expect(ui.contains("++eng->invocationGeneration;"))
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
