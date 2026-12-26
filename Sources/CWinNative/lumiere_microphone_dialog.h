// Windows settings-only, modeless owned tool window. Included in win_ui.cpp
// after UiEngine/native layout helpers; never registers an audio callback.
#pragma once
constexpr UINT_PTR micTickID=4342;
constexpr int micComboID=1'042, micTestID=1'043, micCloseID=1'044;
void endMicrophoneCheck(UiEngine* e,const wchar_t* text) {
    if (auto meter=std::move(e->micMeter)) meter->stop=true;
    if (e->micWindow) KillTimer(e->micWindow,micTickID);
    if (e->micTest) SetWindowTextW(e->micTest,L"Testar microfone");
    if (e->micStatus && text) SetWindowTextW(e->micStatus,text);
}
void closeMicrophoneWindow(UiEngine* e) {
    if (e && e->micWindow) DestroyWindow(e->micWindow);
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
    if (m->gate->epoch.load()!=m->ticket || !e->sessionAvailable || e->stopRequested.load()) {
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
LRESULT CALLBACK microphoneWindowProc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp) {
    auto* e=reinterpret_cast<UiEngine*>(GetWindowLongPtrW(hwnd,GWLP_USERDATA));
    if (!e) return DefWindowProcW(hwnd,msg,wp,lp);
    if (msg==WM_TIMER && wp==micTickID) { pollMicrophoneCheck(e); return 0; }
    if (msg==WM_ACTIVATE && LOWORD(wp)==WA_INACTIVE && e->micMeter)
        endMicrophoneCheck(e,L"Teste parado ao sair desta janela.");
    if (msg==WM_SHOWWINDOW && !wp && e->micMeter) endMicrophoneCheck(e,L"Teste parado.");
    if (msg==WM_COMMAND) {
        const auto id=LOWORD(wp), code=HIWORD(wp);
        auto control=reinterpret_cast<HWND>(lp);
        if (id==micComboID && code==CBN_SELCHANGE && control==e->micCombo) {
            endMicrophoneCheck(e,L"Escolha alterada. Guarda as Definições para a manter.");
            const auto idx=SendMessageW(control,CB_GETCURSEL,0,0);
            if (idx>=0 && static_cast<size_t>(idx)<e->micIDs.size()) {
                e->micDraftID=e->micIDs[idx]; e->micEdited=true;
            }
            return 0;
        }
        if (id==micTestID && code==BN_CLICKED && control==e->micTest) {
            if (e->micMeter) { endMicrophoneCheck(e,L"Teste parado."); return 0; }
            if (!e->sessionAvailable || e->stopRequested.load() || !(e->micGate->epoch.load()&1) ||
                GetForegroundWindow()!=hwnd || !IsWindowVisible(hwnd)) {
                SetWindowTextW(e->micStatus,L"Termina a sessão ativa antes de testar."); return 0;
            }
            if (e->micDraftID.empty()) { SetWindowTextW(e->micStatus,L"Escolhe um microfone antes de testar."); return 0; }
            e->micMeter=lumiereStartMicrophoneMeter(e->micGate,e->micDraftID);
            if (!e->micMeter || !SetTimer(hwnd,micTickID,125,nullptr)) {
                endMicrophoneCheck(e,L"Teste indisponível."); return 0;
            }
            SetWindowTextW(e->micTest,L"Parar teste");
            SetWindowTextW(e->micStatus,L"A aguardar amostras. Fala para o microfone."); return 0;
        }
        if ((id==micCloseID && code==BN_CLICKED) || id==IDCANCEL) { DestroyWindow(hwnd); return 0; }
    }
    if(msg==WM_DPICHANGED) {
        auto* r=reinterpret_cast<RECT*>(lp);
        SetWindowPos(hwnd,nullptr,r->left,r->top,r->right-r->left,r->bottom-r->top,SWP_NOZORDER|SWP_NOACTIVATE);
        layoutMicrophoneWindow(e); return 0;
    }
    if (msg==WM_CLOSE) { DestroyWindow(hwnd); return 0; }
    if (msg==WM_DESTROY) {
        endMicrophoneCheck(e,nullptr);
        e->micWindow=e->micCombo=e->micTest=e->micStatus=nullptr;
        e->micIDs.clear(); return 0;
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
    bool ok=e->micCombo && add("",L"Sem microfone (só texto)") && add("@default",L"Predefinido do Windows (comunicações)");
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
