// Synthetic Windows event/handle harness for the exact production hooks.cpp.
// This contains no native Windows APIs; it cannot monitor or inject input.
// scripts/tests/lumiere-input-takeover-r11.py compiles it in a temporary directory.
#include <atomic>
#include <cassert>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <iostream>
#include <memory>
#include <mutex>
#include <thread>
#include <vector>

#define CALLBACK
#define WINAPI
using DWORD=uint32_t; using LONG=int32_t; using LPARAM=intptr_t; using WPARAM=uintptr_t;
using LRESULT=intptr_t; using LPVOID=void*; using HHOOK=void*;
struct POINT{LONG x,y;};
struct FILETIME{DWORD dwLowDateTime,dwHighDateTime;};
union ULARGE_INTEGER{struct{DWORD LowPart, HighPart;}; uint64_t QuadPart;};
struct MSLLHOOKSTRUCT{POINT pt;DWORD flags;uintptr_t dwExtraInfo;};
struct KBDLLHOOKSTRUCT{DWORD vkCode,flags;uintptr_t dwExtraInfo;};
struct MSG{unsigned message;};
enum : DWORD { WAIT_OBJECT_0=0,WAIT_TIMEOUT=258,INFINITE=0xffffffff,TRUE=1,FALSE=0,
    QS_ALLINPUT=1,MWMO_INPUTAVAILABLE=4,PM_REMOVE=1,WM_QUIT=0x12,HC_ACTION=0,
    WH_KEYBOARD_LL=13,WH_MOUSE_LL=14,WM_LBUTTONDOWN=0x201,WM_RBUTTONDOWN=0x204,
    WM_MBUTTONDOWN=0x207,WM_XBUTTONDOWN=0x20b,WM_MOUSEMOVE=0x200,
    WM_MOUSEWHEEL=0x20a,WM_MOUSEHWHEEL=0x20e,WM_KEYDOWN=0x100,WM_SYSKEYDOWN=0x104,WM_KEYUP=0x101,WM_SYSKEYUP=0x105,
    LLMHF_INJECTED=1,LLMHF_LOWER_IL_INJECTED=2,LLKHF_INJECTED=16,LLKHF_LOWER_IL_INJECTED=2,VK_ESCAPE=27 };
struct FakeState{std::mutex mutex; std::condition_variable cv; bool ready=false;};
struct FakeHandle{std::shared_ptr<FakeState> state=std::make_shared<FakeState>();};
using HANDLE=FakeHandle*;
static std::atomic<int> handles{0}, unhooked{0};
static bool keyboardOK=true,mouseOK=true,timeoutReady=false;
static bool stalled=false;
static std::mutex workersMutex;
static std::condition_variable workersCV;
static int activeWorkers=0;
static void waitWorkers(){
    std::unique_lock<std::mutex> l(workersMutex);
    assert(workersCV.wait_for(l,std::chrono::seconds(3),[]{return !activeWorkers;}));
}
static void signalShared(std::shared_ptr<FakeState> state){
    std::lock_guard<std::mutex> l(state->mutex);state->ready=true;state->cv.notify_all();
}
static void SetEvent(HANDLE h){signalShared(h->state);}
static HANDLE CreateEventW(void*,int,int,void*) {++handles;return new FakeHandle;}
static HANDLE CreateThread(void*,size_t,DWORD(*proc)(void*),void* arg,DWORD,DWORD* id){
    HANDLE h=new FakeHandle; ++handles;*id=1;
    auto state=h->state;
    {std::lock_guard<std::mutex> l(workersMutex);++activeWorkers;}
    std::thread([=]{
        proc(arg);signalShared(state);
        {std::lock_guard<std::mutex> l(workersMutex);--activeWorkers;}
        workersCV.notify_all();
    }).detach();
    return h;
}
static DWORD WaitForSingleObject(HANDLE h,DWORD ms){
    if(ms==5000 && timeoutReady) return WAIT_TIMEOUT;
    auto state=h->state;
    std::unique_lock<std::mutex> l(state->mutex);
    if(ms==INFINITE){state->cv.wait(l,[&]{return state->ready;});return WAIT_OBJECT_0;}
    return state->cv.wait_for(l,std::chrono::milliseconds(ms),[&]{return state->ready;})? WAIT_OBJECT_0:WAIT_TIMEOUT;
}
static void CloseHandle(HANDLE h){--handles;delete h;}
static DWORD MsgWaitForMultipleObjectsEx(DWORD,HANDLE* stop,DWORD ms,DWORD,DWORD){return WaitForSingleObject(*stop,ms);}
static bool PeekMessageW(MSG*,void*,int,int,int){return false;}
static void TranslateMessage(MSG*){} static void DispatchMessageW(MSG*){}
static void* GetModuleHandleW(void*){return nullptr;}
static HHOOK SetWindowsHookExW(int k,LRESULT(*)(int,WPARAM,LPARAM),void*,int){
    {std::unique_lock<std::mutex> l(workersMutex);workersCV.wait(l,[]{return !stalled;});}
    return (k==WH_KEYBOARD_LL?keyboardOK:mouseOK)?reinterpret_cast<HHOOK>(uintptr_t(k)):nullptr;
}
static void UnhookWindowsHookEx(HHOOK){++unhooked;}
static bool GetCursorPos(POINT* p){p->x=1;p->y=2;return true;}
static void GetSystemTimeAsFileTime(FILETIME* t){t->dwHighDateTime=27111902;t->dwLowDateTime=0;}
static LRESULT CallNextHookEx(void*,int,WPARAM,LPARAM){return 0;}

#include "../../Sources/CWinNative/hooks.cpp"

static void collect(int k,double,double,int64_t,void* context){static_cast<std::vector<int>*>(context)->push_back(k);}
int main(){
    std::vector<int> seen;
    size_t assertions=0;
    auto expect=[&](bool ok){assert(ok);++assertions;};
    expect(!lumiere_win_hooks_start(0,nullptr,nullptr));
    expect(!lumiere_win_hooks_is_live(nullptr));
    for(bool keyboard: {false,true}) for(bool mouse:{false,true}) for(bool timeout:{false,true}){
        keyboardOK=keyboard;mouseOK=mouse;timeoutReady=timeout;unhooked=0;
        auto* h=lumiere_win_hooks_start(17,collect,&seen);
        expect(bool(h)==(keyboard && mouse && !timeout));
        if(h){expect(lumiere_win_hooks_is_live(h)==1);lumiere_win_hooks_stop(h);}
        waitWorkers();
        expect(unhooked==int(keyboard)+int(mouse));
        expect(handles==0);
    }
    HookWatcher w{};w.callback=collect;w.context=&seen;w.agentTag=17;t_hookWatcher=&w;
    // A failed startup returns even while the worker is inside hook installation;
    // no callback may use its released client context at any point in that interval.
    keyboardOK=mouseOK=timeoutReady=true;
    {std::lock_guard<std::mutex> l(workersMutex);stalled=true;}
    for (unsigned i=0;i<kMaxPendingInstalls;++i) expect(!lumiere_win_hooks_start(17,collect,&seen));
    {std::lock_guard<std::mutex> l(workersMutex);expect(activeWorkers==int(kMaxPendingInstalls));}
    expect(!lumiere_win_hooks_start(17,collect,&seen));
    {std::lock_guard<std::mutex> l(workersMutex);expect(activeWorkers==int(kMaxPendingInstalls));}
    {std::lock_guard<std::mutex> l(workersMutex);stalled=false;}
    workersCV.notify_all(); waitWorkers(); expect(handles==0); expect(g_pendingInstalls==0);
    MSLLHOOKSTRUCT beforeArm{{12,18},0,0};seen.clear();
    mouseProc(HC_ACTION,WM_MOUSEWHEEL,reinterpret_cast<LPARAM>(&beforeArm));
    expect(seen.empty()); w.armed.store(true);
    for(auto msg:{WM_MOUSEWHEEL,WM_MOUSEHWHEEL,WM_XBUTTONDOWN,WM_LBUTTONDOWN}){
        for(DWORD injected: {0u,1u,2u}) for(uintptr_t tag:{0u,17u}){
            MSLLHOOKSTRUCT event{{12,18},injected,tag};seen.clear();
            mouseProc(HC_ACTION,msg,reinterpret_cast<LPARAM>(&event));
            if(injected || tag) expect(seen.empty());
            else expect(seen==std::vector<int>{msg==WM_MOUSEWHEEL || msg==WM_MOUSEHWHEEL?4:2});
        }
    }
    for(DWORD key:{DWORD(VK_ESCAPE),65u}) for(DWORD injected:{0u,16u,2u}) for(uintptr_t tag:{0u,17u}){
        KBDLLHOOKSTRUCT event{key,injected,tag};seen.clear();
        keyboardProc(HC_ACTION,WM_KEYDOWN,reinterpret_cast<LPARAM>(&event));
        if(injected || tag) expect(seen.empty());else expect(seen==std::vector<int>{key==VK_ESCAPE?0:3});
    }
    w.escapeHeld=false; seen.clear();
    KBDLLHOOKSTRUCT esc{VK_ESCAPE,0,0}, injectedEsc{VK_ESCAPE,LLKHF_INJECTED,0};
    keyboardProc(HC_ACTION,WM_KEYDOWN,reinterpret_cast<LPARAM>(&esc));
    keyboardProc(HC_ACTION,WM_KEYDOWN,reinterpret_cast<LPARAM>(&esc));
    expect(seen==std::vector<int>{0});
    keyboardProc(HC_ACTION,WM_SYSKEYUP,reinterpret_cast<LPARAM>(&injectedEsc));
    keyboardProc(HC_ACTION,WM_SYSKEYDOWN,reinterpret_cast<LPARAM>(&esc));
    expect(seen==std::vector<int>{0});
    keyboardProc(HC_ACTION,WM_KEYUP,reinterpret_cast<LPARAM>(&esc));
    keyboardProc(HC_ACTION,WM_SYSKEYDOWN,reinterpret_cast<LPARAM>(&esc));
    expect(seen==std::vector<int>({0,0}));
    t_hookWatcher=nullptr;
    std::cout<<assertions<<" synthetic hook assertions passed (no Windows input).\n";
}
