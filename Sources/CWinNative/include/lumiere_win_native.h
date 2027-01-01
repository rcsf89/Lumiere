// lumiere_win_native.h - Windows-native shims for input hooks, WIC
// image encoding, WASAPI audio, and SAPI speech synthesis.
//
// All functions are extern "C" and safe to call from Swift via the
// CWinNative Clang target. Buffers returned to the caller are malloc'd
// and must be released with lumiere_win_free.
//
// Return-code conventions:
//   lumiere_win_encode_image / lumiere_win_sapi_synthesize: 0 = ok.
//   lumiere_win_audio_output_write: returns the number of int16 samples
//   consumed from the input, or -1 if the stream was stopped or a WASAPI
//   error aborted the write before completion.
//   lumiere_win_has_microphone: 1 = capture endpoint present, 0 = absent.

#ifndef LUMIERE_WIN_NATIVE_H
#define LUMIERE_WIN_NATIVE_H

#include <stddef.h>
#include <stdint.h>
// The SQLite that comes with Windows.
#include <winsqlite/winsqlite3.h>

#ifdef __cplusplus
extern "C" {
#endif

// --- Low-level input hooks -------------------------------------------------
// event_kind: 0=escapePressed, 1=mouseMoved, 2=mouseClicked, 3=keyPressed, 4=wheel activity.
// x/y are screen coordinates in physical pixels. timestamp_ms is Unix epoch
// milliseconds. agent_tag is compared against KBDLLHOOKSTRUCT/MSLLHOOKSTRUCT
// dwExtraInfo so hooks installed with a marker can ignore our own injected
// input; injected events flagged LLKHF_INJECTED/LLMHF_INJECTED are always
// ignored. Pass 0 to disable the tag check.
typedef void (*lumiere_win_input_callback)(
    int event_kind,
    double x,
    double y,
    int64_t timestamp_ms,
    void* context
);

void* lumiere_win_hooks_start(uintptr_t agent_tag, lumiere_win_input_callback callback, void* context);
// Checks this live handle only; does not start a hook or sample any input.
int lumiere_win_hooks_is_live(void* handle);
void lumiere_win_hooks_stop(void* handle);

// Fixed known folders only (0 Downloads, 1 Documents, 2 Desktop, 3 Pictures).
// Pure bounded-worker reads. The opaque proof stores a native location, never
// a public string. Caller owns it until free; no mutation or process launch.
// location/verify: 0 unavailable, 1 different, 2 requested, scoped to the exact
// current foreground HWND/PID/rectangle. Null proof means unavailable.
void* lumiere_win_known_folder_prepare(int folder, uintptr_t hwnd, int32_t pid,
    int32_t left, int32_t top, int32_t right, int32_t bottom, int* location);
int lumiere_win_known_folder_verify(const void* proof, uintptr_t hwnd, int32_t pid,
    int32_t left, int32_t top, int32_t right, int32_t bottom);
void lumiere_win_known_folder_free(void* proof);

// --- WIC image encoding ----------------------------------------------------
// format: 0=PNG, 1=JPEG. rgba is width*height*4 tightly packed RGBA8.
// quality is clamped to 0.05...1.0 for JPEG and ignored for PNG.
// On success returns 0 and sets *out_data (malloc'd, release with
// lumiere_win_free) and *out_size.
int lumiere_win_encode_image(
    const uint8_t* rgba,
    int width,
    int height,
    int format,
    float quality,
    uint8_t** out_data,
    size_t* out_size
);
void lumiere_win_free(void* ptr);

// --- WASAPI audio input ----------------------------------------------------
typedef void (*lumiere_win_audio_chunk_callback)(
    const int16_t* samples,
    size_t sample_count,
    float rms_level,
    int sample_rate,
    int channels,
    void* context
);
typedef void (*lumiere_win_audio_error_callback)(int32_t error_code, const char* message, void* context);

// Empty selection is disabled. "@default" explicitly selects the system
// communications capture endpoint. Any other string must match exactly.
int lumiere_win_selected_microphone_available(const char* endpoint_id);
void lumiere_win_ui_set_microphone_check_eligible(void* handle, int eligible);
// Preference metadata only: no capture, model loading, download or fallback.
void lumiere_win_ui_set_ptt_source(void* handle, int model_id, const char* endpoint_id);
// Balanced, thread-safe lease across admitted asynchronous shell work.
void lumiere_win_ui_microphone_check_action(void* handle, int begin);
void* lumiere_win_audio_input_start(
    const char* endpoint_id,
    int target_sample_rate,
    int target_channels,
    lumiere_win_audio_chunk_callback on_chunk,
    lumiere_win_audio_error_callback on_error,
    void* context
);
void lumiere_win_audio_input_stop(void* handle);
int lumiere_win_has_microphone(void);

// --- WASAPI audio output ---------------------------------------------------
void* lumiere_win_audio_output_open(int sample_rate, int channels);
int lumiere_win_audio_output_write(void* handle, const int16_t* samples, size_t sample_count);
// 1 = queue drained, 0 = stopped, -1 = error or drain timeout.
int lumiere_win_audio_output_drain(void* handle);
/* While the host owns a live handle: flag interruption without waiting for WASAPI/COM. */
void lumiere_win_audio_output_request_stop(void* handle);
void lumiere_win_audio_output_stop(void* handle);
void lumiere_win_audio_output_close(void* handle);

// --- SAPI text-to-speech ---------------------------------------------------
// Synthesizes text_utf8 with the voice best matching locale_utf8 (BCP-47,
// e.g. "en-US"; NULL/empty picks the default voice). On success returns 0
// and sets *out_samples (malloc'd int16 PCM), *out_sample_count, and
// *out_sample_rate (typically 24000). Release with lumiere_win_free.
int lumiere_win_sapi_synthesize(
    const char* text_utf8,
    const char* locale_utf8,
    int16_t** out_samples,
    size_t* out_sample_count,
    int* out_sample_rate
);

// Enumerates local Microsoft SAPI voice token metadata for PT-PT. No
// ISpVoice/engine is created and there is no speech or microphone access.
// Callback strings are valid only during the synchronous callback.
// >=0 count, -1 enumeration failure (discard any partial result).
typedef void (*lumiere_win_voice_callback)(const char* id_utf8, const char* name_utf8, void* context);
int lumiere_win_sapi_portugal_voices(lumiere_win_voice_callback callback, void* context);
// Windows Runtime voice catalogue and plain-text synthesis, restricted to
// Microsoft-signed installed pt-PT voices. IDs use a distinct "winrt:" prefix.
// Metadata enumeration does not create a synthesizer. Status 3: no match.
int lumiere_win_onecore_portugal_voices(lumiere_win_voice_callback callback, void* context);
// The synchronous callback can be polled on the synthesis worker only;
// 4 means the utterance was cancelled (no retry or alternative voice).
typedef int32_t (*lumiere_win_speech_cancelled)(void* context);
int lumiere_win_onecore_portugal_synthesize(const char* text_utf8, const char* token_id_utf8,
    lumiere_win_speech_cancelled cancelled, void* context,
    int16_t** out_samples, size_t* out_sample_count, int* out_sample_rate);
// Like the previous synthesis API, but a non-empty ID is an exact token
// request, never substituted. Status 3=unavailable locale/token; selected
// token is checked again after SetVoice. Empty ID means exact-region
// automatic choice for PT-PT; no system voice fallback in that locale.
int lumiere_win_sapi_synthesize_voice(
    const char* text_utf8, const char* locale_utf8, const char* token_id_utf8,
    int16_t** out_samples, size_t* out_sample_count, int* out_sample_rate
);

int lumiere_win_sapi_synthesize_interruptible(const char* text_utf8, const char* locale_utf8,
    const char* token_id_utf8, lumiere_win_speech_cancelled cancelled, void* context,
    int16_t** out_samples, size_t* out_sample_count, int* out_sample_rate);

// --- Optional, reviewed offline Portuguese speech --------------------------
// No implementation/weights are bundled by default. A future reviewed build
// must statically link the selected CPU-only Whisper and pin model bytes + SHA256.
// 0=ok; 1=not built; 2=invalid input; 3=model rejected; 4=cancelled;
// 5=engine failure; 6=uncertain audio; 7=deadline.
int lumiere_win_whisper_compiled(void);
// Borrowed, immutable RCDATA in this process image, never external files.
// kind: 1=manifest, 2=model; lifetime is that of the main executable.
// Pass a null bytes output for a PE size-only query (no LoadResource).
int lumiere_win_whisper_resource(int kind, const uint8_t** bytes, size_t* count);
// The approved manifest is an immutable build input pinned by SHA256 in
// the executable. Model metadata must also match the compiled model pins.
int lumiere_win_whisper_verify_manifest(const uint8_t* manifest, size_t manifest_count,
                                        const char* model_sha256, size_t model_count);
int lumiere_win_whisper_open(const uint8_t* manifest, size_t manifest_count,
                            const char* model_sha256, const uint8_t* bytes,
                            size_t count, void** out_model);
void lumiere_win_whisper_close(void* model);
void* lumiere_win_whisper_cancel_token(void);
void lumiere_win_whisper_cancel(void* token);
void lumiere_win_whisper_cancel_token_free(void* token);
// No filename, endpoint, credential, prompt or arbitrary locale. Fixed language index 0...6. PCM16 mono,
// little-endian 16 kHz, <=30 s. UTF-8 output released with lumiere_win_free.
int lumiere_win_whisper_decode(void* model, const uint8_t* pcm, size_t count,
                               int language, void* cancel_token, char** out_text);

// --- Shell and system sound -------------------------------------------------
// Strings are malloc'd UTF-8 (release with lumiere_win_free) or NULL.
// The program a .lnk opens; NULL when it also passes arguments to it.
char* lumiere_win_shortcut_target(const char* path_utf8);
// Executable that opens https addresses.
char* lumiere_win_default_browser(void);
// Process ids with a running stream on any active endpoint (capturing: 1 =
// microphones, 0 = outputs), system sounds left out. -1 = unknown.
int lumiere_win_audio_processes(int capturing, uint32_t* pids, int capacity);
// Metadata per active (non-system) render session, including duplicate PIDs:
// 0 = explicit shared-mode mute or zero session gain; 1 = positive peak;
// 2 = zero peak in a single period (not proof of silence); 3 = unknown.
// -1 = incomplete enumeration or capacity exhausted; ignore all outputs.
// Never opens a capture stream; no samples of sound are returned.
int lumiere_win_render_samples(uint32_t* pids, int32_t* states, int capacity);
// Device id of the default output; NULL for headphones, muted or none.
char* lumiere_win_output_to_lower(void);
// 0...1, or -1 when the device is not connected.
float lumiere_win_output_volume(const char* device_id_utf8);
int lumiere_win_set_output_volume(const char* device_id_utf8, float level);

// --- Session ----------------------------------------------------------------
// Connect state of this process's own session: 0 = active, 1 = inactive
// (connected/disconnected/idle/...), -1 = unknown (query failed). A locked
// session still reports active here; lock is delivered as action 16 instead.
int lumiere_win_session_connect_state(void);
// Read-only: 1 only when this thread is on the Default input desktop of an active,
// unlocked interactive session. Unknown or noninteractive states return 0.
int lumiere_win_interactive_desktop(void);

// --- Native Win32 Overlay, PointerGuide & Desktop Shell --------------------
// action_id:
//   1 = stop requested
//   2 = confirmation approved (payload = request_id)
//   3 = confirmation denied (payload = request_id)
//   4 = hotkey pressed
//   5 = invocation text submitted (payload = decimal objective admission, colon, user text)
//   6 = invocation voice toggle (payload = "toggle")
//   7 = tray open settings
//   8 = tray open onboarding
//   9 = tray quit
//  10 = settings saved (payload = JSON object)
//  11 = settings test connection (payload = JSON object)
//  12 = invocation cancelled
//  13 = explicit request for the isolated, fictitious training preview (payload = nonce:text|navigation|sensitive)
//  14 = explicitly request the Go model catalogue (payload = scoped settings and catalogRequestID)
//  15 = choose the global shortcut (payload = one predefined decimal "modifiers,vk" pair)
//  16 = session availability changed (payload = "0" unavailable, "1" available;
//       emitted once at startup, then on every change; registration failure is "0")
typedef void (*lumiere_win_ui_action_callback)(
    int action_id,
    const char* payload_utf8,
    void* context
);

// Releases the callback context exactly once, including on startup failure. Stop withdraws
// ownership without joining its own UI callback; the thread retains the engine until it exits.
typedef void (*lumiere_win_ui_release_context)(void* context);
void* lumiere_win_ui_start(int enable_shell, lumiere_win_ui_action_callback callback,
                             void* context, lumiere_win_ui_release_context release_context);
void lumiere_win_ui_stop(void* handle);

// state_code: 0=idle, 1=listening, 2=thinking, 3=acting, 4=awaitingConfirmation, 5=speaking, 6=interrupted, 7=error, 8=confirmed completion (never inferred from idle)
// Only a closed phase, opaque local turn UUID and pre-callback ticket; never request or reply text.
void lumiere_win_ui_objective_progress(void* handle, int phase, const char* turn_uuid, unsigned long long admission);
void lumiere_win_ui_overlay_show(void* handle, int state_code, const char* title_utf8, const char* detail_utf8);
/* Presentation-only: never grants action/confirmation authority. */
void lumiere_win_ui_overlay_turn_state(void* handle, int state_code, const char* detail_utf8,
                                       unsigned long long admission, unsigned long long generation);
/* Read-only native ticket check for speech; safe from a device thread. */
int lumiere_win_ui_reply_ticket_current(void* handle, unsigned long long admission);
void lumiere_win_ui_overlay_set_audio_level(void* handle, float level);
/* Presentation only: does not grant input, capture or approval authority. */
void lumiere_win_ui_bind_visual_mark(void* handle, uint64_t admission, uint64_t generation, uint64_t step);
void lumiere_win_ui_end_visual_mark(void* handle, uint64_t admission, uint64_t generation, uint64_t step);
// style: 0=outline, 1=fill, 2=pulse
void lumiere_win_ui_overlay_highlight(void* handle, double x, double y, double width, double height, int style,
    uint64_t admission, uint64_t generation, uint64_t step);
void lumiere_win_ui_overlay_pointer_intent(void* handle, double x, double y,
    uint64_t admission, uint64_t generation, uint64_t step);
// mode: 0=hidden, 1=moving, 2=clicking, 3=typing
void lumiere_win_ui_pointer_update(void* handle, double x, double y, int mode,
    uint64_t admission, uint64_t generation, uint64_t step);
void lumiere_win_ui_overlay_confirm(void* handle, const char* request_id_utf8, const char* summary_utf8, const char* risk_utf8, int timeout_seconds);
// One line under the question on the screen; does nothing without one.
void lumiere_win_ui_overlay_confirm_hint(void* handle, const char* hint_utf8);
// Invitation under the question saying how to answer by voice; hint takes precedence, NULL/empty clears it.
void lumiere_win_ui_overlay_confirm_invitation(void* handle, const char* invitation_utf8);
// All of the answer so far; complete, it closes by itself after the time it takes to read.
/* Presentation only: bind the managed turn and its saved network policy to the native gesture.
   policy: 0=unknown; 1=local-only; 2=configured providers. No transmission receipt. */
void lumiere_win_ui_bind_reply_turn(void* handle, unsigned long long admission, unsigned long long generation, int policy);
void lumiere_win_ui_overlay_answer(void* handle, const char* text_utf8, int is_complete, unsigned long long admission,
                                   unsigned long long generation);
// Numeric opt-in diagnostic. Native QPC export entry -> successful answer
// compositor submission; not actual screen paint. Commands: 1=start/reset,
// 2=stop/clear, 3=validate show. Only the exact native local admission is eligible.
typedef struct {
    uint32_t enabled, retained, observed, not_observed;
    double p50_ms, p95_ms;
} lumiere_reply_latency_summary;
int lumiere_win_ui_reply_latency_control(void* handle, uint64_t admission, int command);
int lumiere_win_ui_reply_latency_snapshot(void* handle, uint64_t admission, lumiere_reply_latency_summary* out);
void lumiere_win_ui_reply_latency_reset(void* handle);
// A local guide may only inspect the external window that was foreground
// before the person opened the composer. This identifies a window, not a
// desktop tap, a coordinate from a model, or permission to send any input.
typedef struct {
    uintptr_t window;
    uint32_t pid;
    int32_t left, top, right, bottom;
} lumiere_guide_scope;
int lumiere_win_ui_guide_scope(void* handle, uint64_t admission, lumiere_guide_scope* out);
void lumiere_win_ui_present_guide(void* handle, uint64_t admission, int result,
                                  double x, double y, double width, double height);
// Dismiss only the matching outstanding confirmation; a stale response is ignored.
void lumiere_win_ui_overlay_dismiss_confirmation(void* handle, const char* request_id_utf8);
void lumiere_win_ui_overlay_hide(void* handle);
// Synchronous authorization on the owning UI thread. 0=no host, 1=allowed, 2=refused (including a
// queued/active confirmation), 3=unavailable/timeout. Only an explicitly headless caller may accept 0.
// pointer != 0 temporarily enables click-through of the ordinary pill; keyboard/UIA checks keep Stop clickable.
// expect_host == 0 refuses any unexpected host without contacting or changing its UI.
int lumiere_win_ui_let_input_through(int pointer, int expect_host);
int lumiere_win_ui_is_own_point(void* handle, double x, double y);

// Only displays a matching, still-pending fictitious preview. A refusal (is_preview=0)
// reports a neutral tray notice without changing focus. No live session or confirmation controls.
void lumiere_win_ui_show_training(void* handle, const char* request_id_utf8, const char* text_utf8, int is_preview);
// Re-emit current WTS state on the native UI thread; never starts an input device.
void lumiere_win_ui_replay_availability(void* handle);
void lumiere_win_ui_show_invocation(void* handle, int focus_voice);
void lumiere_win_ui_hide_invocation(void* handle);
void lumiere_win_ui_invocation_set_status(void* handle, const char* status_utf8);
void lumiere_win_ui_show_settings(void* handle, const char* initial_state_json_utf8, int onboarding_mode, unsigned long long request_id);
// Interface-language confirmation. Callable from any thread; raw_confirmed
// is borrowed only for this call and is copied/validated synchronously
// against exactly: pt-PT, en, es-ES, fr-FR, de-DE, ja-JP, zh-CN. Invalid or
// null text is ignored (no fallback language is applied).
// request_id 0 is bootstrap: call it once, as early as possible after start,
// with the persisted language. It is accepted only before any confirmed
// language, pending request or issued ID, and never opens Settings.
// A positive request_id echoes interfaceLanguageRequestID from the dedicated
// action-10 payload {"interfaceLanguage":"fr-FR",
// "interfaceLanguageRequestID":"123"} (ID as a canonical positive decimal
// string). Reply with the language actually persisted: the requested one on
// success, or the previously persisted one on refusal. Only the latest
// pending request for the still-open Settings presentation is accepted;
// stale, duplicate, future, wrong-generation and after-close replies are
// ignored. General Save (action 10) and Test (action 11) omit
// interfaceLanguage entirely; snapshots may still contain it, but a snapshot
// never overrides confirmed/pending state. The handle must be a live engine
// handle; this entry point itself is safe against a concurrent stop, while
// other entry points still require Swift to serialize stop.
/* A monotonic, non-textual receipt for the response-output control. */
void lumiere_win_ui_set_reply_mode(void* handle, int text_only, unsigned long long revision);
void lumiere_win_ui_set_interface_language(void* handle, const char* raw_confirmed, unsigned long long request_id);
// Returns only public model IDs, never credentials. The caller must echo the
// request ID; stale replies cannot display or select a model.
void lumiere_win_ui_settings_set_go_models(void* handle, const char* request_id_utf8,
                                             const char* ids_json_utf8, const char* message_utf8);
/* Only the exact native Test Connection gesture may paint its asynchronous result. */
void lumiere_win_ui_settings_set_connection_receipt(void* handle, unsigned long long request_id, const char* message_utf8, int ok);
void lumiere_win_ui_settings_set_test_result(void* handle, const char* message_utf8, int ok);
// Reviewed Settings text only: seven bounded NUL-terminated UTF-8 cells in
// pt-PT,en,es-ES,fr-FR,de-DE,ja-JP,zh-CN order. NULL/0 means opaque.
// Bytes are copied before return. No action authorization or new receipt.
void lumiere_win_ui_settings_set_go_models_reviewed(void* handle, const char* request_id_utf8,
    const char* ids_json_utf8, const char* message_utf8, const uint8_t* cells, size_t byte_count);
void lumiere_win_ui_settings_set_connection_receipt_reviewed(void* handle, unsigned long long request_id,
    const char* message_utf8, const uint8_t* cells, size_t byte_count, int ok);
// Presentation of an existing full Save only. A ticket is not a request to persist data.
// terminal=0 permits a single intermediate cancellation notice; terminal=1 consumes the ticket.
void lumiere_win_ui_settings_set_save_receipt(void* handle, unsigned long long request_id,
    const char* message_utf8, const uint8_t* cells, size_t byte_count, int ok, int terminal);
void lumiere_win_ui_settings_set_test_result_reviewed(void* handle, const char* message_utf8,
    const uint8_t* cells, size_t byte_count, int ok);
int lumiere_win_ui_set_hotkey(void* handle, unsigned int modifiers, unsigned int vk);

// Explicitly provisioned, approved static speech engine. No path, URL, process or DLL input.
int lumiere_stt_static_available(void);
void* lumiere_stt_static_open(int model_id);
char* lumiere_stt_static_decode(void* model, const uint8_t* pcm, size_t byte_count);
void lumiere_stt_static_close(void* model);

// Explicitly reviewed dual-model local STT. No PATH/URL/remote fallback.
// Exact BCP-47 locale: pt-PT,en-US,es-ES,fr-FR,de-DE,ja-JP,zh-CN.
// 0/null in ordinary builds, on missing approval, or any verification failure.
// available is metadata-only; open verifies selected bytes before mic admission.
// decode: PCM16 mono little-endian 16 kHz, <=30s, bounded UTF-8 draft or null;
// release non-null result with lumiere_win_free. A logical cancellation fence
// must discard stale results and drain decoding before closing the handle.
int lumiere_stt_dual_available(void);
void* lumiere_stt_dual_open(const char* locale);
char* lumiere_stt_dual_decode(void* model, const uint8_t* pcm, size_t byte_count);
void lumiere_stt_dual_close(void* model);

#ifdef __cplusplus
}
#endif

#endif // LUMIERE_WIN_NATIVE_H
