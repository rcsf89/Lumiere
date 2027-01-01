// Portable fixture only. Models record a handoff, never a Settings/UI action.
// API signatures come from the production public header in the runner.
#include "bridge.h"
#include "lumiere_settings_caption.h"
#include <string>
struct FakeCapture{
 unsigned kind=0, calls=0;unsigned long long request=0;int ok=-1,terminal=-1;
 std::string fallback, goID, ids; LumiereSettingsCaption caption{};
};
extern "C" {
void* fixture_create(void){return new FakeCapture;}
void fixture_release(void* h){delete static_cast<FakeCapture*>(h);}
unsigned fixture_calls(void* h){return static_cast<FakeCapture*>(h)->calls;}
unsigned fixture_kind(void* h){return static_cast<FakeCapture*>(h)->kind;}
unsigned long long fixture_request(void* h){return static_cast<FakeCapture*>(h)->request;}
int fixture_ok(void* h){return static_cast<FakeCapture*>(h)->ok;}
int fixture_terminal(void* h){return static_cast<FakeCapture*>(h)->terminal;}
const char* fixture_shown(void* h,int locale){const auto& c=*static_cast<FakeCapture*>(h);
 const auto* v=c.caption.variant(locale);return v?v->c_str():c.fallback.c_str();}
const char* fixture_go(void* h){return static_cast<FakeCapture*>(h)->goID.c_str();}
const char* fixture_ids(void* h){return static_cast<FakeCapture*>(h)->ids.c_str();}
void lumiere_win_ui_settings_set_connection_receipt_reviewed(void* h,unsigned long long r,const char* m,
    const uint8_t* b,size_t s,int ok){
 auto& c=*static_cast<FakeCapture*>(h);c.kind=1;c.calls++;c.request=r;c.ok=ok;
 c.fallback=m?m:""; c.caption=LumiereSettingsCaption::fromBytes(b,s);
}
void lumiere_win_ui_settings_set_test_result_reviewed(void* h,const char* m,const uint8_t* b,size_t s,int ok){
 auto& c=*static_cast<FakeCapture*>(h);c.kind=2;c.calls++;c.ok=ok;c.fallback=m?m:"";
 c.caption=LumiereSettingsCaption::fromBytes(b,s);
}
void lumiere_win_ui_settings_set_save_receipt(void* h,unsigned long long r,const char* m,
    const uint8_t* b,size_t s,int ok,int terminal) {
 auto& c=*static_cast<FakeCapture*>(h);c.kind=4;c.calls++;c.request=r;c.ok=ok;c.terminal=terminal;
 c.fallback=m?m:""; c.caption=LumiereSettingsCaption::fromBytes(b,s);
}
void lumiere_win_ui_settings_set_go_models_reviewed(void* h,const char* r,const char* ids,const char* m,
    const uint8_t* b,size_t s){
 auto& c=*static_cast<FakeCapture*>(h);c.kind=3;c.calls++;c.goID=r?r:"";c.ids=ids?ids:"";
 c.fallback=m?m:"";c.caption=LumiereSettingsCaption::fromBytes(b,s);
}
}
