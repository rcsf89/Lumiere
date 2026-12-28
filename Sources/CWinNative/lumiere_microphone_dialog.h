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
    if (window==e->micWindow && button && button==e->micTest) SetWindowTextW(button,uiText("06ae64f429c45158"));
    if (window==e->micWindow && status && status==e->micStatus && text) SetWindowTextW(status,text);
}
void closeMicrophoneWindow(UiEngine* e) {
    if (!e || !e->micWindow) return;
    MicrophoneActionFence fence(e->micGate);
    const auto window=e->micWindow;
    endMicrophoneCheck(e,nullptr);
    if (window==e->micWindow) DestroyWindow(window);
}
void refreshMicrophoneFont(UiEngine* e) {
    if (!e || !e->micWindow) return;
    HFONT next = makeFont(e->micWindow, 13, FW_NORMAL);
    if (!next) return;
    for (int id : {1040, micComboID, 1041, 1045, micTestID, micCloseID}) {
        HWND child = GetDlgItem(e->micWindow, id);
        if (child) SendMessageW(child, WM_SETFONT, reinterpret_cast<WPARAM>(next), TRUE);
    }
    if (e->micFont) DeleteObject(e->micFont);
    e->micFont = next;
}
void layoutMicrophoneWindow(UiEngine* e) {
    auto hwnd=e->micWindow;
    if (!hwnd) return;
    // Measure wrapped native text with the drawing font and grow the
    // dialog instead of truncating de/fr labels or ja/zh glyphs.
    auto textHeight=[&](int id,int widthDip) {
        HWND child=GetDlgItem(hwnd,id);
        if (!child) return S(hwnd,22);
        const int length=GetWindowTextLengthW(child);
        std::wstring text(static_cast<size_t>(length)+1,L'\0');
        if (length>0) GetWindowTextW(child,text.data(),length+1);
        text.resize(static_cast<size_t>(length));
        HDC dc=GetDC(hwnd);
        if (!dc) return S(hwnd,22);
        HGDIOBJ old=e->micFont ? SelectObject(dc,e->micFont) : nullptr;
        RECT rc{0,0,S(hwnd,widthDip),0};
        DrawTextW(dc,text.c_str(),-1,&rc,DT_LEFT|DT_WORDBREAK|DT_CALCRECT|DT_NOPREFIX);
        if (old) SelectObject(dc,old);
        ReleaseDC(hwnd,dc);
        return max(S(hwnd,20), static_cast<int>(rc.bottom-rc.top)+S(hwnd,2));
    };
    auto move=[&](HWND child,int x,int y,int w,int h) {
        if (child) MoveWindow(child,x,y,w,h,TRUE);
    };
    const int pad=S(hwnd,14), width=S(hwnd,395);
    int y=S(hwnd,10);
    const int labelH=textHeight(1040,395);
    move(GetDlgItem(hwnd,1040),pad,y,width,labelH); y+=labelH+S(hwnd,4);
    move(e->micCombo,pad,y,width,S(hwnd,155)); y+=S(hwnd,31);
    const int descH=textHeight(1041,395);
    move(GetDlgItem(hwnd,1041),pad,y,width,descH); y+=descH+S(hwnd,6);
    const int statusH=textHeight(1045,395);
    move(e->micStatus,pad,y,width,statusH); y+=statusH+S(hwnd,8);
    // Buttons measured, never truncated; dialog widens if they need it.
    auto buttonWidth=[&](HWND child,int minimumDip) {
        const int length=child ? GetWindowTextLengthW(child) : 0;
        std::wstring text(static_cast<size_t>(length)+1,L'\0');
        if (length>0) GetWindowTextW(child,text.data(),length+1);
        text.resize(static_cast<size_t>(length));
        return max(S(hwnd,minimumDip),
                   measureUiTextWidth(hwnd,text.c_str(),13,FW_NORMAL)+S(hwnd,28));
    };
    const int testW=buttonWidth(e->micTest,187);
    const int closeW=buttonWidth(GetDlgItem(hwnd,micCloseID),196);
    const int contentW=max(width, testW+S(hwnd,12)+closeW);
    move(e->micTest,pad,y,testW,S(hwnd,30));
    move(GetDlgItem(hwnd,micCloseID),pad+contentW-closeW,y,closeW,S(hwnd,30));
    y+=S(hwnd,30)+S(hwnd,14);
    RECT client{0,0,contentW+pad*2,y};
    DWORD style=static_cast<DWORD>(GetWindowLongPtrW(hwnd,GWL_STYLE));
    AdjustWindowRectExForDpi(&client,style,FALSE,WS_EX_CONTROLPARENT,GetDpiForWindow(hwnd));
    const auto work=monitorWorkArea(activeMonitor(hwnd));
    const int winW=min(static_cast<int>(client.right-client.left), static_cast<int>(work.right-work.left));
    const int winH=min(static_cast<int>(client.bottom-client.top), static_cast<int>(work.bottom-work.top));
    SetWindowPos(hwnd,nullptr,0,0,winW,winH,SWP_NOMOVE|SWP_NOZORDER|SWP_NOACTIVATE);
}
void pollMicrophoneCheck(UiEngine* e) {
    auto m=e->micMeter; if (!m) return;
    if (!m->gate->permits(m->ticket) || !e->sessionAvailable || e->stopRequested.load()) {
        endMicrophoneCheck(e,uiText("87efd856aaf1fc61")); return;
    }
    const int latest=m->latest.load(), peak=m->peak.load();
    if (m->failed.load() || (m->finished.load() && peak<0)) {
        endMicrophoneCheck(e,uiText("8164e4bae9ab7627")); return;
    }
    if (!m->allowed(MicrophoneMeter::Clock::now()) || m->finished.load()) {
        if (peak<0) endMicrophoneCheck(e,uiText("d62072f0c55b03ed"));
        else if (peak==0) endMicrophoneCheck(e,uiText("56aab6b85d2939e5"));
        else {
            auto text=uiText("794c0a0ce405f231")+std::to_wstring(peak/100)+uiDecimalSeparator()+
                      std::to_wstring((peak/10)%10)+std::to_wstring(peak%10)+L" %.";
            endMicrophoneCheck(e,text.c_str());
        }
        return;
    }
    if (latest<0) return;
    std::wstring text=latest==0 ? uiText("42c9b7263bff832c") :
        uiText("fd2e99d0bc006a99")+std::to_wstring(latest/100)+uiDecimalSeparator()+std::to_wstring((latest/10)%10)+std::to_wstring(latest%10)+L" %.";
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
        SetWindowTextW(e->micStatus,uiText("0e09039ecc717472")); return;
    }
    auto meter=lumiereStartMicrophoneMeter(e->micGate,grant.endpoint,grant.epoch);
    if (!microphoneGrantReady(e,grant)) {
        if (meter) meter->stop=true;
        return;
    }
    e->micMeter=meter;
    if (!meter || !SetTimer(e->micWindow,micTickID,125,nullptr)) {
        endMicrophoneCheck(e,uiText("d691bc69e64624ce")); return;
    }
    SetWindowTextW(e->micTest,uiText("50729949a7d2819a"));
    if (e->micMeter==meter && grant.same(microphoneGrant(e)))
        SetWindowTextW(e->micStatus,uiText("cea2054e65393bf5"));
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
        if (e->micMeter) endMicrophoneCheck(e,uiText("4ca73ade698b6f57"));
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
        if (e->micMeter) endMicrophoneCheck(e,uiText("4ca73ade698b6f57"));
        else {
            const auto grant=microphoneGrant(e);
            const bool ready=microphoneButtonReady(e,hwnd) && GetFocus()==hwnd;
            const bool repeat=(static_cast<ULONG_PTR>(lp)&(1ULL<<30))!=0;
            const bool modified=(GetKeyState(VK_CONTROL)&0x8000) || (GetKeyState(VK_MENU)&0x8000) ||
                (GetKeyState(VK_SHIFT)&0x8000) || (GetKeyState(VK_LWIN)&0x8000) || (GetKeyState(VK_RWIN)&0x8000);
            e->micGesture.clear();
            if (MicrophoneGesture::key(grant.epoch,approvalMessageSourceAllowed(false),ready && e->micGate->permits(grant.epoch),repeat,modified))
                beginMicrophoneCheck(e,grant);
            else if (ready && !e->micGate->permits(grant.epoch)) SetWindowTextW(e->micStatus,uiText("2c9d973a6714ab50"));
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
            if (hardware && ready && !eligible) SetWindowTextW(e->micStatus,uiText("2c9d973a6714ab50"));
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
        endMicrophoneCheck(e,uiText("4c1433c8e672abe9"));
    if (msg==WM_SHOWWINDOW && !wp) endMicrophoneCheck(e,uiText("4ca73ade698b6f57"));
    if (msg==WM_COMMAND) {
        const auto id=LOWORD(wp), code=HIWORD(wp);
        auto control=reinterpret_cast<HWND>(lp);
        if (id==micComboID && code==CBN_SELCHANGE && control==e->micCombo) {
            MicrophoneActionFence fence(e->micGate);
            endMicrophoneCheck(e,uiText("ad8199f9649f78ea"));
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
                endMicrophoneCheck(e,uiText("4ca73ade698b6f57"));
            return 0;
        }
        if ((id==micCloseID && code==BN_CLICKED) || id==IDCANCEL) { closeMicrophoneWindow(e); return 0; }
    }
    if(msg==WM_DPICHANGED) {
        auto* r=reinterpret_cast<RECT*>(lp);
        SetWindowPos(hwnd,nullptr,r->left,r->top,r->right-r->left,r->bottom-r->top,SWP_NOZORDER|SWP_NOACTIVATE);
        refreshMicrophoneFont(e); layoutMicrophoneWindow(e); return 0;
    }
    if (msg==WM_CLOSE) { DestroyWindow(hwnd); return 0; }
    if (msg==WM_DESTROY) {
        endMicrophoneCheck(e,nullptr);
        if (hwnd==e->micWindow) {
            e->micWindow=e->micCombo=e->micTest=e->micStatus=nullptr;
            e->micIDs.clear();
            if (e->micFont) { DeleteObject(e->micFont); e->micFont=nullptr; }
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
    HWND hwnd=CreateWindowExW(WS_EX_CONTROLPARENT,cls.lpszClassName,uiText("b74d951c8960d89e"),style,x,y,w,h,owner,nullptr,inst,nullptr);
    if (!hwnd) return;
    e->micWindow=hwnd; SetWindowLongPtrW(hwnd,GWLP_USERDATA,reinterpret_cast<LONG_PTR>(e));
    refreshMicrophoneFont(e);
    auto control=[&](const wchar_t* type,const wchar_t* text,DWORD flags,int id) {
        HWND child=CreateWindowExW(0,type,text,WS_CHILD|WS_VISIBLE|flags,0,0,0,0,hwnd,
            reinterpret_cast<HMENU>(static_cast<INT_PTR>(id)),inst,nullptr);
        if (e->micFont) SendMessageW(child,WM_SETFONT,reinterpret_cast<WPARAM>(e->micFont),TRUE);
        return child;
    };
    control(L"STATIC",uiText("c71c9b6ab6880f6d"),0,1040);
    e->micCombo=control(L"COMBOBOX",L"",WS_TABSTOP|CBS_DROPDOWNLIST|CBS_HASSTRINGS|WS_VSCROLL,micComboID);
    control(L"STATIC",uiText("f0262fc214c18ce6"),0,1041);
    e->micStatus=control(L"STATIC",uiText("4ca73ade698b6f57"),0,1045);
    e->micTest=control(L"BUTTON",uiText("06ae64f429c45158"),WS_TABSTOP|BS_PUSHBUTTON,micTestID);
    control(L"BUTTON",uiText("0c4fd54f77565fa6"),WS_TABSTOP|BS_PUSHBUTTON,micCloseID);
    e->micIDs.clear();
    auto add=[&](const std::string& id,const std::wstring& label) {
        auto index=SendMessageW(e->micCombo,CB_ADDSTRING,0,reinterpret_cast<LPARAM>(label.c_str()));
        if(index<0 || static_cast<size_t>(index)!=e->micIDs.size()) return false;
        e->micIDs.push_back(id); return true;
    };
    bool ok=e->micCombo && e->micStatus && e->micTest &&
        SetWindowSubclass(e->micTest,microphoneTestProc,7,reinterpret_cast<DWORD_PTR>(e)) && add("",uiText("aac9fcf47b25c7b9")) && add("@default",uiText("1d48306add5bd2ac"));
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
        ok=add(e->micDraftID,uiText("041cd0b755372fb7"));
        selected=std::find(e->micIDs.begin(),e->micIDs.end(),e->micDraftID);
    }
    if (ok) SendMessageW(e->micCombo,CB_SETCURSEL,selected-e->micIDs.begin(),0);
    else { EnableWindow(e->micCombo,FALSE); EnableWindow(e->micTest,FALSE); SetWindowTextW(e->micStatus,uiText("462444f9fd44af61")); }
    layoutMicrophoneWindow(e); ShowWindow(hwnd,SW_SHOW); SetForegroundWindow(hwnd); SetFocus(e->micCombo);
}