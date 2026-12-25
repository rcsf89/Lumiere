#pragma once

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// UI Automation bridge for LumiereWindows.
//
// Swift cannot import the C++ COM interfaces in UIAutomation.h, so this
// target exposes a plain C ABI: snapshots and single elements come back as
// UTF-8 JSON allocated with malloc (release with lumiere_uia_free);
// actions return small integer codes (0 ok, 1 element not found,
// 2 pattern/action unavailable or never sent, 3 failed after sending).
//
// Snapshot JSON: {"truncated":bool,"offscreen_left_out":bool,"focused_id":string|null,"elements":[
//   {"id":runtime-id,"name":string,"role":control-type-name,
//    "rect":[x,y,w,h]|null,"enabled":bool,"focusable":bool,"focused":bool,
//    "offscreen":bool,"password":bool,"value":string|null,"depth":int,
//    "parent":index|null,"pid":int,"class_name":string,
//    "help":string,"selected":bool,"framework":string,
//    "automation_id":string,"web":bool,"dialog":bool,"scrolls":bool,
//    "multiline":bool,"toggle":int?,"range":[value,min,max]?,
//    "actions":[string]}]}
// "web" is the root of a page; its value is the page's address.
// max_in_page: elements read of pages, beside max_elements for the window
// around them; 0 = max_elements covers both.
// Single-element JSON: one element object, or NULL when there is none.
// "actions" lists canonical action names derived from cached pattern
// availability (AXPress/AXToggle/AXSelect/AXExpand/AXCollapse/AXFocus).

char* lumiere_uia_snapshot_for_window(uintptr_t hwnd, int max_elements, int max_in_page, int max_depth, int interactive_only, int include_offscreen);
char* lumiere_uia_snapshot_desktop(int max_elements, int max_in_page, int max_depth, int interactive_only, int include_offscreen);
char* lumiere_uia_element_from_point(int x, int y);
char* lumiere_uia_element_by_runtime_id(const char* runtime_id);
char* lumiere_uia_focused_element(void);
// The page shown in a window, as single-element JSON, or NULL.
char* lumiere_uia_page_address(uintptr_t hwnd);
int lumiere_uia_same_window(const char* one_runtime_id, const char* other_runtime_id);
int lumiere_uia_is_descendant_of(const char* ancestor_runtime_id, const char* descendant_runtime_id);

// UIA change events. kind: 0=treeChanged, 1=focusChanged, 2=valueChanged,
// 3=windowCreated, 4=windowClosed, 5=applicationActivated. runtime_id is
// always NULL: the callback must stay cheap and never block the WinEvent
// hook thread with cross-process UIA calls. pid is the event window's
// process id, or target_pid when the event carries no window.
typedef void (*lumiere_uia_event_callback)(
    int kind,
    int32_t pid,
    const char* runtime_id,
    void* context
);
// start consumes the callback-context retain, releasing it exactly once
// through release_context even on failure. A non-null context requires a
// release handler; without one, no ownership is transferred. A live handle
// separately owns the watcher. stop consumes that handle once, closes new
// callback admission and requests worker cleanup. An already admitted
// callback may finish; worker/context lifetime extends past a join timeout.
typedef void (*lumiere_uia_event_release_context)(void* context);
void* lumiere_uia_events_start(int32_t target_pid, lumiere_uia_event_callback callback,
                              void* context, lumiere_uia_event_release_context release_context);
void lumiere_uia_events_stop(void* handle);

int lumiere_uia_perform(const char* runtime_id, const char* action);
int lumiere_uia_set_value(const char* runtime_id, const char* value_utf8);
int lumiere_uia_set_focus(const char* runtime_id);
// Synchronous: callback/context are never retained. A return code of 4 means
// the session was revoked before the COM mutation. A missing check refuses.
typedef int (*lumiere_uia_mutation_check)(void* context);
int lumiere_uia_perform_checked(const char* runtime_id, const char* action, lumiere_uia_mutation_check check, void* context);
int lumiere_uia_set_value_checked(const char* runtime_id, const char* value_utf8, lumiere_uia_mutation_check check, void* context);
int lumiere_uia_set_focus_checked(const char* runtime_id, lumiere_uia_mutation_check check, void* context);

void lumiere_uia_free(char* text);

#ifdef __cplusplus
}
#endif
