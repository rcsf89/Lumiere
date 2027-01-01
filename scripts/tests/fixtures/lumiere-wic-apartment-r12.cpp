// Windows SDK qualification only. Invented pixels; no GDI, HWND, device,
// clipboard, network, file-encoded image, or changes to the user's COM settings.
#include "lumiere_win_native.h"
#include <windows.h>
#include <objbase.h>
#include <array>
#include <cstdint>
#include <cstddef>
#include <initializer_list>
#include <cstdio>
#include <thread>

namespace {
struct State {
    HRESULT hr;
    APTTYPE type;
    APTTYPEQUALIFIER qualifier;
};
State apartment() {
    State s{E_FAIL, APTTYPE_CURRENT, APTTYPEQUALIFIER_NONE};
    s.hr = CoGetApartmentType(&s.type, &s.qualifier);
    return s;
}
bool notExplicitlyInitialized(const State& s) {
    // An implicit MTA is inherited from another thread in this process and
    // must not be mistaken for a leaked CoInitializeEx on the fixture thread.
    return s.hr == CO_E_NOTINITIALIZED ||
           (s.hr == S_OK && s.type == APTTYPE_MTA && s.qualifier == APTTYPEQUALIFIER_IMPLICIT_MTA) ||
           (s.hr == S_OK && s.type == APTTYPE_NA && s.qualifier == APTTYPEQUALIFIER_NA_ON_IMPLICIT_MTA);
}
bool same(const State& a, const State& b) {
    return a.hr == b.hr && a.type == b.type && a.qualifier == b.qualifier;
}
struct ReturnedBytes {
    std::uint8_t* data = nullptr;
    std::size_t count = 0;
    ~ReturnedBytes() { if (data) lumiere_win_free(data); }
};
enum class Mode { none, mta, sta };
int worker(Mode mode) {
    const State before = apartment();
    if (!notExplicitlyInitialized(before)) return 77; // test rig cannot qualify its baseline
    const bool initialize = mode != Mode::none;
    const HRESULT init = !initialize ? S_OK : CoInitializeEx(nullptr,
        mode == Mode::mta ? COINIT_MULTITHREADED : COINIT_APARTMENTTHREADED);
    if (initialize && FAILED(init)) return 77;
    const State prepared = apartment();
    std::array<std::uint8_t,17*9*4> pixels{};
    for (std::size_t i=0;i<pixels.size();++i) pixels[i]=static_cast<std::uint8_t>((i*53)^(i/7));
    bool ok = true;
    for (int repeat=0;repeat<25 && ok;++repeat) {
        for (const int format : {0,1}) {
            ReturnedBytes out;
            const int status = lumiere_win_encode_image(pixels.data(),17,9,format,0.8f,&out.data,&out.count);
            if (status != 0 || !out.data || out.count < 4 || out.count > 512ULL*1024*1024) { ok=false; break; }
            const auto* p=out.data;
            if (format==0) ok=p[0]==0x89 && p[1]==0x50 && p[2]==0x4E && p[3]==0x47;
            else ok=p[0]==0xFF && p[1]==0xD8 && p[out.count-2]==0xFF && p[out.count-1]==0xD9;
            const State afterCall = apartment();
            if (!(initialize ? same(prepared,afterCall) : notExplicitlyInitialized(afterCall))) ok=false;
        }
    }
    if (initialize) CoUninitialize(); // exactly the test's own successful initialization
    const auto afterCleanup = apartment();
    // An R11 S_FALSE leak on an explicitly MTA fixture thread still leaves an
    // explicit MTA here, after the test has dropped its single reference.
    if (!notExplicitlyInitialized(afterCleanup)) ok=false;
    return ok ? 0 : 1;
}
}
int main() {
    for (Mode mode : {Mode::none,Mode::mta,Mode::sta}) {
        int result=77;
        std::thread t([&] { result=worker(mode); }); t.join();
        std::printf("WIC generated-pixel worker %d: %s\n", static_cast<int>(mode),
            result==0 ? "pass (25 PNG + 25 JPEG)" : result==77 ? "blocked: apartment baseline" : "FAIL");
        if (result != 0) return result;
    }
    return 0;
}
