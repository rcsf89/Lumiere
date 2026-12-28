// Included after the owning shell's window/layout helpers. Dedicated local draft;
// there is deliberately NO Send action, provider callback, paste or clipboard write.
#pragma once
constexpr UINT_PTR pttTimer=4393;
void cancelPtt(UiEngine* e,bool erase) {
    if (!e) return;
    e->pttKey.cancel();
    if (!erase && e->pttDraftEpoch && !e->pttJob) return;
    if (auto job=std::move(e->pttJob)) job->cancel();
    e->pttDraftEpoch=0;
    if (e->pttWindow) KillTimer(e->pttWindow,pttTimer);
    if (erase && e->pttDraft) { SetWindowTextW(e->pttDraft,L""); SendMessageW(e->pttDraft,EM_EMPTYUNDOBUFFER,0,0); }
}
bool pttWitness(HWND window,HWND button,DWORD thread) {
    GUITHREADINFO info{sizeof(GUITHREADINFO)};
    return window && button && thread && GetForegroundWindow()==window &&
        GetGUIThreadInfo(thread,&info) && info.hwndFocus==button && !info.hwndCapture &&
        !(info.flags&(GUI_INMENUMODE|GUI_INMOVESIZE|GUI_POPUPMENUMODE|GUI_SYSTEMMENUMODE)) &&
        IsWindowVisible(button) && IsWindowEnabled(button) && GetParent(button)==window;
}
bool pttUnmodified() {
    for (int vk:{VK_CONTROL,VK_MENU,VK_SHIFT,VK_LWIN,VK_RWIN,VK_LBUTTON,VK_RBUTTON,VK_MBUTTON})
        if (GetKeyState(vk)&0x8000) return false;
    return true;
}
void refreshPttFont(UiEngine* e) {
    if (!e || !e->pttWindow) return;
    HFONT next = makeFont(e->pttWindow, 13, FW_NORMAL);
    if (!next) return;
    for (HWND child : {e->pttStatus, e->pttButton, e->pttDraft})
        if (child) SendMessageW(child, WM_SETFONT, reinterpret_cast<WPARAM>(next), TRUE);
    if (e->pttFont) DeleteObject(e->pttFont);
    e->pttFont = next;
}
void layoutPtt(UiEngine* e) {
    RECT rc{}; if (!e->pttWindow || !GetClientRect(e->pttWindow,&rc)) return;
    auto s=[&](int n){return S(e->pttWindow,n);};
    int w=(std::max)(1,static_cast<int>(rc.right)-2*s(12));
    // Status wraps: measure it with the drawing font instead of clipping.
    int statusH=s(45);
    if (e->pttStatus) {
        const int length=GetWindowTextLengthW(e->pttStatus);
        std::wstring text(static_cast<size_t>(length)+1,L'\0');
        if (length>0) GetWindowTextW(e->pttStatus,text.data(),length+1);
        text.resize(static_cast<size_t>(length));
        HDC dc=GetDC(e->pttWindow);
        if (dc) {
            HGDIOBJ old=e->pttFont ? SelectObject(dc,e->pttFont) : nullptr;
            RECT measure{0,0,w,0};
            DrawTextW(dc,text.c_str(),-1,&measure,DT_LEFT|DT_WORDBREAK|DT_CALCRECT|DT_NOPREFIX);
            if (old) SelectObject(dc,old);
            ReleaseDC(e->pttWindow,dc);
            statusH=(std::max)(s(24), static_cast<int>(measure.bottom-measure.top)+s(2));
        }
    }
    auto move=[&](HWND h,int y,int height){if(h) MoveWindow(h,s(12),y,w,height,TRUE);};
    int y=s(10);
    move(e->pttStatus,y,statusH); y+=statusH+s(6);
    move(e->pttButton,y,s(32)); y+=s(32)+s(9);
    move(e->pttDraft,y,(std::max)(1,static_cast<int>(rc.bottom)-y-s(11)));
}
void pttPress(UiEngine* e,HWND button,lumiere::HoldToTalk::Key key) {
    if (e->pttJob || !key.hardware || !key.unmodified || key.repeat || !e->sessionAvailable ||
        e->stopRequested.load() || e->reviewHwnd || e->pillState==4 || e->queuedConfirmations.load() ||
        !e->pttDraft || GetWindowTextLengthW(e->pttDraft)!=0) return;
    const auto window=e->pttWindow; const DWORD thread=GetCurrentThreadId();
    auto gate=e->micGate; const auto epoch=gate->epoch.load();
    if (!gate->permits(epoch) || !pttWitness(window,button,thread)) return;
    int model=0; std::string endpoint;
    { std::lock_guard<std::mutex> l(e->pttConfigMutex); model=e->pttModel; endpoint=e->pttEndpoint; }
    if (!lumiere::PttSession::modelQualified(model) || endpoint.empty()) return;
    auto admissible=[=]{return gate->permits(epoch) && pttWitness(window,button,thread);};
    auto job=std::make_shared<lumiere::PttSession>(epoch,key,GetTickCount64(),admissible);
    e->pttJob=job;
    if (!SetTimer(window,pttTimer,60,nullptr) || !lumiereStartPttCapture(job,endpoint,model)) {
        cancelPtt(e,false); SetWindowTextW(e->pttStatus,uiText("81488673e5ea7455")); return;
    }
    SetWindowTextW(e->pttStatus,uiText("3678075bc4bb3ba3"));
}
LRESULT CALLBACK pttKeyProc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp,UINT_PTR subclass,DWORD_PTR ref) {
    auto* e=reinterpret_cast<UiEngine*>(ref);
    if (msg==WM_NCDESTROY) {
        cancelPtt(e,false); RemoveWindowSubclass(hwnd,pttKeyProc,subclass);
        return DefSubclassProc(hwnd,msg,wp,lp);
    }
    if (msg==WM_KILLFOCUS || msg==WM_CANCELMODE || msg==WM_CAPTURECHANGED ||
        msg==WM_LBUTTONDOWN || msg==WM_RBUTTONDOWN || msg==WM_MBUTTONDOWN ||
        msg==WM_LBUTTONDBLCLK || msg==WM_SYSKEYDOWN || msg==WM_IME_STARTCOMPOSITION ||
        (msg==WM_KEYDOWN && wp!=VK_SPACE)) cancelPtt(e,false);
    if (msg==WM_KEYDOWN && wp==VK_ESCAPE) { DestroyWindow(e->pttWindow); return 0; }
    if (msg==WM_KEYDOWN && wp==VK_TAB) { SetFocus(e->pttDraft); return 0; }
    if (msg==WM_KEYDOWN && wp==VK_SPACE) {
        const bool repeat=(static_cast<ULONG_PTR>(lp)&(1ULL<<30))!=0;
        if (!repeat) {
            const bool hardware=approvalMessageSourceAllowed(false), unmodified=pttUnmodified();
            if (!e->pttKey.down(static_cast<std::uintptr_t>(lp),hardware,unmodified)) { cancelPtt(e,false); return 0; }
            try { pttPress(e,hwnd,{true,hardware,unmodified,false}); }
            catch (...) { cancelPtt(e,false); }
        }
        return 0;
    }
    if (msg==WM_KEYUP && wp==VK_SPACE) {
        auto job=e->pttJob;
        const bool unmodified=pttUnmodified();
        const bool exact=e->pttKey.up(static_cast<std::uintptr_t>(lp),approvalMessageSourceAllowed(false),unmodified);
        if (job && job->state()==lumiere::PttSession::State::held) {
            const bool delivered=job->release({true,exact,unmodified,false},GetTickCount64());
            SetWindowTextW(e->pttStatus,delivered?uiText("c0d30a906bdaa5da"):uiText("150e8d3f5935dc97"));
        }
        return 0;
    }
    if (msg==BM_CLICK || (msg==WM_CHAR && wp==VK_SPACE)) return 0;
    return DefSubclassProc(hwnd,msg,wp,lp);
}
LRESULT CALLBACK pttWindowProc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp) {
    auto* e=reinterpret_cast<UiEngine*>(GetWindowLongPtrW(hwnd,GWLP_USERDATA));
    if (msg==WM_NCCREATE) {
        e=static_cast<UiEngine*>(reinterpret_cast<CREATESTRUCTW*>(lp)->lpCreateParams);
        if (!e) return FALSE;
        SetWindowLongPtrW(hwnd,GWLP_USERDATA,reinterpret_cast<LONG_PTR>(e)); e->pttWindow=hwnd;
    }
    if (!e) return DefWindowProcW(hwnd,msg,wp,lp);
    if (msg==WM_ACTIVATE && LOWORD(wp)==WA_INACTIVE) cancelPtt(e,true);
    if (msg==WM_CANCELMODE || (msg==WM_SHOWWINDOW && !wp)) cancelPtt(e,true);
    if (msg==WM_CLOSE) { DestroyWindow(hwnd); return 0; }
    if (msg==WM_NCDESTROY) {
        cancelPtt(e,true); e->pttButton=e->pttStatus=e->pttDraft=e->pttWindow=nullptr;
        if (e->pttFont) { DeleteObject(e->pttFont); e->pttFont=nullptr; }
        SetWindowLongPtrW(hwnd,GWLP_USERDATA,0);
    }
    if (msg==WM_SIZE) layoutPtt(e);
    if (msg==WM_DPICHANGED && lp) {
        auto* r=reinterpret_cast<RECT*>(lp);
        SetWindowPos(hwnd,nullptr,r->left,r->top,r->right-r->left,r->bottom-r->top,SWP_NOACTIVATE|SWP_NOZORDER);
        refreshPttFont(e); layoutPtt(e); return 0;
    }
    if (msg==WM_TIMER && wp==pttTimer && e->pttDraftEpoch && !e->micGate->permits(e->pttDraftEpoch)) {
        cancelPtt(e,true); return 0;
    }
    if (msg==WM_TIMER && wp==pttTimer && e->pttJob) {
        auto job=e->pttJob; using Job=lumiere::PttSession;
        if (job->state()==Job::State::held) job->live(GetTickCount64());
        const auto now=GetTickCount64();
        if (now<job->began() || now-job->began()>40000) job->cancel();
        std::string draft;
        if (job->takeDraft(draft)) {
            auto wide=wideFromUtf8(draft);
            const bool ok=!wide.empty() && wide.size()<=16384 && GetWindowTextLengthW(e->pttDraft)==0 &&
                pttWitness(hwnd,e->pttButton,GetCurrentThreadId()) && e->sessionAvailable &&
                !e->queuedConfirmations.load() && !e->stopRequested.load() && !e->reviewHwnd;
            cancelPtt(e,false);
            bool shown=false;
            if (ok && e->micGate->permits(job->epoch()) && SetTimer(hwnd,pttTimer,80,nullptr)) {
                e->pttDraftEpoch=job->epoch();
                shown=SetWindowTextW(e->pttDraft,wide.c_str())!=FALSE;
                SendMessageW(e->pttDraft,EM_EMPTYUNDOBUFFER,0,0);
                if (!e->micGate->permits(job->epoch())) { cancelPtt(e,true); shown=false; }
            }
            Job::wipe(wide); Job::wipe(draft);
            SetWindowTextW(e->pttStatus,shown?uiText("1eb4a3a079195454"):uiText("150e8d3f5935dc97"));
        } else if (job->state()==Job::State::cancelled) {
            cancelPtt(e,false); SetWindowTextW(e->pttStatus,uiText("b9de254e5b53477c"));
        }
        return 0;
    }
    return DefWindowProcW(hwnd,msg,wp,lp);
}
void openPttWindow(UiEngine* e) {
    if (!e || !e->sessionAvailable || e->stopRequested.load() || e->queuedConfirmations.load() || e->reviewHwnd || e->pillState==4) return;
    if (e->pttWindow) { SetForegroundWindow(e->pttWindow); return; }
    const auto inst=GetModuleHandleW(nullptr); WNDCLASSEXW wc{sizeof(wc)};
    wc.hInstance=inst; wc.lpfnWndProc=pttWindowProc; wc.lpszClassName=L"LumiereLocalPttDraft";
    wc.hCursor=LoadCursorW(nullptr,MAKEINTRESOURCEW(32512)); wc.hbrBackground=reinterpret_cast<HBRUSH>(COLOR_WINDOW+1);
    if (!RegisterClassExW(&wc) && GetLastError()!=ERROR_CLASS_ALREADY_EXISTS) return;
    auto window=CreateWindowExW(WS_EX_TOOLWINDOW,wc.lpszClassName,uiText("69858d8e9b001ce3"),
        WS_OVERLAPPED|WS_SYSMENU|WS_CAPTION,CW_USEDEFAULT,CW_USEDEFAULT,S(e->hostHwnd,465),S(e->hostHwnd,270),
        e->hostHwnd,nullptr,inst,e);
    if (!window) return;
    if (!SetWindowDisplayAffinity(window,WDA_EXCLUDEFROMCAPTURE)) { DestroyWindow(window); return; }
    refreshPttFont(e);
    auto item=[&](const wchar_t* klass,const wchar_t* label,DWORD style) {
        auto child=CreateWindowExW(0,klass,label,WS_CHILD|WS_VISIBLE|style,0,0,1,1,window,nullptr,inst,nullptr);
        if (e->pttFont) SendMessageW(child,WM_SETFONT,reinterpret_cast<WPARAM>(e->pttFont),0);
        return child; };
    int model; bool endpoint;
    { std::lock_guard<std::mutex> l(e->pttConfigMutex); model=e->pttModel; endpoint=!e->pttEndpoint.empty(); }
    const bool ready=endpoint && lumiere::PttSession::modelQualified(model) && lumiere_stt_static_available();
    e->pttStatus=item(L"STATIC",ready ?
        uiText("c4ade68a26e221de") :
        uiText("1bb4f60323f2877d"),SS_LEFT);
    e->pttButton=item(L"BUTTON",uiText("a9f39842bb4bb098"),WS_TABSTOP|BS_PUSHBUTTON);
    e->pttDraft=item(L"EDIT",L"",WS_BORDER|WS_TABSTOP|ES_MULTILINE|ES_WANTRETURN|ES_AUTOVSCROLL|WS_VSCROLL);
    if (!e->pttButton || !e->pttDraft || !e->pttStatus ||
        !SetWindowSubclass(e->pttButton,pttKeyProc,1,reinterpret_cast<DWORD_PTR>(e))) { DestroyWindow(window); return; }
    SendMessageW(e->pttDraft,EM_SETLIMITTEXT,16384,0);
    EnableWindow(e->pttButton,ready); EnableWindow(e->pttDraft,ready); layoutPtt(e); ShowWindow(window,SW_SHOWNORMAL);
    SetForegroundWindow(window); if (GetForegroundWindow()==window) SetFocus(ready?e->pttButton:window);
}
