#pragma once

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

// UI Automation bridge for LumiereWindows.
//
// Swift cannot import the C++ COM interfaces in UIAutomation.h, so this
// target exposes a plain C ABI: snapshots and single elements come back as
// UTF-8 JSON allocated with malloc (release with lumiere_uia_free);
// actions return small integer codes (0 ok, 1 element not found,
// 2 ambiguous pre-dispatch failure, 3 unconfirmed effect, 4 revoked before dispatch).
// Checked AXSelect only: 5 explicitly unsupported by the provider before any mutation.
#define LUMIERE_UIA_SELECTION_PATTERN_ABSENT 5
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

// Scoped checkbox read: -1 unknown (including indeterminate), 0 off, 1 on.
// No tree walk/fallback; use ONLY the already resolved, approved runtime ID.
// The window and runtime ID must still identify the original foreground control.
int lumiere_uia_checkbox_state(const char* runtime_id, uintptr_t window, int32_t pid, uint64_t* handle_generation);
// One typed Toggle. Expected state must still match at dispatch. Codes 0–4
// are the existing checked mutation statuses. Verify the effect separately.
int lumiere_uia_checkbox_toggle_checked(const char* runtime_id, uintptr_t window, int32_t pid,
                                       int expected_was_on, uint64_t expected_generation,
                                       lumiere_uia_mutation_check check, void* context);

// Exact post-Toggle proof: the opposite typed state on the same retained
// checkbox and counted approved name/help. Result 0 = independently matched,
// -1 = no proof. Only native geometry/subrole return, never text or dispatch.
// Subrole 0 none, 2 AXApplicationDialog.
typedef struct lumiere_uia_checkbox_identity {
    int32_t left, top, right, bottom;
    int32_t subrole;
} lumiere_uia_checkbox_identity;
int lumiere_uia_checkbox_confirm_toggled(const char* runtime_id, uintptr_t window, int32_t pid,
        int expected_was_on, uint64_t expected_generation, const uint16_t* name, size_t name_length,
        int compare_help, const uint16_t* help, size_t help_length, lumiere_uia_checkbox_identity* identity);

// Explicit binary ExpandCollapseState on a named MenuItem (kind 0, not a Menu container)
// under the original retained root. All text is counted, input-only and borrowed.
// Non-binary, default, unsupported and malformed observations refuse. No lookup
// by text, relationship fallback, invoke, toggle, synthesized input or cleanup.
typedef struct lumiere_uia_menu_identity {
    const uint16_t* name;
    size_t name_length;
    const uint16_t* help;
    size_t help_length;
    int32_t left, top, right, bottom;
    int32_t kind, subrole;
} lumiere_uia_menu_identity;
typedef struct lumiere_uia_menu_state {
    int32_t expanded;
    uint64_t generation, root_generation;
} lumiere_uia_menu_state;
int lumiere_uia_menu_read(const char* target_id, const char* root_id, uintptr_t window, int32_t pid,
    const lumiere_uia_menu_identity* approved, lumiere_uia_menu_state* out);
// Exactly one explicit requested state; 0 = call accepted, not effect proof;
// 3 = uncertain after entering COM, 2/4 = not sent. Verify by a separate read.
int lumiere_uia_menu_set_checked(const char* target_id, const char* root_id, uintptr_t window, int32_t pid,
    const lumiere_uia_menu_identity* approved, const lumiere_uia_menu_state* before, int expanded,
    lumiere_uia_mutation_check check, lumiere_uia_mutation_check commit, void* context);

// Typed lookup/invocation of an ALREADY-REQUESTED terminal menu command.
// Accept only a direct retained item of the exact approved menu (or one
// intermediate Menu container), observed in the original root. No toggle,
// key, general press fallback, or caller-selected pattern. Read has no effect.
typedef struct lumiere_uia_menu_child_binding {
    uint64_t item_generation, parent_generation, root_generation;
} lumiere_uia_menu_child_binding;
int lumiere_uia_menu_child_read(const char* item, const lumiere_uia_menu_identity* item_identity,
    const char* parent, const lumiere_uia_menu_identity* parent_identity, const char* root,
    uintptr_t window, int32_t pid, lumiere_uia_menu_child_binding* out);
int lumiere_uia_menu_child_invoke_checked(const char* item, const lumiere_uia_menu_identity* item_identity,
    const char* parent, const lumiere_uia_menu_identity* parent_identity, const char* root,
    uintptr_t window, int32_t pid, const lumiere_uia_menu_child_binding* prior,
    lumiere_uia_mutation_check check, lumiere_uia_mutation_check commit, void* context);

// Scoped SelectionItem read: -1 unknown, -2 explicitly absent before action,
// 0 not selected, 1 selected. Kind 0 row, 1 tab, 2 cell, 3 radio.
// Native type and retained handle generation must match on the next read.
int lumiere_uia_selection_state(const char* runtime_id, uintptr_t window, int32_t pid, int kind,
                               uint64_t* handle_generation, int32_t* native_type);
// Exactly one SelectionItem.Select if not already selected and still scoped.
// Existing statuses 0–4; no fallback is authorised after this attempt.
int lumiere_uia_selection_select_checked(const char* runtime_id, uintptr_t window, int32_t pid, int kind,
                                          uint64_t expected_generation, int32_t expected_type,
                                          lumiere_uia_mutation_check check, void* context);

// No-op proof only: the same retained selected item, exact counted approved
// name/help/content and current native geometry. No string is returned or
// mutation performed. Result 0 = independently matched, -1 = no proof.
// Raw role: 0 AXRow, 1 AXCell, 2 AXRadioButton; subrole: 0 none,
// 1 AXTabButton, 2 AXApplicationDialog. Unnamed cell content only, never
// TextPattern / replacement lookup. Compare flags must be 0 or 1.
typedef struct lumiere_uia_selected_identity {
    int32_t left, top, right, bottom;
    int32_t raw_role, subrole;
} lumiere_uia_selected_identity;
int lumiere_uia_selection_confirm_selected(const char* runtime_id, uintptr_t window, int32_t pid, int kind,
        uint64_t expected_generation, int32_t expected_type, const uint16_t* name, size_t name_length,
        int compare_help, const uint16_t* help, size_t help_length,
        int compare_value, const uint16_t* value, size_t value_length, lumiere_uia_selected_identity* identity);

// Exact whole ValuePattern comparison of a verified Edit/Document (kind 0/1).
// Expected UTF-16 is counted, never nul-terminated. Native text is not returned.
// -1 unreadable/unsupported; 0 different; 1 equal. No RangeValue/text fallback.
int lumiere_uia_whole_value_compare(const char* runtime_id, uintptr_t window, int32_t pid, int kind,
                                    const uint16_t* expected, size_t length, uint64_t* handle_generation, int32_t* native_type);
// No-op whole-value proof only. Exact approved name/help and complete value
// compared on the same plain writable field and retained generation/type.
// Result 0 = independently matched, -1 = no proof; no text or input is sent.
// Raw role: 0 AXTextField, 1 AXTextArea; subrole: 0 none, 2 AXApplicationDialog.
typedef struct lumiere_uia_whole_identity {
    int32_t left, top, right, bottom;
    int32_t raw_role, subrole;
} lumiere_uia_whole_identity;
int lumiere_uia_whole_value_confirm_equal(const char* runtime_id, uintptr_t window, int32_t pid, int kind,
        uint64_t expected_generation, int32_t expected_type, const uint16_t* name, size_t name_length,
        int compare_help, const uint16_t* help, size_t help_length,
        const uint16_t* value, size_t value_length, lumiere_uia_whole_identity* identity);

// Revalidate the exact old value and retained identity before one SetValue.
// Existing mutation statuses 0–4. Post-dispatch proof is a separate comparison.
int lumiere_uia_whole_value_set_checked(const char* runtime_id, uintptr_t window, int32_t pid, int kind,
                                        const uint16_t* before, size_t before_length,
                                        const uint16_t* desired, size_t desired_length,
                                        uint64_t expected_generation, int32_t expected_type,
                                        lumiere_uia_mutation_check check, void* context);

// The original foreground Slider's explicit numeric RangeValue state only.
// No generic element JSON, text, tree enumeration or re-resolution fallback.
// All fields must be known, finite and the retained handle must still match.
// Counted local expected Name/Help only, borrowed synchronously for identity
// comparison on the original retained slider. No native strings are returned.
typedef struct lumiere_uia_media_slider_identity {
    const uint16_t* name;
    size_t name_length;
    int32_t compare_help;
    const uint16_t* help;
    size_t help_length;
} lumiere_uia_media_slider_identity;
typedef struct lumiere_uia_media_slider_reading {
    double value, minimum, maximum, small_change;
    int32_t left, top, right, bottom;
    uint64_t handle_generation;
} lumiere_uia_media_slider_reading;
// 0 = known read, -1 = unknown/unavailable. No mutation.
int lumiere_uia_media_slider_read(const char* runtime_id, uintptr_t window, int32_t pid,
                                   const lumiere_uia_media_slider_identity* identity,
                                   lumiere_uia_media_slider_reading* reading);
// Existing native AXIncrement/Decrement only: exact explicit old state,
// generation and geometry; exactly one small change within the requested
// goal. Checked mutation statuses 0–4; no clamping or guessed step.
int lumiere_uia_media_slider_step_checked(const char* runtime_id, uintptr_t window, int32_t pid,
                                           const lumiere_uia_media_slider_identity* identity,
                                           const lumiere_uia_media_slider_reading* expected,
                                           int forward, double target, double goal,
                                           lumiere_uia_mutation_check check, void* context);

void lumiere_uia_free(char* text);

#ifdef __cplusplus
}
#endif
