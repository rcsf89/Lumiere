// Windows settings-only, modeless owned tool window. Included in win_ui.cpp
// after UiEngine/native layout helpers; never registers an audio callback.
#pragma once
constexpr UINT_PTR micTickID=4342;
constexpr int micComboID=1'042, micTestID=1'043, micCloseID=1'044;
void endMicrophoneCheck(UiEngine* e,const wchar_t* text) {
    // All endpoints of a test revoke its grant, even when no meter has
    // been installed yet. Keep the fence through reentrant window calls.
    MicrophoneActionFence fence(e->micGate);
    e->micGesture.clear();
    const auto window=e->micWindow, button=e->micTest, status=e->micStatus;
    if (auto meter=std::move(e->micMeter)) meter->stop=true;
    if (window) KillTimer(window,micTickID);
    if (window==e->micWindow && button && button==e->micTest) SetWindowTextW(button,L"Testar microfone");
    if (window==e->micWindow && status && status==e->micStatus && text) SetWindowTextW(status,text);
}
void closeMicrophoneWindow(UiEngine* e) {
    if (!e || !e->micWindow) return;
    MicrophoneActionFence fence(e->micGate);
    const auto window=e->micWindow;
    endMicrophoneCheck(e,nullptr);
    if (window==e->micWindow) DestroyWindow(window);
}
void layoutMicrophoneWindow(UiEngine* e) {
    auto hwnd=e->micWindow;
    auto move=[&](int id,int x,int y,int w,int h) {
        auto child=GetDlgItem(hwnd,id);
        if (child) MoveWindow(child,S(hwnd,x),S(hwnd,y),S(hwnd,w),S(hwnd,h),TRUE);
    };
    move(1040,14,10,395,22); move(micComboID,14,34,395,155);
    move(1041,14,65,395,39); move(1045,14,109,395,37);
    move(micTestID,14,154,187,30); move(micCloseID,213,154,196,30);
}
void pollMicrophoneCheck(UiEngine* e) {
    auto m=e->micMeter; if (!m) return;
    if (!m->gate->permits(m->ticket) || !e->sessionAvailable || e->stopRequested.load()) {
        endMicrophoneCheck(e,L"Teste interrompido: a sessão mudou."); return;
    }
    const int latest=m->latest.load(), peak=m->peak.load();
    if (m->failed.load() || (m->finished.load() && peak<0)) {
        endMicrophoneCheck(e,L"Sem leitura. Confirma o microfone, a permissão e se está ocupado."); return;
    }
    if (!m->allowed(MicrophoneMeter::Clock::now()) || m->finished.load()) {
        if (peak<0) endMicrophoneCheck(e,L"Sem amostras recebidas. Não foi possível medir o nível.");
        else if (peak==0) endMicrophoneCheck(e,L"Teste terminado: sem sinal mensurável.");
        else {
            auto text=L"Teste terminado. Pico relativo: "+std::to_wstring(peak/100)+L","+
                      std::to_wstring((peak/10)%10)+std::to_wstring(peak%10)+L" %.";
            endMicrophoneCheck(e,text.c_str());
        }
        return;
    }
    if (latest<0) return;
    std::wstring text=latest==0 ? L"Sem sinal mensurável." :
        L"Nível relativo: "+std::to_wstring(latest/100)+L","+std::to_wstring((latest/10)%10)+std::to_wstring(latest%10)+L" %.";
    SetWindowTextW(e->micStatus,text.c_str());
}
bool microphoneButtonReady(UiEngine* e,HWND hwnd) {
    return e && e->micWindow && hwnd==e->micTest && e->sessionAvailable &&
        !e->stopRequested.load() && IsWindowVisible(e->micWindow) && IsWindowVisible(hwnd) &&
        IsWindowEnabled(hwnd) && GetForegroundWindow()==e->micWindow;
}

MicrophoneGrant microphoneGrant(UiEngine* e) {
    return {e->micGate->epoch.load(), reinterpret_cast<std::uintptr_t>(e->micWindow),
        reinterpret_cast<std::uintptr_t>(e->micTest), reinterpret_cast<std::uintptr_t>(e->micCombo),
        e->micDraftID};
}

bool microphoneGrantReady(UiEngine* e,const MicrophoneGrant& grant) {
    return !e->micMeter && grant.same(microphoneGrant(e)) &&
        microphoneButtonReady(e,e->micTest) && e->micGate->permits(grant.epoch);
}

void beginMicrophoneCheck(UiEngine* e,const MicrophoneGrant& grant) {
    // All callers have already proved physical input. Never mint a fresh
    // ticket here, or read a replacement dialog's choice after reentrancy.
    if (!microphoneGrantReady(e,grant)) return;
    const auto combo=e->micCombo;
    const auto idx=SendMessageW(combo,CB_GETCURSEL,0,0);
    if (!microphoneGrantReady(e,grant)) return;
    if (idx<0 || static_cast<size_t>(idx)>=e->micIDs.size() ||
        grant.endpoint.empty() || e->micIDs[idx]!=grant.endpoint) {
        SetWindowTextW(e->micStatus,L"Escolhe um microfone antes de testar."); return;
    }
    auto meter=lumiereStartMicrophoneMeter(e->micGate,grant.endpoint,grant.epoch);
    if (!microphoneGrantReady(e,grant)) {
        if (meter) meter->stop=true;
        return;
    }
    e->micMeter=meter;
    if (!meter || !SetTimer(e->micWindow,micTickID,125,nullptr)) {
        endMicrophoneCheck(e,L"Teste indisponível."); return;
    }
    SetWindowTextW(e->micTest,L"Parar teste");
    if (e->micMeter==meter && grant.same(microphoneGrant(e)))
        SetWindowTextW(e->micStatus,L"A aguardar amostras. Fala para o microfone.");
}

// Match the confirmation review's hardware-origin and own-input-marker
// check. UIA/MSAA can find/focus the ordinary native control, but cannot
// invoke it to start capture. Stop remains accessible without this check.
LRESULT CALLBACK microphoneTestProc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp,UINT_PTR subclass,DWORD_PTR ref) {
    auto* e=reinterpret_cast<UiEngine*>(ref);
    if (msg==WM_NCDESTROY) {
        if (hwnd==e->micTest) {
            e->micGate->invalidate();
            e->micGesture.clear();
            if (e->micMeter) e->micMeter->stop=true;
        }
        RemoveWindowSubclass(hwnd,microphoneTestProc,subclass);
        return DefSubclassProc(hwnd,msg,wp,lp);
    }
    if (!e->micWindow || hwnd!=e->micTest) return DefSubclassProc(hwnd,msg,wp,lp);
    if (msg==BM_CLICK) {
        if (e->micMeter) endMicrophoneCheck(e,L"Teste parado.");
        return 0;
    }
    if (msg==WM_CANCELMODE || msg==WM_KILLFOCUS) {
        e->micGate->invalidate();
        e->micGesture.clear();
    }
    // Normal button release changes capture before the approved mouse-up
    // returns; don't invalidate that one-shot grant on WM_CAPTURECHANGED.
    if (msg==WM_CAPTURECHANGED) e->micGesture.clear();
    if (msg==WM_KEYDOWN && (wp==VK_RETURN || wp==VK_SPACE)) {
        if ((static_cast<ULONG_PTR>(lp)&(1ULL<<30))!=0) return 0;
        if (e->micMeter) endMicrophoneCheck(e,L"Teste parado.");
        else {
            const auto grant=microphoneGrant(e);
            const bool ready=microphoneButtonReady(e,hwnd) && GetFocus()==hwnd;
            const bool repeat=(static_cast<ULONG_PTR>(lp)&(1ULL<<30))!=0;
            const bool modified=(GetKeyState(VK_CONTROL)&0x8000) || (GetKeyState(VK_MENU)&0x8000) ||
                (GetKeyState(VK_SHIFT)&0x8000) || (GetKeyState(VK_LWIN)&0x8000) || (GetKeyState(VK_RWIN)&0x8000);
            e->micGesture.clear();
            if (MicrophoneGesture::key(grant.epoch,approvalMessageSourceAllowed(false),ready && e->micGate->permits(grant.epoch),repeat,modified))
                beginMicrophoneCheck(e,grant);
            else if (ready && !e->micGate->permits(grant.epoch)) SetWindowTextW(e->micStatus,L"Termina a sessão ativa antes de testar.");
        }
        return 0;
    }
    if ((msg==WM_KEYUP || msg==WM_CHAR) && (wp==VK_SPACE || wp==VK_RETURN)) return 0;
    if (msg==WM_LBUTTONDOWN || msg==WM_LBUTTONDBLCLK) {
        e->micGesture.clear();
        const auto grant=microphoneGrant(e);
        const bool hardware=approvalMessageSourceAllowed(true);
        // An ordinary native click/accessible invoke is still allowed to Stop.
        if (e->micMeter) return DefSubclassProc(hwnd,msg,wp,lp);
        // Standard button processing may first bring focus to itself, but
        // may not start capture; require genuine hardware for the down.
        RECT client{}; GetClientRect(hwnd,&client);
        POINT point{GET_X_LPARAM(lp),GET_Y_LPARAM(lp)};
        const bool ready=microphoneButtonReady(e,hwnd) && PtInRect(&client,point);
        const bool eligible=e->micGate->permits(grant.epoch);
        e->micGesture.down(grant,hardware,ready && eligible);
        if (!hardware || !ready || !eligible) {
            if (hardware && ready && !eligible) SetWindowTextW(e->micStatus,L"Termina a sessão ativa antes de testar.");
            return 0;
        }
    }
    if (msg==WM_LBUTTONUP && !e->micMeter) {
        const auto grant=microphoneGrant(e);
        RECT client{}; GetClientRect(hwnd,&client);
        POINT point{GET_X_LPARAM(lp),GET_Y_LPARAM(lp)};
        const bool ready=microphoneButtonReady(e,hwnd) && PtInRect(&client,point) && GetCapture()==hwnd;
        const bool approved=e->micGesture.up(grant,approvalMessageSourceAllowed(true),ready && e->micGate->permits(grant.epoch));
        // Finish the button's internal mouse/capture handling before starting.
        // Any BN_CLICKED emitted by default processing has no approving route.
        auto result=DefSubclassProc(hwnd,msg,wp,lp);
        if (approved) beginMicrophoneCheck(e,grant);
        return result;
    }
    return DefSubclassProc(hwnd,msg,wp,lp);
}
LRESULT CALLBACK microphoneWindowProc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp) {
    auto* e=reinterpret_cast<UiEngine*>(GetWindowLongPtrW(hwnd,GWLP_USERDATA));
    if (!e || hwnd!=e->micWindow) return DefWindowProcW(hwnd,msg,wp,lp);
    if (msg==WM_TIMER && wp==micTickID) { pollMicrophoneCheck(e); return 0; }
    if (msg==WM_ACTIVATE && LOWORD(wp)==WA_INACTIVE)
        endMicrophoneCheck(e,L"Teste parado ao sair desta janela.");
    if (msg==WM_SHOWWINDOW && !wp) endMicrophoneCheck(e,L"Teste parado.");
    if (msg==WM_COMMAND) {
        const auto id=LOWORD(wp), code=HIWORD(wp);
        auto control=reinterpret_cast<HWND>(lp);
        if (id==micComboID && code==CBN_SELCHANGE && control==e->micCombo) {
            MicrophoneActionFence fence(e->micGate);
            endMicrophoneCheck(e,L"Escolha alterada. Guarda as Definições para a manter.");
            if (hwnd!=e->micWindow || control!=e->micCombo) return 0;
            const auto idx=SendMessageW(control,CB_GETCURSEL,0,0);
            if (hwnd!=e->micWindow || control!=e->micCombo) return 0;
            if (idx>=0 && static_cast<size_t>(idx)<e->micIDs.size()) {
                e->micDraftID=e->micIDs[idx]; e->micEdited=true;
            }
            return 0;
        }
        if (id==micTestID) {
            // Native control invocation and a fabricated parent WM_COMMAND
            // may stop a running check, but can never start it.
            if (code==BN_CLICKED && control==e->micTest && e->micMeter)
                endMicrophoneCheck(e,L"Teste parado.");
            return 0;
        }
        if ((id==micCloseID && code==BN_CLICKED) || id==IDCANCEL) { closeMicrophoneWindow(e); return 0; }
    }
    if(msg==WM_DPICHANGED) {
        auto* r=reinterpret_cast<RECT*>(lp);
        SetWindowPos(hwnd,nullptr,r->left,r->top,r->right-r->left,r->bottom-r->top,SWP_NOZORDER|SWP_NOACTIVATE);
        layoutMicrophoneWindow(e); return 0;
    }
    if (msg==WM_CLOSE) { DestroyWindow(hwnd); return 0; }
    if (msg==WM_DESTROY) {
        endMicrophoneCheck(e,nullptr);
        if (hwnd==e->micWindow) {
            e->micWindow=e->micCombo=e->micTest=e->micStatus=nullptr;
            e->micIDs.clear();
        }
        return 0;
    }
    return DefWindowProcW(hwnd,msg,wp,lp);
}
void openMicrophoneWindow(UiEngine* e) {
    if (!e->settingsHwnd || !e->sessionAvailable) return;
    if (e->micWindow) { SetForegroundWindow(e->micWindow); return; }
    auto inst=GetModuleHandleW(nullptr); WNDCLASSW cls{};
    cls.hInstance=inst; cls.lpfnWndProc=microphoneWindowProc; cls.lpszClassName=L"LumiereMicrophoneSettings";
    cls.hCursor=LoadCursorW(nullptr,reinterpret_cast<LPCWSTR>(IDC_ARROW));
    cls.hbrBackground=reinterpret_cast<HBRUSH>(COLOR_WINDOW+1); RegisterClassW(&cls);
    HWND owner=e->settingsHwnd; const DWORD style=WS_CAPTION|WS_SYSMENU|WS_POPUP;
    RECT rect{0,0,S(owner,424),S(owner,200)},parent{}; GetWindowRect(owner,&parent);
    AdjustWindowRectExForDpi(&rect,style,FALSE,WS_EX_CONTROLPARENT,GetDpiForWindow(owner));
    auto work=monitorWorkArea(activeMonitor(owner));
    int w=rect.right-rect.left,h=rect.bottom-rect.top;
    int x=std::clamp<int>(parent.left+(parent.right-parent.left-w)/2,work.left,std::max<LONG>(work.left,work.right-w));
    int y=std::clamp<int>(parent.top+(parent.bottom-parent.top-h)/2,work.top,std::max<LONG>(work.top,work.bottom-h));
    HWND hwnd=CreateWindowExW(WS_EX_CONTROLPARENT,cls.lpszClassName,L"Lumière | Microfone",style,x,y,w,h,owner,nullptr,inst,nullptr);
    if (!hwnd) return;
    e->micWindow=hwnd; SetWindowLongPtrW(hwnd,GWLP_USERDATA,reinterpret_cast<LONG_PTR>(e));
    auto control=[&](const wchar_t* type,const wchar_t* text,DWORD flags,int id) {
        HWND child=CreateWindowExW(0,type,text,WS_CHILD|WS_VISIBLE|flags,0,0,0,0,hwnd,
            reinterpret_cast<HMENU>(static_cast<INT_PTR>(id)),inst,nullptr);
        SendMessageW(child,WM_SETFONT,reinterpret_cast<WPARAM>(GetStockObject(DEFAULT_GUI_FONT)),TRUE);
        return child;
    };
    control(L"STATIC",L"&Microfone de entrada:",0,1040);
    e->micCombo=control(L"COMBOBOX",L"",WS_TABSTOP|CBS_DROPDOWNLIST|CBS_HASSTRINGS|WS_VSCROLL,micComboID);
    control(L"STATIC",L"O teste mede o nível durante cinco segundos. Não guarda nem envia áudio. Guarda a escolha nas Definições.",0,1041);
    e->micStatus=control(L"STATIC",L"Teste parado.",0,1045);
    e->micTest=control(L"BUTTON",L"Testar microfone",WS_TABSTOP|BS_PUSHBUTTON,micTestID);
    control(L"BUTTON",L"Voltar às Definições",WS_TABSTOP|BS_PUSHBUTTON,micCloseID);
    e->micIDs.clear();
    auto add=[&](const std::string& id,const std::wstring& label) {
        auto index=SendMessageW(e->micCombo,CB_ADDSTRING,0,reinterpret_cast<LPARAM>(label.c_str()));
        if(index<0 || static_cast<size_t>(index)!=e->micIDs.size()) return false;
        e->micIDs.push_back(id); return true;
    };
    bool ok=e->micCombo && e->micStatus && e->micTest &&
        SetWindowSubclass(e->micTest,microphoneTestProc,7,reinterpret_cast<DWORD_PTR>(e)) && add("",L"Sem microfone (só texto)") && add("@default",L"Predefinido do Windows (comunicações)");
    auto endpoints=lumiereCaptureEndpoints();
    std::sort(endpoints.begin(),endpoints.end(),[](const auto& a,const auto& b){
        return a.name==b.name ? a.id<b.id : a.name<b.name;
    });
    for (size_t i=0;ok && i<endpoints.size();++i) {
        const auto& ep=endpoints[i]; std::wstring name=ep.name;
        size_t first=i; while(first && endpoints[first-1].name==name) --first;
        if (first!=i || (i+1<endpoints.size() && endpoints[i+1].name==name))
            name+=L" ("+std::to_wstring(i-first+1)+L")";
        ok=add(ep.id,name);
    }
    auto selected=std::find(e->micIDs.begin(),e->micIDs.end(),e->micDraftID);
    if(ok && selected==e->micIDs.end()) {
        ok=add(e->micDraftID,L"Microfone escolhido indisponível");
        selected=std::find(e->micIDs.begin(),e->micIDs.end(),e->micDraftID);
    }
    if (ok) SendMessageW(e->micCombo,CB_SETCURSEL,selected-e->micIDs.begin(),0);
    else { EnableWindow(e->micCombo,FALSE); EnableWindow(e->micTest,FALSE); SetWindowTextW(e->micStatus,L"Lista indisponível."); }
    layoutMicrophoneWindow(e); ShowWindow(hwnd,SW_SHOW); SetForegroundWindow(hwnd); SetFocus(e->micCombo);
}