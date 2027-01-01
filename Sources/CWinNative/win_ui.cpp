// win_ui.cpp - Native Win32 overlay pill, highlight, pointer guide, system
// tray, global hotkey, invocation bar and settings window for Lumiere.
//
// Visual layer follows the "coss ui" dark design tokens: owner-drawn GDI+
// controls (buttons, inputs, select, switch), DWM dark/rounded chrome and
// double-buffered painting — no classic Win32 chrome.
//
// Everything runs on a dedicated UI thread. Public entry points marshal
// work through a mutex-protected command queue woken by WM_APP_DRAIN, so
// callers never touch HWNDs directly. All overlay/pointer windows are
// layered, topmost, tool-window, no-activate and excluded from capture
// (WDA_EXCLUDEFROMCAPTURE) so they never appear in screenshots.

#include "lumiere_win_native.h"
#include "lumiere_provider_selection.h"
#include "lumiere_pointer_layout.h"
#include "lumiere_settings_presentation.h"
#include "lumiere_settings_caption.h"
#include "lumiere_interface_catalog.h"
#include "lumiere_interface_language_state.h"
static_assert(LumiereSettingsCaption::languageCount == lumiere_interface::kLanguageCount);
#include "objective_progress.hpp"
#include "lumiere_capsule_gesture.hpp"
#include "lumiere_reply_reading.hpp"
#include "lumiere_reply_contrast.hpp"
#include "lumiere_visual_mark_fence.hpp"
#include "lumiere_reply_latency.hpp"
#include "lumiere_motion.hpp"
#include "lumiere_themes.hpp"
#include "lumiere_permission_badges.hpp"
#include <algorithm>
#include "lumiere_invocation_hotkey_policy.h"
#include "lumiere_invocation_hint.hpp"

#include <windows.h>
#include <windowsx.h>
#include "lumiere_microphone_check.h"
#include "lumiere_ptt_capture.h"
#include <commctrl.h>
#include <dwmapi.h>
#include <gdiplus.h>
#include <shellapi.h>
#include <shellscalingapi.h>
#include <wtsapi32.h>

#include <atomic>
#include <new>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <cwctype>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <string_view>
#include <unordered_set>
#include <vector>

#pragma comment(lib, "gdiplus.lib")
#pragma comment(lib, "dwmapi.lib")
#pragma comment(lib, "comctl32.lib")
#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "shcore.lib")
#pragma comment(lib, "wtsapi32.lib")

namespace {

constexpr UINT WM_APP_DRAIN = WM_APP + 1;
constexpr UINT WM_APP_INPUT_THROUGH = WM_APP + 18;
constexpr UINT WM_APP_POINTER_DPI = WM_APP + 19;
constexpr UINT_PTR IDT_PILL_ANIM = 1;
constexpr UINT_PTR IDT_HIGHLIGHT_PULSE = 2;
constexpr UINT_PTR IDT_LOCAL_GUIDE = 81;
constexpr UINT_PTR IDT_POINTER_PULSE = 3;
constexpr UINT_PTR IDT_ANSWER_READ = 4;
constexpr UINT_PTR IDT_PILL_READ = 5;
constexpr UINT_PTR IDT_INPUT_BACK = 6;
constexpr UINT_PTR IDT_TRAINING_WAIT = 7;
constexpr UINT_PTR IDT_TRAY_RESTORE = 8;
// This is an application hotkey on our own HWND, not a shared DLL atom.
// RegisterHotKey requires the application ID to be in [0x0000, 0xBFFF].
constexpr int HOTKEY_ID = 0x4C55; // "LU"; not persisted
static_assert(HOTKEY_ID >= 0 && HOTKEY_ID <= 0xBFFF);

// WM_HOTKEY carries the originating chord in lParam. Ignore notifications
// that no longer describe the active registration, including after disable.
// MOD_NOREPEAT controls registration behaviour, not the modifier keys.
constexpr bool matchesRegisteredHotkey(UINT mods,UINT vk,WPARAM id,LPARAM chord) {
    return vk != 0 && id == HOTKEY_ID && HIWORD(chord) == vk
        && (LOWORD(chord) & ~MOD_NOREPEAT) == (mods & ~MOD_NOREPEAT);
}
static_assert(matchesRegisteredHotkey(MOD_CONTROL|MOD_ALT,VK_SPACE,HOTKEY_ID,
    MAKELPARAM(MOD_CONTROL|MOD_ALT,VK_SPACE)));
static_assert(matchesRegisteredHotkey(MOD_CONTROL|MOD_SHIFT,VK_SPACE,HOTKEY_ID,
    MAKELPARAM(MOD_CONTROL|MOD_SHIFT,VK_SPACE)));
static_assert(matchesRegisteredHotkey(MOD_CONTROL|MOD_ALT,'L',HOTKEY_ID,
    MAKELPARAM(MOD_CONTROL|MOD_ALT|MOD_NOREPEAT,'L')));
static_assert(!matchesRegisteredHotkey(MOD_CONTROL|MOD_ALT,VK_SPACE,HOTKEY_ID+1,
    MAKELPARAM(MOD_CONTROL|MOD_ALT,VK_SPACE)));
static_assert(!matchesRegisteredHotkey(MOD_CONTROL|MOD_SHIFT,VK_SPACE,HOTKEY_ID,
    MAKELPARAM(MOD_CONTROL|MOD_ALT,VK_SPACE)));
static_assert(!matchesRegisteredHotkey(MOD_CONTROL|MOD_ALT,'L',HOTKEY_ID,
    MAKELPARAM(MOD_CONTROL|MOD_ALT,VK_SPACE)));
static_assert(!matchesRegisteredHotkey(0,0,HOTKEY_ID,
    MAKELPARAM(MOD_CONTROL|MOD_ALT,VK_SPACE)));

// ---------------------------------------------------------------------------
// coss ui design tokens (.dark)
// ---------------------------------------------------------------------------
namespace coss {

constexpr COLORREF kBg = RGB(19, 19, 21);              // #131315 --background
constexpr COLORREF kFrameBg = RGB(16, 16, 18);         // #101012 outer Frame
constexpr COLORREF kCardBg = RGB(24, 24, 27);          // #18181B card/FramePanel
constexpr COLORREF kPopoverBg = RGB(28, 28, 32);       // #1C1C20 --popover
constexpr COLORREF kInputBg = RGB(19, 19, 22);         // #131316 input fill
constexpr COLORREF kFg = RGB(244, 244, 245);           // #F4F4F5 --foreground
constexpr COLORREF kFgSecondary = RGB(212, 212, 216);  // #D4D4D8
constexpr COLORREF kMutedFg = RGB(161, 161, 170);      // #A1A1AA --muted-foreground
constexpr COLORREF kSubtleFg = RGB(113, 113, 122);     // #71717A captions

constexpr COLORREF kPrimary = RGB(244, 244, 245);
constexpr COLORREF kPrimaryHover = RGB(228, 228, 231);
constexpr COLORREF kPrimaryPressed = RGB(212, 212, 216);
constexpr COLORREF kPrimaryFg = RGB(24, 24, 27);       // #18181B on white buttons

constexpr COLORREF kOutlineBg = RGB(29, 29, 33);       // #1D1D21
constexpr COLORREF kOutlineHover = RGB(39, 39, 44);    // #27272C hover
constexpr COLORREF kOutlinePressed = RGB(48, 48, 54);  // #303036

constexpr COLORREF kBorderColor = RGB(46, 46, 54);     // #2E2E36 window border
constexpr COLORREF kSeparator = RGB(36, 36, 43);       // #24242B hairlines
constexpr COLORREF kFrameBorder = RGB(35, 35, 41);     // #232329 frame edge
constexpr COLORREF kPanelBorder = RGB(42, 42, 50);     // #2A2A32 panel edge
constexpr COLORREF kInputBorderColor = RGB(48, 48, 56);   // #303038
constexpr COLORREF kInputBorderHoverColor = RGB(68, 68, 78); // #44444E
constexpr COLORREF kGhostHover = RGB(35, 35, 41);         // #232329 ghost hover
constexpr COLORREF kTrackOff = RGB(39, 39, 46);        // #27272E switch track
constexpr COLORREF kThumbOff = RGB(161, 161, 170);     // #A1A1AA
constexpr COLORREF kThumbOn = RGB(24, 24, 27);         // #18181B
constexpr COLORREF kMenuItemHover = RGB(40, 40, 47);   // #28282F
constexpr COLORREF kKbdBg = RGB(29, 29, 34);           // #1D1D22 keycap
constexpr COLORREF kKbdBorder = RGB(50, 50, 59);       // #32323B
constexpr COLORREF kPillBg = RGB(22, 22, 26);          // #16161A floating surface
constexpr COLORREF kPillBorder = RGB(50, 50, 60);      // #32323C
constexpr COLORREF kInvocationFooter = RGB(17, 17, 20); // #111114
constexpr COLORREF kInvocationInput = RGB(22, 22, 26); // #16161A

// GDI+ Color versions (with alpha) for translucent fills/borders.
const Gdiplus::Color kBorder = Gdiplus::Color(255, 42, 42, 48);          // #2A2A30
const Gdiplus::Color kBorderSubtle = Gdiplus::Color(255, 34, 34, 40);    // #222228
const Gdiplus::Color kInputBorder = Gdiplus::Color(255, 48, 48, 56);
const Gdiplus::Color kInputBorderHover = Gdiplus::Color(255, 68, 68, 78);
const Gdiplus::Color kFocusBorder = Gdiplus::Color(255, 130, 130, 142);
const Gdiplus::Color kFocusRing = Gdiplus::Color(58, 161, 161, 170);
const Gdiplus::Color kDestructiveFill = Gdiplus::Color(26, 239, 68, 68);   // rgba(239,68,68,.10)
const Gdiplus::Color kDestructiveBorder = Gdiplus::Color(87, 239, 68, 68); // rgba(239,68,68,.34)
const Gdiplus::Color kDestructiveHoverFill = Gdiplus::Color(38, 239, 68, 68);
const Gdiplus::Color kDestructiveHoverBorder = Gdiplus::Color(120, 239, 68, 68);
const Gdiplus::Color kSheen = Gdiplus::Color(18, 255, 255, 255);

// Semantic colors.
constexpr COLORREF kSuccessDot = RGB(16, 185, 129);    // #10B981
constexpr COLORREF kSuccessText = RGB(52, 211, 153);   // #34D399
constexpr COLORREF kWarningDot = RGB(245, 158, 11);    // #F59E0B
constexpr COLORREF kWarningText = RGB(251, 191, 36);   // #FBBF24
constexpr COLORREF kDestructiveDot = RGB(239, 68, 68); // #EF4444
constexpr COLORREF kDestructiveText = RGB(248, 113, 113); // #F87171
constexpr COLORREF kInfoDot = RGB(59, 130, 246);       // #3B82F6
constexpr COLORREF kInfoText = RGB(96, 165, 250);      // #60A5FA
constexpr COLORREF kSpeaking = RGB(167, 139, 250);     // violet-400

const Gdiplus::Color kSuccessBadgeFill = Gdiplus::Color(34, 16, 185, 129);
const Gdiplus::Color kSuccessBadgeBorder = Gdiplus::Color(72, 16, 185, 129);
const Gdiplus::Color kWarningBadgeFill = Gdiplus::Color(34, 245, 158, 11);
const Gdiplus::Color kWarningBadgeBorder = Gdiplus::Color(72, 245, 158, 11);
const Gdiplus::Color kDestructiveBadgeFill = Gdiplus::Color(34, 239, 68, 68);
const Gdiplus::Color kDestructiveBadgeBorder = Gdiplus::Color(78, 239, 68, 68);
const Gdiplus::Color kInfoBadgeFill = Gdiplus::Color(34, 59, 130, 246);
const Gdiplus::Color kInfoBadgeBorder = Gdiplus::Color(72, 59, 130, 246);

} // namespace coss

// ---------------------------------------------------------------------------
// Engine state
// ---------------------------------------------------------------------------

enum class GlassDensity : DWORD { original = 0, dense = 1, opaque = 2 };
enum class BarTheme : DWORD { dark = 0, system = 1, light = 2, interfaceTheme = 3 };
constexpr wchar_t kAppearanceKey[] = L"Software\\Lumiere\\Appearance";
constexpr wchar_t kGlassDensityValue[] = L"GlassDensity";
constexpr wchar_t kBarThemeValue[] = L"BarTheme";
constexpr wchar_t kReplyPresentationValue[] = L"ReplyPresentation";
constexpr wchar_t kReplyFontSizeValue[] = L"ReplyFontSize";
constexpr wchar_t kUiThemeValue[] = L"UiTheme"; // nine themes C-K, index 0-8

struct UiEngine {
    // Threading
    std::atomic<unsigned> owners{1}; // caller; one more is handed to the native thread on launch
    std::atomic<DWORD> threadId{0};
    lumiere_win_ui_release_context releaseContext = nullptr;
    UINT_PTR dispatchCookie = 0;
    HANDLE readyEvent = nullptr;
    std::atomic<bool> stopRequested{false};
    bool enableShell = false;

    // Callback into Swift
    lumiere_win_ui_action_callback callback = nullptr;
    void* callbackContext = nullptr;

    // Host window (hidden, never activated) + command queue. The host HWND
    // is atomic because exports read it off the UI thread; queued commands
    // each retain the engine so a concurrent stop cannot free it under them.
    std::atomic<HWND> hostHwnd{nullptr};
    std::mutex queueMutex;
    std::vector<std::function<void()>> queue;

    // WTS session availability (UI thread only). Fail closed: unavailable until
    // registration succeeds and this session is known active and unlocked.
    DWORD sessionId = 0;
    bool sessionIdValid = false;
    bool wtsRegistered = false;
    bool sessionAvailable = false;
    bool sessionAvailabilityKnown = false; // the initial action 16 is still owed
    bool powerSuspended = false; // WTS can remain unlocked during system sleep.

    // Overlay pill state (UI thread only except pillScreenRect/pillVisible)
    HWND pillHwnd = nullptr;
    int pillState = 0;
    // A synchronous sent message can run before a posted WM_APP_DRAIN. Deny input even
    // while a confirmation is merely enqueued, until its command finishes on the UI thread.
    std::atomic<unsigned> queuedConfirmations{0};
    std::string pillTitle;
    std::string pillDetail;
    LumiereObjectiveProgress objective;
    bool showObjective = true; // optional, local to this process
    std::string confirmId;
    std::string confirmSummary;
    std::string confirmRisk;
    std::string confirmHint;
    std::string confirmInvitation;
    int confirmRemaining = 0;
    ULONGLONG confirmDeadline = 0; // A coalesced WM_TIMER must never extend approval time.
    HMONITOR confirmMonitor = nullptr; // Do not move a live decision under the pointer.
    std::atomic<float> audioLevel{0.0f};
    std::mutex pillRectMutex;
    RECT pillScreenRect{};
    /// Pill button hit rects in layered-window client coords, set by renderPill.
    RECT pillApproveRectLocal{};
    RECT pillDenyRectLocal{};
    RECT pillStopRectLocal{};
    lumiere_capsule::Gesture pillGesture; // UI-thread only; never shared with the input driver
    int pillHoverButton = 0; // 0=none, 1=stop, 2=approve, 3=deny
    std::atomic<bool> pillVisible{false};
    unsigned int pillAnimPhase = 0;
    bool animatePill = false, contrastPill = false, allowGlass = false, systemAllowsGlass = false;
    GlassDensity glassDensity = GlassDensity::original;
    BarTheme barTheme = BarTheme::dark; // legacy pill light/dark, kept
    lumiere_themes::ThemeId uiTheme = lumiere_themes::kDefaultTheme;
    HWND settingsThemeLabel = nullptr, settingsTheme = nullptr;
    HWND settingsReplySizeLabel = nullptr, settingsReplySize = nullptr;
    bool windowsLightTheme = false;
    ULONGLONG readUntil = 0; // Protect a new card from stale WM_TIMER messages.
    bool pillHolding = false; // a failure or a notice still being read

    // Optional native review of the SAME pending confirmation (keyboard/Narrator).
    HWND reviewHwnd = nullptr, reviewLabel = nullptr, reviewText = nullptr;
    HWND reviewReject = nullptr, reviewStop = nullptr, reviewApprove = nullptr;
    HFONT reviewFont = nullptr;
    std::string reviewId, reviewPressId;
    std::wstring reviewContent;
    std::atomic<bool> reviewShown{false};
    std::mutex reviewRectMutex;
    RECT reviewScreenRect{};

    // Fictitious training preview: independent HWNDs, no live confirmation state or callbacks.
    HWND trainingHwnd = nullptr, trainingLabel = nullptr, trainingText = nullptr, trainingClose = nullptr;
    HFONT trainingFont = nullptr;
    bool trainingRequested = false;
    ULONGLONG trainingRequestSerial = 0; // Never reused while this engine lives.
    ULONGLONG trainingDeadline = 0;

    // Streaming answer panel (same layered surface and placement as the pill).
    HWND answerHwnd = nullptr;
    lumiere_reply_latency::Probe replyLatency; // numeric, off by default
    // A user/availability boundary invalidates already queued paint commands.
    std::atomic<std::uint64_t> answerEpoch{1};
    std::uint64_t suppressedAnswerEpoch = 0, answerTurnGeneration=0;
    // Audio may query only the immutable current native gesture, from another thread.
    std::atomic<std::uint64_t> answerAdmission{0};
    std::uint64_t pillReplyAdmission=0; // text provenance only; never action authority
    int answerPolicy = 0; // 0=unknown/not applicable; 1=local-only; 2=configured providers
    bool answerOpen = false;
    ULONGLONG answerHardUntil = 0;
    bool replyTextOnly = false;
    lumiere_reply_contrast::Presentation replyPresentation = lumiere_reply_contrast::Presentation::panel;
    lumiere_reply_contrast::Samples replyBackdropSamples{};
    RECT replyBackdropArea{};
    bool replyBackdropAttempted = false;
    std::uint64_t replyModeRevision = 0;
    std::string answerText;
    std::uint64_t answerViewVersion = 0;
    // UI thread only: a fresh accessibility query may inspect only the exact
    // complete view whose native presentation actually succeeded.
    std::uint64_t answerExposedViewVersion = 0;
    bool answerComplete = false;
    bool answerHeld = false; // explicit local reading gesture, never extends the original hard lease
    int answerTextSize = 0; // current visible reply
    int preferredAnswerTextSize = 0;
    ULONGLONG answerReadUntil = 0;
    bool answerVisible = false;
    bool answerAutoScroll = true;
    int answerScroll = 0;
    HMONITOR readingMonitor = nullptr;
    RECT readingOccupied{};
    POINT readingFocus{};
    int answerContentHeight = 0;
    int answerViewportHeight = 0;
    std::atomic<bool> answerShown{false};
    std::mutex answerRectMutex;
    RECT answerScreenRect{};

    // Managed visual-only lease; UI-thread ownership, atomic boundary epoch.
    lumiere_visual_mark::Fence visualMarks;
    std::atomic<uint64_t> visualEpoch{1};
    // Highlight + pointer state
    HWND highlightHwnd = nullptr;
    double hlX = 0, hlY = 0, hlW = 0, hlH = 0;
    int hlStyle = 0;
    int hlPhase = 0;
    bool hlVisible = false;
    lumiere_guide_scope guideOrigin{}; // UI thread, sampled before showing the invocation window
    std::mutex guideLock;
    lumiere_guide_scope admittedGuide{};
    uint64_t guideTicket = 0, guideIssuedAt = 0; // protected by guideLock
    uint64_t shownGuide = 0, guideExpiresAt = 0; // UI thread only

    HWND pointerHwnd = nullptr;
    double ptrX = 0, ptrY = 0;
    int ptrMode = 0;
    int ptrPhase = 0;

    // Shell state
    HICON trayIconHandle = nullptr;
    bool trayAdded = false;
    UINT taskbarCreatedMessage = 0;
    unsigned trayRestoreAttempts = 0;
    UINT registeredHotkeyVk = 0;
    UINT registeredHotkeyMods = 0;
    bool hotkeyDisabled = false;
    bool hotkeyChangeFailed = false, hotkeyRetired = false;

    // Invocation bar
    HWND invocationHwnd = nullptr;
    HWND invocationLabel = nullptr, invocationEdit = nullptr;
    HWND invocationCommands = nullptr; // passive, never a draft-bearing or focusable control
    bool invocationComposing = false;
    int invocationRows = 1;
    bool pasteRefused = false;
    bool invocationPasteInProgress = false;
    ULONGLONG invocationPasteGeneration = 0;
    ULONGLONG invocationGeneration = 0;
    ULONGLONG invocationDraftRevision = 0;
    HWND invocationVoiceBtn = nullptr;
    HWND invocationSendBtn = nullptr, invocationTips = nullptr;
    bool objectiveVoicePressed = false;
    std::string invocationStatusText;
    bool invocationShown = false;
    HFONT invocationFont = nullptr;
    HFONT invocationLabelFont = nullptr;
    UINT invocationFontDpi = 0;
    bool invocationRelayout = false;

    // UI-thread only: initiating foreground, never a target for restoring focus.
    SettingsPresentationTicket settingsPresentation;
    HWND settingsRequestOrigin = nullptr;
    DWORD settingsRequestThread = 0, settingsRequestProcess = 0;
    // Settings window
    HWND settingsHwnd = nullptr;
    HWND micWindow=nullptr, micCombo=nullptr, micStatus=nullptr, micTest=nullptr, micOpen=nullptr;
    std::shared_ptr<MicrophoneCheckGate> micGate=std::make_shared<MicrophoneCheckGate>();
    std::shared_ptr<MicrophoneMeter> micMeter;
    HWND pttWindow=nullptr,pttStatus=nullptr,pttButton=nullptr,pttDraft=nullptr;
    std::mutex pttConfigMutex; int pttModel=0; std::string pttEndpoint;
    std::shared_ptr<lumiere::PttSession> pttJob;
    unsigned long long pttDraftEpoch=0;
    lumiere::PttKeyPair pttKey;
    MicrophoneGesture micGesture;
    std::vector<std::string> micIDs;
    std::string micDraftID;
    bool micEdited=false;
    HWND settingsSpeechLabel = nullptr;
    HWND settingsSpeechLanguage = nullptr;
    // Interface language is independent from speechLanguage/STT/TTS.
    HWND settingsInterfaceLabel = nullptr;
    HWND settingsInterfaceLanguage = nullptr;
    HWND settingsInterfacePending = nullptr; // dedicated pending indication
    // Confirmed/pending/counter live for the host lifetime, not the window.
    lumiere_interface_language::State interfaceState;
    unsigned long long settingsGeneration = 0;
    SettingsConnectionReceipt connectionReceipt;
    SettingsSaveReceipt saveReceipt;
    bool settingsOpenForLanguage = false;
    HWND pendingSettingsHwnd = nullptr, pendingInterfaceCombo = nullptr;
    // ACK mailbox: latest (highest-ID) undelivered confirmation only.
    std::mutex interfaceAckMutex;
    bool interfaceAckHas = false, interfaceAckScheduled = false;
    int interfaceAckIndex = 0;
    unsigned long long interfaceAckId = 0;
    bool comboRelabelDeferred = false;
    int settingsScrollY = 0, settingsViewportH = 0;
    // Null means supplied, unrecognised display text. Relabel known states only.
    const char* settingsUpdateStatusTextID = "cb373ec2d16012c4";
    int trayTipKind = 0; // 0 brand, 1 disabled, 2 unavailable, 3 change failed
    HFONT micFont = nullptr, pttFont = nullptr;
    int confirmLanguage = 0; // frozen wording/geometry for a live decision
    HWND settingsSapiVoiceLabel = nullptr, settingsSapiVoice = nullptr;
    struct SapiChoice { std::string id; bool local = false; };
    std::vector<SapiChoice> settingsSapiChoices;
    bool settingsSapiChanged = false;
    HWND settingsTestButton = nullptr, settingsGoModelsButton = nullptr;
    unsigned long long goModelsCycle = 0;
    std::string goModelsPending, goModelsLoadedID;
    std::vector<std::string> goModels;
    HWND settingsPolicyLabel = nullptr, settingsPolicyCombo = nullptr;
    bool localEngineAvailable[4] = {false,false,false,false}; // Per-engine eligible, not yet prepared.
    bool localOnly = true; // No remote option until explicitly selected.
    HWND settingsProvider = nullptr;   // coss::Select trigger (owner-drawn)
    HWND settingsBaseURL = nullptr;    // EDIT child
    HWND settingsModel = nullptr;      // EDIT child
    HWND settingsApiKey = nullptr;     // EDIT child (password)
    HWND settingsShareDecision = nullptr; // Sharing a key is not consent to capture.
    HWND settingsVision = nullptr; // Explicit opt-in; disabled initially.
    HWND settingsSttEnabled = nullptr;// coss::Switch
    HWND settingsLocalEngineLabel = nullptr, settingsLocalEngine = nullptr;
    bool localEngineEdited = false, localTransducerRuntime = false;
    int unavailableEngineRow = -1; // identity from this exact successful population, never a saved engine code
    LRESULT localEngineAcceptedRow = CB_ERR; // last accepted row of this exact population
    HWND settingsSttModel = nullptr;   // EDIT child
    HWND settingsPersonalWords = nullptr; // EDIT child (comma-separated)
    HWND settingsAzureEnabled = nullptr;  // coss::Switch
    HWND settingsAzureRegion = nullptr;   // EDIT child
    HWND settingsAzureKey = nullptr;      // EDIT child (password)
    HWND settingsAzureVoice = nullptr;    // COMBOBOX child
    HWND settingsAzureSttEnabled = nullptr; // coss::Switch
    HWND settingsWhisperModel = nullptr;    // COMBOBOX child
    HWND settingsWhisperDir = nullptr;      // EDIT child
    HWND settingsSilent = nullptr;     // coss::Switch
    HWND settingsBrowserHistory = nullptr; // coss::Switch
    HWND settingsLowersSound = nullptr;    // coss::Switch
    std::string settingsStatusText;
    LumiereSettingsCaption settingsStatusCaption; // never derived from opaque text
    int settingsStatusOk = -1;
    HWND settingsUpdateStatus = nullptr; // Read-only native text; no check or installation action.
    std::string settingsHardwareText;
    std::string settingsPermissionsText;
    bool settingsOnboarding = false;
    int selectedProvider = 0;
    int savedKeyProvider = -1; // Presence only, never the secret.
    std::string savedKeyURL;
    lumiere_provider_selection::OpenCodeDrafts openCodeDrafts;

    // Select dropdown popup
    HWND selectPopup = nullptr;
    HWND selectAnchor = nullptr;
    int selectHover = -1;

    // Shared control state (buttons, switches, select trigger, inputs)
    struct ControlState {
        int variant = 0;   // CossVariant
        bool hovered = false;
        bool pressed = false;
        bool on = false;   // switch state / select-open state
        bool focused = false;
    };
    std::map<HWND, ControlState> controls;

    struct InputFieldBox {
        HWND parent = nullptr;
        HWND edit = nullptr;
        RECT box{};         // outer visual rect in parent client coords
        bool hovered = false;
        bool focused = false;
    };
    std::vector<InputFieldBox> inputBoxes;

    // Settings layout (computed per DPI)
    struct SettingsLayout {
        int clientW = 0;
        int clientH = 0;
        int footerTop = 0;
        RECT frame1{}, panel1{};
        RECT frame2{}, panel2{};
        RECT frame3{}, panel3{};
        struct PermissionBadgeVisual {
            std::wstring label;
            lumiere_permissions_ui::Status status;
            RECT frame{};
        };
        std::vector<PermissionBadgeVisual> permissionBadges;
        RECT lblProvider{}, selProvider{};
        RECT lblBaseURL{}, boxBaseURL{};
        RECT lblModel{}, boxModel{}, lblApiKey{}, boxApiKey{};
        RECT rowShareDecision{}, swShareDecision{}, rowVision{}, swVision{};
        RECT statusSlot{};
        RECT rowStt{}, swStt{};
        RECT lblSttModel{}, boxSttModel{};
        RECT rowPersonalWords{}, boxPersonalWords{};
        RECT rowAzure{}, boxAzureRegion{}, boxAzureKey{}, listAzureVoice{}, swAzure{};
        RECT rowAzureStt{}, swAzureStt{};
        RECT rowWhisperLocal{}, listWhisperModel{}, boxWhisperDir{};
        RECT rowSilent{}, swSilent{}, replySizeLabel{}, replySizeList{};
        RECT rowBrowserHistory{}, swBrowserHistory{};
        RECT speechLanguageLabel{}, speechLanguageList{}, sapiVoiceLabel{}, sapiVoiceList{};
        RECT interfaceLanguageLabel{}, interfaceLanguageList{}, interfaceLanguagePending{};
        RECT themeLabel{}, themeList{};
        RECT rowLowersSound{}, swLowersSound{};
        RECT btnTest{}, btnGo{}, btnClose{}, btnSave{};
    };
    SettingsLayout settingsLayout;

    // Settings window fonts (HFONT, created in relayoutSettings)
    HFONT setFontTitle = nullptr;
    HFONT setFontHeading = nullptr;
    HFONT setFontLabel = nullptr;
    HFONT setFontBody = nullptr;
    HFONT setFontSmall = nullptr;
    HFONT setFontMono = nullptr;
    HFONT setFontEdit = nullptr;

    // GDI+
    ULONG_PTR gdiplusToken = 0;
};

// Window procedures run on their own UI thread; never publish an engine pointer to input threads.
thread_local UiEngine* g_engine = nullptr;
std::mutex g_inputHostLock;
struct InputHostAddress { HWND window = nullptr; DWORD thread = 0; UINT_PTR cookie = 0; };
InputHostAddress g_inputHost;
std::atomic<UINT_PTR> g_nextCookie{1};
HWND hostWindow(const UiEngine* e) { return e ? e->hostHwnd.load() : nullptr; }
// Live-engine registry: the ACK export can retain an engine without
// dereferencing a possibly-stale handle, so it is safe against stop.
std::mutex g_engineRegistryMutex;
std::unordered_set<UiEngine*> g_engineRegistry;
bool retainRegisteredEngine(UiEngine* e) {
    if (!e) return false;
    std::lock_guard<std::mutex> lock(g_engineRegistryMutex);
    if (!g_engineRegistry.count(e)) return false;
    e->owners.fetch_add(1);
    return true;
}

void releaseEngine(UiEngine* e) {
    if (e->owners.fetch_sub(1) != 1) return;
    if (e->readyEvent) CloseHandle(e->readyEvent);
    if (e->releaseContext) e->releaseContext(e->callbackContext);
    delete e;
}
void requestStop(UiEngine* e) {
    if (e->stopRequested.exchange(true)) return;
    e->micGate->allow(false);
    const DWORD id = e->threadId.load();
    if (id) PostThreadMessageW(id, WM_QUIT, 0, 0);
}

GlassDensity readGlassDensity() {
    DWORD value=0,bytes=sizeof(value);
    // No registry key is created when the UI starts. Unknown/missing values use the original glass.
    if (RegGetValueW(HKEY_CURRENT_USER,kAppearanceKey,kGlassDensityValue,RRF_RT_REG_DWORD,
        nullptr,&value,&bytes)!=ERROR_SUCCESS || bytes!=sizeof(value) || value>static_cast<DWORD>(GlassDensity::opaque))
        return GlassDensity::original;
    return static_cast<GlassDensity>(value);
}

bool writeGlassDensity(GlassDensity density) {
    // Called only for an explicitly selected native appearance menu command.
    HKEY key=nullptr;
    const DWORD value=static_cast<DWORD>(density);
    if (value>static_cast<DWORD>(GlassDensity::opaque)) return false;
    if (RegCreateKeyExW(HKEY_CURRENT_USER,kAppearanceKey,0,nullptr,REG_OPTION_NON_VOLATILE,
        KEY_SET_VALUE,nullptr,&key,nullptr)!=ERROR_SUCCESS) return false;
    const LONG result=RegSetValueExW(key,kGlassDensityValue,0,REG_DWORD,
        reinterpret_cast<const BYTE*>(&value),sizeof(value));
    RegCloseKey(key);
    return result==ERROR_SUCCESS;
}

BarTheme readBarTheme() {
    DWORD value=0,bytes=sizeof(value);
    if (RegGetValueW(HKEY_CURRENT_USER,kAppearanceKey,kBarThemeValue,RRF_RT_REG_DWORD,
        nullptr,&value,&bytes)!=ERROR_SUCCESS || bytes!=sizeof(value) || value>static_cast<DWORD>(BarTheme::interfaceTheme))
        return BarTheme::interfaceTheme;
    return static_cast<BarTheme>(value);
}

bool writeBarTheme(BarTheme theme) {
    // Change only our own HKCU appearance value, only on the explicit theme command.
    HKEY key=nullptr;
    const DWORD value=static_cast<DWORD>(theme);
    if (value>static_cast<DWORD>(BarTheme::interfaceTheme)) return false;
    if (RegCreateKeyExW(HKEY_CURRENT_USER,kAppearanceKey,0,nullptr,REG_OPTION_NON_VOLATILE,
        KEY_SET_VALUE,nullptr,&key,nullptr)!=ERROR_SUCCESS) return false;
    const LONG result=RegSetValueExW(key,kBarThemeValue,0,REG_DWORD,
        reinterpret_cast<const BYTE*>(&value),sizeof(value));
    RegCloseKey(key);
    return result==ERROR_SUCCESS;
}

lumiere_reply_contrast::Presentation readReplyPresentation() {
    DWORD value=0,bytes=sizeof(value);
    if (RegGetValueW(HKEY_CURRENT_USER,kAppearanceKey,kReplyPresentationValue,RRF_RT_REG_DWORD,
        nullptr,&value,&bytes)!=ERROR_SUCCESS || bytes!=sizeof(value) || value>1)
        return lumiere_reply_contrast::Presentation::panel;
    return static_cast<lumiere_reply_contrast::Presentation>(value);
}
bool writeReplyPresentation(lumiere_reply_contrast::Presentation mode) {
    HKEY key=nullptr; const DWORD value=static_cast<DWORD>(mode);
    if (value>1 || RegCreateKeyExW(HKEY_CURRENT_USER,kAppearanceKey,0,nullptr,REG_OPTION_NON_VOLATILE,
        KEY_SET_VALUE,nullptr,&key,nullptr)!=ERROR_SUCCESS) return false;
    const LONG result=RegSetValueExW(key,kReplyPresentationValue,0,REG_DWORD,
        reinterpret_cast<const BYTE*>(&value),sizeof(value));
    RegCloseKey(key); return result==ERROR_SUCCESS;
}

int readReplyFontSize() {
    DWORD value=0,bytes=sizeof(value);
    if(RegGetValueW(HKEY_CURRENT_USER,kAppearanceKey,kReplyFontSizeValue,RRF_RT_REG_DWORD,
      nullptr,&value,&bytes)!=ERROR_SUCCESS || bytes!=sizeof(value)||value>4) return 0;
    return static_cast<int>(value);
}
bool writeReplyFontSize(int choice) {
    if(!lumiere_reply_reading::validTextSize(choice)) return false;
    HKEY key=nullptr; DWORD value=static_cast<DWORD>(choice);
    if(RegCreateKeyExW(HKEY_CURRENT_USER,kAppearanceKey,0,nullptr,REG_OPTION_NON_VOLATILE,KEY_SET_VALUE,nullptr,&key,nullptr)!=ERROR_SUCCESS) return false;
    LONG result=RegSetValueExW(key,kReplyFontSizeValue,0,REG_DWORD,reinterpret_cast<const BYTE*>(&value),sizeof(value));
    RegCloseKey(key);return result==ERROR_SUCCESS;
}
const wchar_t* replyFontChoiceLabel(int choice) {
    static const wchar_t* smaller[7][2]={
      {L"Muito pequeno",L"Pequeno"},{L"Very small",L"Small"},{L"Muy pequeño",L"Pequeño"},
      {L"Très petit",L"Petit"},{L"Sehr klein",L"Klein"},{L"極小",L"小"},{L"超小",L"小"}};
    const int lang=lumiere_interface::languageIndex();
    if(choice==3||choice==4)return smaller[lang>=0&&lang<7?lang:0][choice==3?1:0];
    return lumiere_interface::text(choice==1?"r11.reply.size-large":choice==2?"r11.reply.size-very-large":"r11.reply.size-normal");
}
lumiere_themes::ThemeId readUiTheme() {
    DWORD value=0,bytes=sizeof(value);
    if (RegGetValueW(HKEY_CURRENT_USER,kAppearanceKey,kUiThemeValue,RRF_RT_REG_DWORD,
        nullptr,&value,&bytes)!=ERROR_SUCCESS || bytes!=sizeof(value))
        return lumiere_themes::kDefaultTheme;
    return lumiere_themes::themeFromIndex(static_cast<long long>(value));
}
bool writeUiTheme(lumiere_themes::ThemeId theme) {
    HKEY key=nullptr; const DWORD value=static_cast<DWORD>(theme);
    if (value>=static_cast<DWORD>(lumiere_themes::kThemeCount)) return false;
    if (RegCreateKeyExW(HKEY_CURRENT_USER,kAppearanceKey,0,nullptr,REG_OPTION_NON_VOLATILE,
        KEY_SET_VALUE,nullptr,&key,nullptr)!=ERROR_SUCCESS) return false;
    const LONG result=RegSetValueExW(key,kUiThemeValue,0,REG_DWORD,
        reinterpret_cast<const BYTE*>(&value),sizeof(value));
    RegCloseKey(key); return result==ERROR_SUCCESS;
}
const lumiere_themes::Theme& activeTheme(const UiEngine* e) {
    return lumiere_themes::themeById(e ? e->uiTheme : lumiere_themes::kDefaultTheme);
}
bool lightBarTheme(const UiEngine* e) {
    return e && !e->contrastPill && ((e->barTheme==BarTheme::interfaceTheme &&
        lumiere_themes::luminance(activeTheme(e).background)>0.45) || e->barTheme==BarTheme::light ||
        (e->barTheme==BarTheme::system && e->windowsLightTheme));
}

// High contrast still uses the system colours directly. New light palette only;
// none of the established dark palette, settings or confirmation colours change.
constexpr COLORREF kLightBarBg = RGB(245,245,249);
constexpr COLORREF kLightBarFg = RGB(24,25,30);
constexpr COLORREF kLightBarSecondary = RGB(39,44,55);
constexpr COLORREF kLightBarMuted = RGB(52,56,66);
constexpr COLORREF kLightBarBorder = RGB(105,111,125);
constexpr COLORREF kLightBarMotion = RGB(22,70,102);

COLORREF barSurface(const UiEngine* e) {
    if (e && e->contrastPill) return GetSysColor(COLOR_WINDOW);
    if (e && e->barTheme!=BarTheme::interfaceTheme) return lightBarTheme(e) ? kLightBarBg : coss::kPillBg;
    return static_cast<COLORREF>(activeTheme(e).background.colorRef());
}

COLORREF barText(const UiEngine* e, bool secondary=false) {
    if (e && e->contrastPill) return GetSysColor(COLOR_WINDOWTEXT);
    if (e && e->barTheme!=BarTheme::interfaceTheme) {
        if (lightBarTheme(e)) return secondary ? kLightBarSecondary : kLightBarFg;
        return secondary ? coss::kFgSecondary : coss::kFg;
    }
    const auto& t = activeTheme(e);
    return static_cast<COLORREF>((secondary ? t.secondary : t.foreground).colorRef());
}

BYTE barAlpha(const UiEngine* e, int legacy) {
    if (!e || e->barTheme!=BarTheme::interfaceTheme) return static_cast<BYTE>(legacy);
    const int floorAlpha=(activeTheme(e).minOpacityPercent*255+99)/100;
    return static_cast<BYTE>((std::max)(legacy,floorAlpha));
}

void refreshEffectiveGlass(UiEngine* e) {
    e->allowGlass=e->systemAllowsGlass && e->glassDensity!=GlassDensity::opaque;
}

void readVisualPreferences(UiEngine* e) {
    BOOL animate = FALSE, composition = FALSE;
    HIGHCONTRASTW hc{}; hc.cbSize = sizeof(hc);
    const bool readContrast = SystemParametersInfoW(SPI_GETHIGHCONTRAST, sizeof(hc), &hc, 0) != FALSE;
    e->contrastPill = !readContrast || (hc.dwFlags & HCF_HIGHCONTRASTON) != 0;
    e->animatePill = !e->contrastPill && SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &animate, 0) && animate;
    DWORD setting = 1, bytes = sizeof(setting);
    const LONG read = RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
        L"EnableTransparency", RRF_RT_REG_DWORD, nullptr, &setting, &bytes);
    e->systemAllowsGlass = !e->contrastPill && SUCCEEDED(DwmIsCompositionEnabled(&composition)) && composition
                 && ((read == ERROR_FILE_NOT_FOUND) || (read == ERROR_SUCCESS && setting != 0));
    e->glassDensity=readGlassDensity();
    e->barTheme=readBarTheme();
    e->uiTheme=readUiTheme();
    e->replyPresentation=readReplyPresentation();
    e->preferredAnswerTextSize=readReplyFontSize();
    if (!e->answerVisible) e->answerTextSize=e->preferredAnswerTextSize;
    DWORD useLight=0,lightBytes=sizeof(useLight);
    // Do not change the Windows theme. An unavailable or malformed value is dark.
    e->windowsLightTheme=RegGetValueW(HKEY_CURRENT_USER,L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
        L"AppsUseLightTheme",RRF_RT_REG_DWORD,nullptr,&useLight,&lightBytes)==ERROR_SUCCESS
        && lightBytes==sizeof(useLight) && useLight==1;
    refreshEffectiveGlass(e);
}

void applySettingsOpacity(UiEngine* e) {
    // Use real compositor alpha on the window, not a screenshot of the desktop.
    // Text and input fields stay close to opaque; fail back to a normal HWND.
    if (!e->settingsHwnd) return;
    LONG_PTR style = GetWindowLongPtrW(e->settingsHwnd, GWL_EXSTYLE);
    if (e->allowGlass) {
        if (!(style & WS_EX_LAYERED)) SetWindowLongPtrW(e->settingsHwnd, GWL_EXSTYLE, style | WS_EX_LAYERED);
        const int floorPct=lumiere_themes::clampOpacityPercent(activeTheme(e),0);
        const BYTE alpha=static_cast<BYTE>(max(e->glassDensity==GlassDensity::dense ? 240 : 222, (floorPct*255+99)/100));
        if (SetLayeredWindowAttributes(e->settingsHwnd, 0, alpha, LWA_ALPHA)) return;
    }
    SetWindowLongPtrW(e->settingsHwnd, GWL_EXSTYLE, style & ~static_cast<LONG_PTR>(WS_EX_LAYERED));
    RedrawWindow(e->settingsHwnd, nullptr, nullptr, RDW_ERASE | RDW_FRAME | RDW_INVALIDATE | RDW_ALLCHILDREN);
}

HMONITOR activeMonitor(HWND anchor = nullptr) {
    HWND window = anchor ? anchor : GetForegroundWindow();
    if (window) return MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST);
    POINT pointer{};
    if (GetCursorPos(&pointer)) return MonitorFromPoint(pointer, MONITOR_DEFAULTTONEAREST);
    return MonitorFromPoint(POINT{0, 0}, MONITOR_DEFAULTTOPRIMARY);
}

RECT monitorWorkArea(HMONITOR monitor) {
    MONITORINFO info{};
    info.cbSize = sizeof(info);
    if (monitor && GetMonitorInfoW(monitor, &info)) return info.rcWork;
    RECT work{};
    if (!SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0))
        work = {0, 0, GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN)};
    return work;
}

// ---------------------------------------------------------------------------
// Small helpers
// ---------------------------------------------------------------------------

std::wstring wideFromUtf8(const char* text) {
    if (!text || !*text) return {};
    int needed = MultiByteToWideChar(CP_UTF8, 0, text, -1, nullptr, 0);
    if (needed <= 0) return {};
    std::wstring out(static_cast<size_t>(needed), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, text, -1, out.data(), needed);
    out.resize(static_cast<size_t>(needed - 1));
    return out;
}

std::string utf8FromWide(const std::wstring& text) {
    if (text.empty()) return {};
    int needed = WideCharToMultiByte(CP_UTF8, 0, text.c_str(), -1, nullptr, 0, nullptr, nullptr);
    if (needed <= 0) return {};
    std::string out(static_cast<size_t>(needed), '\0');
    WideCharToMultiByte(CP_UTF8, 0, text.c_str(), -1, out.data(), needed, nullptr, nullptr);
    out.resize(static_cast<size_t>(needed - 1));
    return out;
}

std::wstring wideFromUtf8(const std::string& text) {
    return wideFromUtf8(text.c_str());
}

// Interface-language text only. This never selects STT/TTS, speech grammar,
// provider wire names, parser tokens or global shortcuts.
const wchar_t* uiText(const char* id) { return lumiere_interface::text(id); }
const wchar_t* uiTextFor(const char* id, int index) {
    return lumiere_interface::textFor(id, index);
}
std::string uiTextUtf8(const char* id) { return utf8FromWide(uiText(id)); }

void relabelSettingsStatus(UiEngine* e) {
    if (e->settingsStatusCaption.nativeID) {
        e->settingsStatusText=uiTextUtf8(e->settingsStatusCaption.nativeID);
    } else if (const auto* label=e->settingsStatusCaption.variant(lumiere_interface::languageIndex())) {
        e->settingsStatusText=*label;
    }
    // No descriptor: an opaque message stays exactly as provided.
}
// Decimal separator for native numeric presentation (microphone level).
const wchar_t* uiDecimalSeparator() {
    const int index = lumiere_interface::languageIndex();
    return index == 1 || index >= 5 ? L"." : L",";
}

struct GuideWindowCount { DWORD pid; HWND only; unsigned count = 0; };
static BOOL CALLBACK countGuideWindow(HWND hwnd, LPARAM raw) {
    auto& count = *reinterpret_cast<GuideWindowCount*>(raw);
    DWORD pid = 0; RECT r{};
    if (GetWindowThreadProcessId(hwnd, &pid) && pid == count.pid && IsWindowVisible(hwnd)
        && !IsIconic(hwnd) && GetWindowRect(hwnd, &r) && r.right > r.left && r.bottom > r.top) {
        ++count.count;
        if (hwnd != count.only || count.count != 1) { count.count = 2; return FALSE; }
    }
    return TRUE;
}
static lumiere_guide_scope foregroundGuideScope(bool verifyUnique = false) {
    lumiere_guide_scope scope{};
    HWND hwnd = GetForegroundWindow();
    DWORD pid = 0; RECT r{};
    if (!hwnd || !GetWindowThreadProcessId(hwnd, &pid) || !pid || pid == GetCurrentProcessId()
        || !IsWindowVisible(hwnd) || IsIconic(hwnd) || !GetWindowRect(hwnd, &r)
        || r.left >= r.right || r.top >= r.bottom) return {};
    if (verifyUnique) {
        // Preserve the scoped reader's one-visible-window rule. This only
        // checks identities/geometry: never inspect another window's title.
        GuideWindowCount count{pid, hwnd};
        if (!EnumWindows(countGuideWindow, reinterpret_cast<LPARAM>(&count)) || count.count != 1
            || GetForegroundWindow() != hwnd) return {};
    }
    scope.window = reinterpret_cast<uintptr_t>(hwnd); scope.pid = pid;
    scope.left = r.left; scope.top = r.top; scope.right = r.right; scope.bottom = r.bottom;
    return scope;
}
static bool sameGuideScope(const lumiere_guide_scope& a, const lumiere_guide_scope& b) {
    return a.window && a.window == b.window && a.pid == b.pid && a.left == b.left && a.top == b.top
        && a.right == b.right && a.bottom == b.bottom;
}
static void hideLocalGuide(UiEngine* e) {
    if (!e->shownGuide) return;
    e->shownGuide = 0; e->guideExpiresAt = 0; e->hlVisible = false;
    if (e->highlightHwnd) {
        KillTimer(e->highlightHwnd, IDT_LOCAL_GUIDE);
        ShowWindow(e->highlightHwnd, SW_HIDE);
        SetWindowTextW(e->highlightHwnd, L"");
    }
}
static void retireLocalGuide(UiEngine* e) {
    hideLocalGuide(e);
    std::lock_guard<std::mutex> lock(e->guideLock);
    e->guideTicket = 0; e->admittedGuide = {}; e->guideIssuedAt = 0;
}
void fenceObjective(UiEngine* e);
void hideAnswer(UiEngine* e);
void retireManagedVisual(UiEngine* e);
void revokeVisualMarkEpoch(UiEngine* e);
void refreshObjective(UiEngine* e);
// The microphone dialog is defined below the native controls' helpers.
void endMicrophoneCheck(UiEngine* e,const wchar_t* text);
void cancelPtt(UiEngine* e,bool erase);
bool approvalMessageSourceAllowed(bool pointer, int* physicalDevice=nullptr);

// Do not remove the pill or its physical Stop/decision controls when old
// words become obsolete. Retire only the content owned by the earlier reply.
void clearScopedPillText(UiEngine* e) {
    if (!e->pillReplyAdmission) return;
    e->pillReplyAdmission=0;
    if (e->pillState==4) return; // the physical confirmation owns its own content
    e->pillTitle.clear(); e->pillDetail.clear();
    if (e->pillState==6 || e->pillState==7) e->pillHolding=false;
    if (e->sessionAvailable && e->pillVisible.load()) refreshObjective(e);
}

void retireReplyPresentation(UiEngine* engine) {
    if (!engine) return;
    engine->answerAdmission.store(0); // revoke queued/device speech before the Swift callback
    engine->replyLatency.closeControl(); // new gesture/Stop cannot borrow old diagnostic permission
    const auto epoch=engine->answerEpoch.load();
    if (epoch!=UINT64_MAX) engine->answerEpoch.store(epoch+1);
    engine->answerTurnGeneration=0;
    engine->answerPolicy=0;
    engine->answerOpen=false;
    revokeVisualMarkEpoch(engine);
    retireManagedVisual(engine); // native user boundary, before the Swift callback
    hideAnswer(engine); // no old reply through Stop/new request/configuration/session boundaries
    clearScopedPillText(engine);
}

void fireAction(UiEngine* engine, int actionId, const char* payload) {
    const bool fences=engine && microphoneActionInvalidates(actionId,actionId==16 && payload && std::strcmp(payload,"0")==0);
    MicrophoneActionFence admission(fences ? engine->micGate : nullptr);
    if (fences) {
        // Synchronous cancellation on the UI thread, before the Swift action
        // is enqueued (Stop also works when there is no active coordinator).
        cancelPtt(engine,true);
        endMicrophoneCheck(engine,uiText("74ca3efc5909b510"));
    }
    if (!engine || engine->stopRequested.load() || !engine->callback) return;
    if (actionId == 7 || actionId == 8 || actionId == 9 || actionId == 12 || actionId == 13) {
        retireLocalGuide(engine);
        engine->guideOrigin = {};
    }
    if (actionId == 1 || actionId == 5 || actionId == 6 || actionId == 7 || actionId == 8 ||
        actionId == 9 || actionId == 10 || actionId == 12 || (actionId == 16 && payload && std::strcmp(payload,"0")==0)) {
        retireReplyPresentation(engine);
    }
    if (actionId == 1 || actionId == 5 || actionId == 6) fenceObjective(engine);
    if (actionId == 6) {
        const auto ticket = engine->sessionAvailable && payload && std::strcmp(payload,"direct-gesture")==0
            ? engine->objective.admitText() : 0;
        const bool replyOnly=engine->sessionAvailable && !ticket;
        const auto replyTicket=replyOnly ? engine->objective.reserveReplyOnly() : ticket;
        engine->answerOpen=engine->sessionAvailable && replyTicket; engine->answerAdmission=replyTicket;
        if (!replyTicket) return; // unavailable/exhausted: never fall back to an unscoped result
        const auto value=replyOnly ? "read:"+std::to_string(replyTicket) : std::to_string(ticket);
        engine->callback(actionId,value.c_str(),engine->callbackContext);
        return;
    }
    if (actionId == 5) {
        // Mint the one-shot ticket here on the UI thread, before the async
        // Swift admission. A callback arriving after Stop must carry its old ticket.
        const auto ticket = engine->sessionAvailable ? engine->objective.admitText() : 0;
        if (!ticket) return;
        engine->answerOpen=engine->sessionAvailable; engine->answerAdmission=ticket;
        engine->replyLatency.issueControl(ticket); // explicit typed local generation zero only
        {
            std::lock_guard<std::mutex> lock(engine->guideLock);
            engine->admittedGuide = engine->guideOrigin; engine->guideOrigin = {};
            engine->guideTicket = ticket; engine->guideIssuedAt = GetTickCount64();
        }
        const std::string admitted = std::to_string(ticket) + ":" + (payload ? payload : "");
        engine->callback(actionId, admitted.c_str(), engine->callbackContext);
        return;
    }
    engine->callback(actionId, payload ? payload : "", engine->callbackContext);
}

// Returns false only when the command was not queued (stopping, or the
// queue allocation failed). A queued command retains the engine until it
// runs or is discarded at teardown. If the host window does not exist yet
// the command stays queued and uiThreadProc drains after creating it; if
// PostMessage fails, a thread message is the fallback wake-up.
bool postCommand(UiEngine* engine, std::function<void()> command) {
    if (!engine || engine->stopRequested.load()) return false;
    engine->owners.fetch_add(1);
    try {
        std::lock_guard<std::mutex> lock(engine->queueMutex);
        engine->queue.push_back([engine, command = std::move(command)]() mutable {
            struct Release { UiEngine* e; ~Release() { releaseEngine(e); } } release{engine};
            command();
        });
    } catch (...) {
        releaseEngine(engine);
        return false;
    }
    const HWND host = hostWindow(engine);
    if (host && PostMessageW(host, WM_APP_DRAIN, 0, 0)) return true;
    const DWORD thread = engine->threadId.load();
    if (thread && PostThreadMessageW(thread, WM_APP_DRAIN, 0, 0)) return true;
    // No wake-up could be delivered. If the UI thread has not created the
    // host yet, the queued command is still safe: creation drains the queue.
    // Otherwise report failure so callers (the ACK mailbox) can roll back
    // their scheduled flag and retry on the next confirmation.
    return !host && !thread;
}

void drainCommandQueue(UiEngine* e) {
    if (!e) return;
    std::vector<std::function<void()>> commands;
    {
        std::lock_guard<std::mutex> lock(e->queueMutex);
        commands.swap(e->queue);
    }
    // After stop, queued work is discarded (releasing its retentions),
    // never executed against a tearing-down engine.
    if (e->stopRequested.load()) return;
    for (auto& command : commands) command();
}

// ---------------------------------------------------------------------------
// DPI scaling
// ---------------------------------------------------------------------------

UINT dpiForWindow(HWND hwnd) {
    if (hwnd) {
        UINT dpi = GetDpiForWindow(hwnd);
        if (dpi != 0) return dpi;
    }
    HDC dc = GetDC(nullptr);
    int dpi = dc ? GetDeviceCaps(dc, LOGPIXELSX) : 96;
    if (dc) ReleaseDC(nullptr, dc);
    return dpi ? static_cast<UINT>(dpi) : 96;
}

int S(HWND hwnd, int px) {
    return MulDiv(px, static_cast<int>(dpiForWindow(hwnd)), 96);
}

float S(HWND hwnd, float px) {
    return px * static_cast<float>(dpiForWindow(hwnd)) / 96.0f;
}

// ---------------------------------------------------------------------------
// Flat JSON helpers (string/bool values only)
// ---------------------------------------------------------------------------

std::string jsonEscape(const std::string& value) {
    std::string out;
    out.reserve(value.size() + 8);
    for (char c : value) {
        switch (c) {
        case '"': out += "\\\""; break;
        case '\\': out += "\\\\"; break;
        case '\n': out += "\\n"; break;
        case '\r': out += "\\r"; break;
        case '\t': out += "\\t"; break;
        default:
            if (static_cast<unsigned char>(c) < 0x20) {
                char buf[8];
                snprintf(buf, sizeof(buf), "\\u%04x", c);
                out += buf;
            } else {
                out += c;
            }
        }
    }
    return out;
}

size_t jsonFindKey(const std::string& json, const std::string& key, size_t from = 0) {
    std::string needle = "\"" + key + "\"";
    return json.find(needle, from);
}

std::string jsonGetString(const std::string& json, const std::string& key, const std::string& fallback) {
    size_t pos = jsonFindKey(json, key);
    if (pos == std::string::npos) return fallback;
    pos = json.find(':', pos + key.size() + 2);
    if (pos == std::string::npos) return fallback;
    ++pos;
    while (pos < json.size() && (json[pos] == ' ' || json[pos] == '\t' || json[pos] == '\n' || json[pos] == '\r')) ++pos;
    if (pos >= json.size() || json[pos] != '"') return fallback;
    ++pos;
    std::string out;
    while (pos < json.size()) {
        char c = json[pos++];
        if (c == '"') break;
        if (c == '\\' && pos < json.size()) {
            char esc = json[pos++];
            switch (esc) {
            case 'n': out += '\n'; break;
            case 'r': out += '\r'; break;
            case 't': out += '\t'; break;
            case '"': out += '"'; break;
            case '\\': out += '\\'; break;
            case '/': out += '/'; break;
            case 'u':
                if (pos + 4 <= json.size()) {
                    unsigned code = 0;
                    for (int i = 0; i < 4; ++i) {
                        char h = json[pos++];
                        code <<= 4;
                        if (h >= '0' && h <= '9') code += h - '0';
                        else if (h >= 'a' && h <= 'f') code += h - 'a' + 10;
                        else if (h >= 'A' && h <= 'F') code += h - 'A' + 10;
                    }
                    if (code < 0x80) {
                        out += static_cast<char>(code);
                    } else if (code < 0x800) {
                        out += static_cast<char>(0xC0 | (code >> 6));
                        out += static_cast<char>(0x80 | (code & 0x3F));
                    } else {
                        out += static_cast<char>(0xE0 | (code >> 12));
                        out += static_cast<char>(0x80 | ((code >> 6) & 0x3F));
                        out += static_cast<char>(0x80 | (code & 0x3F));
                    }
                }
                break;
            default: out += esc; break;
            }
        } else {
            out += c;
        }
    }
    return out;
}

bool jsonGetBool(const std::string& json, const std::string& key, bool fallback) {
    size_t pos = jsonFindKey(json, key);
    if (pos == std::string::npos) return fallback;
    pos = json.find(':', pos + key.size() + 2);
    if (pos == std::string::npos) return fallback;
    pos = json.find_first_not_of(" \t\n\r", pos + 1);
    if (pos == std::string::npos) return fallback;
    if (json.compare(pos, 4, "true") == 0) return true;
    if (json.compare(pos, 5, "false") == 0) return false;
    return fallback;
}

// SAPI metadata is the only settings array. A top-level field scan and a
// bounded, strict string/object decoder avoid treating a voice name as a key.
void skipJsonSpace(const std::string& json,size_t& pos) {
    while (pos < json.size() && (json[pos]==' ' || json[pos]=='\t' || json[pos]=='\r' || json[pos]=='\n')) ++pos;
}

size_t topJsonMember(const std::string& json,const std::string& key) {
    int depth = 0;
    for (size_t i=0;i<json.size();) {
        char c=json[i++];
        if (c=='{' || c=='[') { ++depth; continue; }
        if (c=='}' || c==']') { if (--depth<0) return std::string::npos; continue; }
        if (c!='"') continue;
        const size_t start=i;
        bool closed=false;
        while(i<json.size()) {
            if(json[i]=='\\') { if(++i==json.size()) return std::string::npos; ++i; }
            else if(json[i++]=='"') { closed=true; break; }
        }
        if(!closed) return std::string::npos;
        const size_t end=i-1;
        if(depth!=1 || end-start!=key.size() || json.compare(start,end-start,key)!=0) continue;
        size_t pos=i; skipJsonSpace(json,pos);
        if(pos<json.size() && json[pos]==':') { ++pos; skipJsonSpace(json,pos); return pos; }
    }
    return std::string::npos;
}

bool takeJsonChar(const std::string& json,size_t& pos,char expected) {
    if(pos==std::string::npos) return false;
    skipJsonSpace(json,pos);
    if(pos>=json.size() || json[pos]!=expected) return false;
    ++pos; return true;
}

bool readJsonHex4(const std::string& json,size_t& pos,unsigned& code) {
    if(pos>json.size() || json.size()-pos<4) return false;
    code=0;
    for(int i=0;i<4;++i) {
        char c=json[pos++]; code <<= 4;
        if(c>='0' && c<='9') code+=c-'0';
        else if(c>='a' && c<='f') code+=c-'a'+10;
        else if(c>='A' && c<='F') code+=c-'A'+10;
        else return false;
    }
    return true;
}

void appendJsonScalar(std::string& out,unsigned code) {
    if(code<0x80) out+=static_cast<char>(code);
    else if(code<0x800) { out+=static_cast<char>(0xc0|(code>>6)); out+=static_cast<char>(0x80|(code&63)); }
    else if(code<0x10000) { out+=static_cast<char>(0xe0|(code>>12)); out+=static_cast<char>(0x80|((code>>6)&63)); out+=static_cast<char>(0x80|(code&63)); }
    else { out+=static_cast<char>(0xf0|(code>>18)); out+=static_cast<char>(0x80|((code>>12)&63));
           out+=static_cast<char>(0x80|((code>>6)&63)); out+=static_cast<char>(0x80|(code&63)); }
}

bool readVoiceJsonString(const std::string& json,size_t& pos,std::string& out,size_t limit) {
    out.clear();
    if(!takeJsonChar(json,pos,'"')) return false;
    while(pos<json.size()) {
        unsigned char c=static_cast<unsigned char>(json[pos++]);
        if(c=='"') {
            if(out.empty()) return true;
            for(unsigned char b:out) if(b<0x20 || b==0x7f) return false;
            return MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,out.data(),static_cast<int>(out.size()),nullptr,0)>0;
        }
        if(c<0x20) return false;
        if(c!='\\') out+=static_cast<char>(c);
        else {
            if(pos>=json.size()) return false;
            const char esc=json[pos++];
            if(esc=='"' || esc=='\\' || esc=='/') out+=esc;
            else if(esc=='u') {
                unsigned code=0;
                if(!readJsonHex4(json,pos,code)) return false;
                if(code>=0xd800 && code<=0xdbff) {
                    unsigned low=0;
                    if(json.size()-pos<2 || json[pos]!='\\' || json[pos+1]!='u') return false;
                    pos+=2;
                    if(!readJsonHex4(json,pos,low) || low<0xdc00 || low>0xdfff) return false;
                    code=0x10000+((code-0xd800)<<10)+(low-0xdc00);
                } else if(code>=0xdc00 && code<=0xdfff) return false;
                appendJsonScalar(out,code);
            } else return false; // Names/IDs cannot contain escaped control characters.
        }
        if(out.size()>limit) return false;
    }
    return false;
}

struct SapiVoiceMetadata { std::string id,name; };
bool parseSapiMetadata(const std::string& json,std::vector<SapiVoiceMetadata>& output) {
    output.clear();
    size_t pos=topJsonMember(json,"sapiPortugalVoices");
    if(!takeJsonChar(json,pos,'[')) return false;
    skipJsonSpace(json,pos);
    if(pos<json.size() && json[pos]==']') return true;
    std::vector<SapiVoiceMetadata> list;
    while(list.size()<256) {
        if(!takeJsonChar(json,pos,'{')) return false;
        SapiVoiceMetadata item;
        for(int i=0;i<2;++i) {
            if(i && !takeJsonChar(json,pos,',')) return false;
            std::string field;
            if(!readVoiceJsonString(json,pos,field,16) || !takeJsonChar(json,pos,':')) return false;
            if(field=="id" && item.id.empty()) {
                if(!readVoiceJsonString(json,pos,item.id,2048) || item.id.empty()) return false;
            } else if(field=="name" && item.name.empty()) {
                if(!readVoiceJsonString(json,pos,item.name,512) || item.name.empty()) return false;
            } else return false;
        }
        if(!takeJsonChar(json,pos,'}') || item.id.empty() || item.name.empty()) return false;
        for(const auto& old:list) if(old.id==item.id) return false;
        list.push_back(std::move(item));
        skipJsonSpace(json,pos);
        if(pos<json.size() && json[pos]==']') { output=std::move(list); return true; }
        if(!takeJsonChar(json,pos,',')) return false;
    }
    return false;
}

// ---------------------------------------------------------------------------
// GDI+ drawing helpers
// ---------------------------------------------------------------------------

using namespace Gdiplus;

struct LayeredSurface {
    HDC screenDC = nullptr;
    HDC memDC = nullptr;
    HBITMAP dib = nullptr;
    HGDIOBJ originalBitmap = nullptr;
    LayeredSurface() = default;
    LayeredSurface(const LayeredSurface&) = delete;
    LayeredSurface& operator=(const LayeredSurface&) = delete;
    ~LayeredSurface() { destroy(); }
    void* bits = nullptr;
    int width = 0;
    int height = 0;

    bool create(int w, int h) {
        destroy();
        if (w <= 0 || h <= 0 || w > 0x7fffffff / 4) return false;
        width = w;
        height = h;
        screenDC = GetDC(nullptr);
        if (!screenDC) return false;
        memDC = CreateCompatibleDC(screenDC);
        if (!memDC) { releaseDC(); return false; }
        // The masks describe the byte layout of the DIB, not alpha premultiplication.
        // Each renderer explicitly wraps those bytes as PixelFormat32bppPARGB.
        BITMAPV4HEADER bmi{};
        bmi.bV4Size = sizeof(BITMAPV4HEADER);
        bmi.bV4Width = w;
        bmi.bV4Height = -h; // top-down
        bmi.bV4Planes = 1;
        bmi.bV4BitCount = 32;
        bmi.bV4V4Compression = BI_BITFIELDS;
        bmi.bV4RedMask = 0x00FF0000;
        bmi.bV4GreenMask = 0x0000FF00;
        bmi.bV4BlueMask = 0x000000FF;
        bmi.bV4AlphaMask = 0xFF000000;
        bmi.bV4CSType = LCS_sRGB;
        dib = CreateDIBSection(memDC, reinterpret_cast<BITMAPINFO*>(&bmi), DIB_RGB_COLORS, &bits, nullptr, 0);
        if (!dib || !bits) { destroy(); return false; }
        // Zero -> fully transparent.
        memset(bits, 0, static_cast<size_t>(w) * h * 4);
        originalBitmap = SelectObject(memDC, dib);
        if (!originalBitmap || originalBitmap == HGDI_ERROR) {
            originalBitmap = nullptr; destroy(); return false;
        }
        return true;
    }

    void destroy() {
        if (memDC && originalBitmap) { SelectObject(memDC, originalBitmap); originalBitmap = nullptr; }
        if (dib) { DeleteObject(dib); dib = nullptr; }
        bits = nullptr;
        if (memDC) { DeleteDC(memDC); memDC = nullptr; }
        releaseDC();
        width = height = 0;
    }
    void releaseDC() { if (screenDC) { ReleaseDC(nullptr, screenDC); screenDC = nullptr; } }
};

// Parent windows paint with GDI+ onto an ordinary compatible bitmap. If
// allocation fails, draw directly; in either case Graphics is destroyed
// before blitting, deselecting, freeing the DC or ending WM_PAINT.
struct PaintBuffer {
    HDC target = nullptr, mem = nullptr;
    HBITMAP bitmap = nullptr;
    HGDIOBJ original = nullptr;
    int width = 0, height = 0;
    PaintBuffer(HDC target_, int w, int h) : target(target_), width(w), height(h) {
        if (!target || w <= 0 || h <= 0) return;
        mem = CreateCompatibleDC(target);
        if (mem) bitmap = CreateCompatibleBitmap(target, w, h);
        if (bitmap) original = SelectObject(mem, bitmap);
        if (!original || original == HGDI_ERROR) {
            original = nullptr;
            if (bitmap) DeleteObject(bitmap);
            if (mem) DeleteDC(mem);
            bitmap = nullptr; mem = nullptr;
        }
    }
    PaintBuffer(const PaintBuffer&) = delete;
    PaintBuffer& operator=(const PaintBuffer&) = delete;
    HDC dc() const { return mem ? mem : target; }
    ~PaintBuffer() {
        if (mem) {
            BitBlt(target, 0, 0, width, height, mem, 0, 0, SRCCOPY);
            SelectObject(mem, original);
            DeleteObject(bitmap); DeleteDC(mem);
        }
    }
};

bool presentLayered(HWND hwnd, LayeredSurface& surface, int x, int y) {
    if (!hwnd || !surface.memDC) return false;
    SIZE size{surface.width, surface.height};
    POINT dst{x, y};
    POINT src{0, 0};
    BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
    return UpdateLayeredWindow(hwnd, surface.screenDC, &dst, &size, surface.memDC, &src, 0, &blend, ULW_ALPHA) != FALSE;
}

void roundRectPath(GraphicsPath& path, const RectF& rect, REAL radius) {
    REAL d = radius * 2;
    path.Reset();
    path.AddArc(rect.X, rect.Y, d, d, 180, 90);
    path.AddArc(rect.X + rect.Width - d, rect.Y, d, d, 270, 90);
    path.AddArc(rect.X + rect.Width - d, rect.Y + rect.Height - d, d, d, 0, 90);
    path.AddArc(rect.X, rect.Y + rect.Height - d, d, d, 90, 90);
    path.CloseFigure();
}

RectF inflateRect(const RectF& r, REAL amount) {
    return RectF(r.X - amount, r.Y - amount, r.Width + amount * 2, r.Height + amount * 2);
}

RECT inflateRectPx(const RECT& r, int amount) {
    return RECT{r.left - amount, r.top - amount, r.right + amount, r.bottom + amount};
}

// Measures text bounds inside a box; wrapping is allowed so callers get
// the wrapped height for multi-line content.
SizeF measureText(Graphics& g, const std::wstring& text, Font& font, REAL boxWidth) {
    StringFormat format;
    RectF layout(0, 0, boxWidth, 10000);
    RectF bounds;
    g.MeasureString(text.c_str(), -1, &font, layout, &format, &bounds);
    return SizeF(bounds.Width, bounds.Height);
}

// Draws wrapped text clipped to a rect.
void drawWrappedText(Graphics& g, const std::wstring& text, Font& font, Brush& brush, const RectF& box) {
    StringFormat format;
    format.SetTrimming(StringTrimmingEllipsisCharacter);
    RectF layout = box;
    g.DrawString(text.c_str(), -1, &font, layout, &format, &brush);
}

// GDI+ FontFamily isn't copyable/assignable, so probe the preferred face and
// hand back a plain name for the caller to construct with.
const wchar_t* pickFamily(const wchar_t* preferred, const wchar_t* fallback) {
    FontFamily probe(preferred);
    return probe.GetLastStatus() == Ok ? preferred : fallback;
}
// Language-aware UI face: Segoe UI has no reliable ja/zh coverage, so the
// confirmed interface language selects Yu Gothic UI / Microsoft YaHei UI
// (with Meiryo UI / Microsoft YaHei, then Segoe UI, as fallbacks). The same
// face is used for measuring and drawing. Capsule geometry/colours/star
// are unchanged; only glyph coverage follows the language.
const wchar_t* uiFontFace() {
    switch (lumiere_interface::languageIndex()) {
    case 5: return pickFamily(L"Yu Gothic UI", pickFamily(L"Meiryo UI", L"Segoe UI"));
    case 6: return pickFamily(L"Microsoft YaHei UI", pickFamily(L"Microsoft YaHei", L"Segoe UI"));
    default: return L"Segoe UI";
    }
}
const wchar_t* uiGdiPlusFamily() {
    switch (lumiere_interface::languageIndex()) {
    case 5: return pickFamily(L"Yu Gothic UI", pickFamily(L"Meiryo UI", L"Segoe UI"));
    case 6: return pickFamily(L"Microsoft YaHei UI", pickFamily(L"Microsoft YaHei", L"Segoe UI"));
    default: return pickFamily(L"Segoe UI Variable Text", L"Segoe UI");
    }
}

// GDI+ Font view of an HFONT (caller keeps the HFONT alive).
std::unique_ptr<Font> fontFromHfont(HFONT hfont) {
    if (!hfont) return nullptr;
    LOGFONTW lf{};
    if (GetObjectW(hfont, sizeof(lf), &lf) == 0) return nullptr;
    INT style = FontStyleRegular;
    if (lf.lfWeight >= FW_SEMIBOLD) style |= FontStyleBold;
    if (lf.lfItalic) style |= FontStyleItalic;
    REAL em = static_cast<REAL>(-lf.lfHeight);
    if (em <= 0) em = 13;
    return std::make_unique<Font>(lf.lfFaceName, em, style, UnitPixel);
}

Color colorFromRgb(COLORREF c, BYTE alpha = 255) {
    return Color(alpha, static_cast<BYTE>(GetRValue(c)),
                 static_cast<BYTE>(GetGValue(c)), static_cast<BYTE>(GetBValue(c)));
}

HFONT makeFont(HWND hwnd, int px, int weight, const wchar_t* face = nullptr) {
    int h = -MulDiv(px, static_cast<int>(dpiForWindow(hwnd)), 96);
    return CreateFontW(h, 0, 0, 0, weight, 0, 0, 0, DEFAULT_CHARSET,
                       OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                       DEFAULT_PITCH | FF_SWISS, face ? face : uiFontFace());
}
// Measured text width in physical pixels for a DIP size, using the same
// language-aware face that will draw it.
int measureUiTextWidth(HWND hwnd, const wchar_t* text, int dipSize, int weight) {
    if (!text || !*text) return 0;
    HFONT font = makeFont(hwnd, dipSize, weight);
    HDC dc = GetDC(hwnd);
    if (!font || !dc) {
        if (font) DeleteObject(font);
        if (dc) ReleaseDC(hwnd, dc);
        return 0;
    }
    HGDIOBJ old = SelectObject(dc, font);
    SIZE size{};
    const bool ok = GetTextExtentPoint32W(dc, text,
        static_cast<int>(wcslen(text)), &size) != FALSE;
    SelectObject(dc, old);
    ReleaseDC(hwnd, dc);
    DeleteObject(font);
    return ok ? static_cast<int>(size.cx) : 0;
}

// ---------------------------------------------------------------------------
// DWM chrome helper
// ---------------------------------------------------------------------------

void applyCossWindowChrome(HWND hwnd, bool caption) {
    if (!hwnd) return;
    BOOL dark = TRUE;
    DwmSetWindowAttribute(hwnd, 20 /*DWMWA_USE_IMMERSIVE_DARK_MODE*/, &dark, sizeof(dark));
    int corner = 2; // DWMWCP_ROUND
    DwmSetWindowAttribute(hwnd, 33 /*DWMWA_WINDOW_CORNER_PREFERENCE*/, &corner, sizeof(corner));
    COLORREF border = coss::kBorderColor;
    DwmSetWindowAttribute(hwnd, 34 /*DWMWA_BORDER_COLOR*/, &border, sizeof(border));
    if (caption) {
        COLORREF captionColor = coss::kBg;
        COLORREF textColor = coss::kFg;
        DwmSetWindowAttribute(hwnd, 35 /*DWMWA_CAPTION_COLOR*/, &captionColor, sizeof(captionColor));
        DwmSetWindowAttribute(hwnd, 36 /*DWMWA_TEXT_COLOR*/, &textColor, sizeof(textColor));
    }
}

// ---------------------------------------------------------------------------
// coss owner-drawn controls
// ---------------------------------------------------------------------------

// Button variants stored in ControlState::variant.
enum CossVariant {
    kBtnPrimary = 1,
    kBtnOutline = 2,
    kBtnGhost = 3,
    kBtnDestructive = 4,
    kBtnIconMic = 5,
    kBtnSelect = 6,   // select trigger (same visuals as an input)
    kBtnSwitch = 7,   // toggle switch (state in ControlState::on)
};

void invalidateControl(UiEngine* e, HWND control) {
    (void)e;
    // Invalidating the owner-draw control itself makes Windows route a
    // WM_PAINT through the parent as WM_DRAWITEM.
    if (control) InvalidateRect(control, nullptr, FALSE);
}

// Subclass for owner-drawn buttons / switches / select trigger: hover,
// press and hand-cursor feedback. Toggle switches flip ControlState::on.
LRESULT CALLBACK cossControlProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam,
                                 UINT_PTR, DWORD_PTR refData) {
    UiEngine* e = reinterpret_cast<UiEngine*>(refData);
    if (!e) return DefSubclassProc(hwnd, msg, wParam, lParam);
    auto it = e->controls.find(hwnd);
    bool known = it != e->controls.end();
    const bool consent = hwnd==e->settingsVision || hwnd==e->settingsSilent;
    switch (msg) {
    case WM_MOUSEMOVE:
        if (known && !it->second.hovered) {
            it->second.hovered = true;
            TRACKMOUSEEVENT tme{sizeof(tme), TME_LEAVE, hwnd, 0};
            TrackMouseEvent(&tme);
            invalidateControl(e, hwnd);
        }
        // The native button tracks whether a captured pointer leaves its
        // bounds. Consent changes only on a completed BN_CLICKED activation.
        if (consent) return DefSubclassProc(hwnd,msg,wParam,lParam);
        return 0;
    case WM_MOUSELEAVE:
        if (known && it->second.hovered) {
            it->second.hovered = false;
            invalidateControl(e, hwnd);
        }
        return 0;
    case WM_LBUTTONDOWN:
        if (known) {
            it->second.pressed = true;
            invalidateControl(e, hwnd);
        }
        return DefSubclassProc(hwnd, msg, wParam, lParam);
    case WM_LBUTTONUP:
        if (known) {
            it->second.pressed = false;
            invalidateControl(e, hwnd);
            if (!consent && it->second.variant == kBtnSwitch) {
                it->second.on = !it->second.on;
                invalidateControl(e, hwnd);
                // Voice precedence hints are painted on the settings window.
                if ((hwnd == e->settingsAzureEnabled || hwnd == e->settingsAzureSttEnabled ||
                     hwnd == e->settingsSttEnabled) && e->settingsHwnd)
                    InvalidateRect(e->settingsHwnd, nullptr, FALSE);
            }
        }
        return DefSubclassProc(hwnd, msg, wParam, lParam);
    case WM_KEYDOWN:
        if (!consent && known && it->second.variant == kBtnSwitch && wParam == VK_SPACE) {
            it->second.on = !it->second.on;
            invalidateControl(e, hwnd);
            if ((hwnd == e->settingsAzureEnabled || hwnd == e->settingsAzureSttEnabled ||
                 hwnd == e->settingsSttEnabled) && e->settingsHwnd)
                InvalidateRect(e->settingsHwnd, nullptr, FALSE);
            return 0;
        }
        break;
    case WM_SETCURSOR:
        if (known && LOWORD(lParam) == HTCLIENT) {
            SetCursor(LoadCursorW(nullptr, reinterpret_cast<LPCWSTR>(IDC_HAND)));
            return TRUE;
        }
        break;
    case WM_NCDESTROY:
        e->controls.erase(hwnd);
        break;
    }
    return DefSubclassProc(hwnd, msg, wParam, lParam);
}

// Paints one coss button variant into a rect. `state` supplies hover/press/on.
void paintCossButton(Graphics& g, const RectF& rc, int variant,
                     const UiEngine::ControlState& state, const std::wstring& label,
                     HFONT fontH, bool iconMic, HWND dpiHwnd) {
    REAL radius = S(dpiHwnd, 8);
    bool hovered = state.hovered;
    bool pressed = state.pressed;

    RectF box = rc;
    GraphicsPath path;
    roundRectPath(path, box, radius);

    auto fillRound = [&](const Color& c, REAL grow = 0) {
        GraphicsPath p;
        roundRectPath(p, grow == 0 ? box : inflateRect(box, -grow), radius);
        SolidBrush b(c);
        g.FillPath(&b, &p);
    };

    COLORREF fillRgb = 0, borderRgb = 0, textRgb = coss::kFg;
    bool drawBorder = false;
    bool drawFill = true;

    switch (variant) {
    case kBtnPrimary:
        fillRgb = pressed ? coss::kPrimaryPressed : (hovered ? coss::kPrimaryHover : coss::kPrimary);
        textRgb = coss::kPrimaryFg;
        break;
    case kBtnOutline:
        fillRgb = pressed ? coss::kOutlinePressed : (hovered ? coss::kOutlineHover : coss::kOutlineBg);
        textRgb = coss::kFg;
        drawBorder = true;
        borderRgb = coss::kInputBorderColor;
        break;
    case kBtnGhost:
        drawFill = hovered || pressed;
        if (drawFill) fillRgb = pressed ? coss::kOutlinePressed : coss::kGhostHover;
        textRgb = hovered ? coss::kFg : coss::kFgSecondary;
        break;
    case kBtnDestructive:
        textRgb = coss::kDestructiveText;
        drawBorder = true;
        {
            GraphicsPath p;
            roundRectPath(p, box, radius);
            SolidBrush b(hovered ? coss::kDestructiveHoverFill : coss::kDestructiveFill);
            g.FillPath(&b, &p);
            Pen pen(hovered ? coss::kDestructiveHoverBorder : coss::kDestructiveBorder, 1.0f);
            g.DrawPath(&pen, &p);
        }
        drawFill = false;
        break;
    case kBtnSelect:
        fillRgb = coss::kInputBg;
        textRgb = coss::kFg;
        drawBorder = true;
        borderRgb = hovered ? coss::kInputBorderHoverColor : coss::kInputBorderColor;
        break;
    case kBtnIconMic:
        fillRgb = pressed ? coss::kOutlinePressed : (hovered ? coss::kOutlineHover : coss::kOutlineBg);
        textRgb = coss::kFg;
        drawBorder = true;
        borderRgb = coss::kInputBorderColor;
        break;
    default:
        fillRgb = coss::kOutlineBg;
        break;
    }

    if (variant == kBtnSwitch) {
        // 38x22 pill track + 16px thumb.
        REAL tw = S(dpiHwnd, 38), th = S(dpiHwnd, 22);
        RectF track(box.X + (box.Width - tw) / 2, box.Y + (box.Height - th) / 2, tw, th);
        GraphicsPath tp;
        roundRectPath(tp, track, th / 2);
        SolidBrush tb(state.on ? colorFromRgb(coss::kPrimary) : colorFromRgb(coss::kTrackOff));
        g.FillPath(&tb, &tp);
        if (!state.on) {
            Pen tp2(Color(255, 58, 58, 66), 1.0f);
            g.DrawPath(&tp2, &tp);
        }
        REAL thumb = S(dpiHwnd, 16);
        REAL tx = state.on ? track.X + tw - thumb - S(dpiHwnd, 3) : track.X + S(dpiHwnd, 3);
        REAL ty = track.Y + (th - thumb) / 2;
        SolidBrush thb(state.on ? colorFromRgb(coss::kThumbOn) : colorFromRgb(coss::kThumbOff));
        g.FillEllipse(&thb, tx, ty, thumb, thumb);
        return;
    }

    if (drawFill) {
        SolidBrush fb(Color(255, GetRValue(fillRgb), GetGValue(fillRgb), GetBValue(fillRgb)));
        g.FillPath(&fb, &path);
    }
    if (drawBorder) {
        Pen bp(Color(255, GetRValue(borderRgb), GetGValue(borderRgb), GetBValue(borderRgb)), 1.0f);
        g.DrawPath(&bp, &path);
        // Subtle 1px bottom inner shadow for outline/primary-adjacent depth.
        if (variant == kBtnOutline || variant == kBtnIconMic) {
            Pen sp(Color(40, 0, 0, 0), 1.0f);
            g.DrawLine(&sp, box.X + radius, box.Y + box.Height - 1.5f,
                       box.X + box.Width - radius, box.Y + box.Height - 1.5f);
        }
    }

    // Select trigger: left-aligned label + vector chevron on the right.
    if (variant == kBtnSelect) {
        std::unique_ptr<Font> sfnt = fontFromHfont(fontH);
        if (sfnt && !label.empty()) {
            SolidBrush tb(Color(255, GetRValue(textRgb), GetGValue(textRgb), GetBValue(textRgb)));
            StringFormat sf;
            sf.SetLineAlignment(StringAlignmentCenter);
            sf.SetTrimming(StringTrimmingEllipsisCharacter);
            RectF tr(box.X + S(dpiHwnd, 12), box.Y,
                     box.Width - S(dpiHwnd, 44), box.Height);
            g.DrawString(label.c_str(), -1, sfnt.get(), tr, &sf, &tb);
        }
        REAL cx = box.X + box.Width - S(dpiHwnd, 20);
        REAL cy = box.Y + box.Height / 2;
        REAL s = S(dpiHwnd, 4);
        Pen ch(Color(255, GetRValue(coss::kMutedFg), GetGValue(coss::kMutedFg), GetBValue(coss::kMutedFg)),
               S(dpiHwnd, 1.5f));
        ch.SetStartCap(LineCapRound);
        ch.SetEndCap(LineCapRound);
        g.DrawLine(&ch, cx - s, cy - s * 0.3f, cx, cy + s * 0.5f);
        g.DrawLine(&ch, cx, cy + s * 0.5f, cx + s, cy - s * 0.3f);
        return;
    }

    // Text (and optional mic glyph for IconMic).
    std::unique_ptr<Font> f = fontFromHfont(fontH);
    if (!f) return;
    SolidBrush tb(Color(255, GetRValue(textRgb), GetGValue(textRgb), GetBValue(textRgb)));
    StringFormat sf;
    sf.SetAlignment(StringAlignmentCenter);
    sf.SetLineAlignment(StringAlignmentCenter);
    sf.SetTrimming(StringTrimmingEllipsisCharacter);
    RectF textRect = box;
    if (iconMic || variant == kBtnIconMic) {
        // Mic glyph: capsule + cradle arc + stem + base, left of the label.
        REAL iconSize = S(dpiHwnd, 14);
        REAL cx = box.X + S(dpiHwnd, 14) + iconSize / 2;
        REAL cy = box.Y + box.Height / 2;
        Pen mp(Color(255, GetRValue(textRgb), GetGValue(textRgb), GetBValue(textRgb)), S(dpiHwnd, 1.4f));
        mp.SetStartCap(LineCapRound);
        mp.SetEndCap(LineCapRound);
        // Capsule head.
        g.DrawArc(&mp, cx - iconSize * 0.28f, cy - iconSize * 0.62f,
                  iconSize * 0.56f, iconSize * 0.62f, 180, 180);
        g.DrawLine(&mp, cx - iconSize * 0.28f, cy - iconSize * 0.31f, cx - iconSize * 0.28f, cy + iconSize * 0.08f);
        g.DrawLine(&mp, cx + iconSize * 0.28f, cy - iconSize * 0.31f, cx + iconSize * 0.28f, cy + iconSize * 0.08f);
        g.DrawLine(&mp, cx - iconSize * 0.46f, cy + iconSize * 0.08f, cx + iconSize * 0.46f, cy + iconSize * 0.08f);
        g.DrawLine(&mp, cx, cy + iconSize * 0.08f, cx, cy + iconSize * 0.34f);
        g.DrawLine(&mp, cx - iconSize * 0.34f, cy + iconSize * 0.34f, cx + iconSize * 0.34f, cy + iconSize * 0.34f);
        textRect.X = box.X + S(dpiHwnd, 14) + iconSize + S(dpiHwnd, 6);
        textRect.Width = box.Width - (textRect.X - box.X) - S(dpiHwnd, 8);
    }
    if (!label.empty()) {
        g.DrawString(label.c_str(), -1, f.get(), textRect, &sf, &tb);
    }
}

// The settings controls are owner-drawn, so Windows cannot substitute its
// high-contrast palette for our ordinary coss theme. Use matched system
// colours and explicit switch state, including while a control is disabled.
void paintContrastSettingsControl(Graphics& g,const RectF& box,int variant,
                                  const UiEngine::ControlState& state,
                                  const std::wstring& label,HFONT fontH,HWND parent,
                                  bool disabled,bool focused) {
    const bool highlighted = !disabled && (state.hovered || state.pressed);
    const COLORREF background=GetSysColor(highlighted ? COLOR_HIGHLIGHT : COLOR_BTNFACE);
    const COLORREF foreground=GetSysColor(disabled ? COLOR_GRAYTEXT :
                                          highlighted ? COLOR_HIGHLIGHTTEXT : COLOR_BTNTEXT);
    g.Clear(colorFromRgb(background));
    SolidBrush ink(colorFromRgb(foreground));
    Pen border(colorFromRgb(foreground),1.0f);
    g.DrawRectangle(&border,box);

    StringFormat format;
    format.SetAlignment(StringAlignmentCenter);
    format.SetLineAlignment(StringAlignmentCenter);
    format.SetFormatFlags(StringFormatFlagsNoWrap);
    format.SetTrimming(StringTrimmingEllipsisCharacter);
    RectF textBox=box;
    const REAL inset=S(parent,3.0f);
    textBox.Inflate(-inset,-inset);
    if (variant == kBtnSwitch) {
        FontFamily family(uiGdiPlusFamily());
        Font font(&family,S(parent,11),FontStyleBold,UnitPixel);
        g.DrawString(state.on ? uiText("9313455e45aa2243") : uiText("9bc947e58b62b2fe"),-1,&font,textBox,&format,&ink);
    } else {
        const auto font=fontFromHfont(fontH);
        if (variant == kBtnSelect) {
            format.SetAlignment(StringAlignmentNear);
            textBox.X+=S(parent,8.0f);
            textBox.Width=max(1.0f,textBox.Width-S(parent,30.0f));
            const REAL cx=box.GetRight()-S(parent,18.0f),cy=box.Y+box.Height/2;
            const REAL step=S(parent,4.0f);
            Pen chevron(colorFromRgb(foreground),S(parent,1.5f));
            g.DrawLine(&chevron,cx-step,cy-step/2,cx,cy+step/2);
            g.DrawLine(&chevron,cx,cy+step/2,cx+step,cy-step/2);
        }
        if (font && !label.empty()) g.DrawString(label.c_str(),-1,font.get(),textBox,&format,&ink);
    }
    // A dotted inner focus rectangle remains distinguishable from hover even
    // if the user's system palette gives hover and normal the same colour.
    if (!disabled && focused && textBox.Width>2 && textBox.Height>2) {
        RectF focusBox=box;
        const REAL pad=S(parent,2.0f);
        focusBox.Inflate(-pad,-pad);
        Pen focus(colorFromRgb(foreground),1.0f);
        focus.SetDashStyle(DashStyleDot);
        g.DrawRectangle(&focus,focusBox);
    }
}

// WM_DRAWITEM dispatcher for owner-drawn children. Returns true when the
// item was a coss control and got painted.
bool drawOwnerDrawItem(UiEngine* e, HWND parent, const DRAWITEMSTRUCT* dis) {
    if (!e || !dis || dis->CtlType != ODT_BUTTON) return false;
    HWND item = dis->hwndItem;
    auto it = e->controls.find(item);
    int variant = it != e->controls.end() ? it->second.variant : kBtnOutline;
    UiEngine::ControlState state;
    if (it != e->controls.end()) state = it->second;
    const bool visionToggle=item==e->settingsVision;
    const bool disabled=(dis->itemState & ODS_DISABLED)!=0;
    if (disabled && !visionToggle && !e->contrastPill) {
        // Dimmed pass: reuse ghost look.
        variant = kBtnGhost;
    }
    // Double-buffer the item.
    RECT rc = dis->rcItem;
    int w = rc.right - rc.left, h = rc.bottom - rc.top;
    if (w <= 0 || h <= 0) return true;
    HDC memDC = CreateCompatibleDC(dis->hDC);
    HBITMAP bmp = CreateCompatibleBitmap(dis->hDC, w, h);
    HGDIOBJ oldBmp = SelectObject(memDC, bmp);
    Graphics g(memDC);
    g.SetSmoothingMode(SmoothingModeAntiAlias);
    g.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
    g.SetCompositingQuality(CompositingQualityHighQuality);
    // Clear behind the control: the select trigger sits on a card panel, so
    // its anti-aliased border fringe blends into kCardBg; everything else
    // sits on the window background.
    COLORREF clearRgb = (variant == kBtnSelect || visionToggle) ? coss::kCardBg : coss::kBg;
    SolidBrush clear(Color(255, GetRValue(clearRgb), GetGValue(clearRgb), GetBValue(clearRgb)));
    g.FillRectangle(&clear, 0, 0, w, h);
    HFONT hf = reinterpret_cast<HFONT>(SendMessageW(item, WM_GETFONT, 0, 0));
    std::wstring text;
    int len = GetWindowTextLengthW(item);
    if (len > 0) {
        text.resize(static_cast<size_t>(len + 1));
        GetWindowTextW(item, text.data(), len + 1);
        text.resize(static_cast<size_t>(len));
    }
    // Inset the painted control slightly so the 1px border's anti-aliased
    // edge never clips against the HWND boundary.
    REAL inset = (variant == kBtnSelect) ? 1.0f : 0.5f;
    RectF box(inset, inset, static_cast<REAL>(w) - inset * 2, static_cast<REAL>(h) - inset * 2);
    if (e->contrastPill) {
        paintContrastSettingsControl(g,box,variant,state,text,hf,parent,disabled,
            (dis->itemState & ODS_FOCUS)!=0 || GetFocus()==item);
    } else if (visionToggle) {
        // Preserve the normal coss consent toggle and its focus/disabled affordance.
        paintCossButton(g,box,kBtnSwitch,state,text,hf,false,parent);
        if (disabled) {
            SolidBrush dim(Color(112,19,19,21)); g.FillRectangle(&dim,box);
        }
        if ((dis->itemState & ODS_FOCUS)!=0 || GetFocus()==item) {
            Pen focus(colorFromRgb(coss::kFgSecondary),1.0f);
            focus.SetDashStyle(DashStyleDot); g.DrawRectangle(&focus,box);
        }
    } else paintCossButton(g, box, variant, state, text, hf, variant == kBtnIconMic, parent);
    BitBlt(dis->hDC, rc.left, rc.top, w, h, memDC, 0, 0, SRCCOPY);
    SelectObject(memDC, oldBmp);
    DeleteObject(bmp);
    DeleteDC(memDC);
    return true;
}

HWND createCossButton(HWND parent, const wchar_t* text, int id, int x, int y, int w, int h,
                      int variant, HFONT font, HINSTANCE inst) {
    HWND btn = CreateWindowExW(0, L"BUTTON", text,
                               WS_CHILD | WS_VISIBLE | BS_OWNERDRAW | WS_TABSTOP,
                               x, y, w, h, parent, reinterpret_cast<HMENU>(id), inst, nullptr);
    if (!btn) return nullptr;
    if (font) SendMessageW(btn, WM_SETFONT, reinterpret_cast<WPARAM>(font), TRUE);
    UiEngine* e = g_engine;
    if (e) {
        e->controls[btn].variant = variant;
        SetWindowSubclass(btn, cossControlProc, 2, reinterpret_cast<DWORD_PTR>(e));
    }
    return btn;
}

// ---------------------------------------------------------------------------
// Borderless coss::Input (outer box painted by the parent)
// ---------------------------------------------------------------------------

UiEngine::InputFieldBox* findInputBox(UiEngine* e, HWND edit) {
    for (auto& box : e->inputBoxes) {
        if (box.edit == edit) return &box;
    }
    return nullptr;
}

UiEngine::InputFieldBox* ensureInputBox(UiEngine* e, HWND parent, HWND edit, const RECT& box) {
    for (auto& b : e->inputBoxes) {
        if (b.edit == edit) {
            b.box = box;
            return &b;
        }
    }
    UiEngine::InputFieldBox b;
    b.parent = parent;
    b.edit = edit;
    b.box = box;
    e->inputBoxes.push_back(b);
    return &e->inputBoxes.back();
}

void positionInputEdit(UiEngine* e, UiEngine::InputFieldBox& box) {
    if (!box.edit || !box.parent) return;
    int insetX = S(box.parent, 12);
    int insetY = S(box.parent, 4);
    int editH = (box.box.bottom - box.box.top) - insetY * 2;
    if (editH < S(box.parent, 18)) editH = S(box.parent, 18);
    int editY = box.box.top + ((box.box.bottom - box.box.top) - editH) / 2;
    if (box.parent == e->settingsHwnd) editY -= e->settingsScrollY;
    SetWindowPos(box.edit, nullptr,
                 box.box.left + insetX, editY,
                 (box.box.right - box.box.left) - insetX * 2, editH,
                 SWP_NOZORDER | SWP_NOACTIVATE);
}

// Subclass for EDIT children: focus/hover drive the parent's painted frame.
LRESULT CALLBACK cossEditProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam,
                              UINT_PTR, DWORD_PTR refData) {
    UiEngine* e = reinterpret_cast<UiEngine*>(refData);
    if (!e) return DefSubclassProc(hwnd, msg, wParam, lParam);
    UiEngine::InputFieldBox* box = findInputBox(e, hwnd);
    switch (msg) {
    case WM_SETFOCUS:
    case WM_KILLFOCUS:
        if (box) {
            box->focused = (msg == WM_SETFOCUS);
            if (box->parent) {
                RECT rc = inflateRectPx(box->box, S(box->parent, 4));
                InvalidateRect(box->parent, &rc, FALSE);
            }
        }
        break;
    case WM_MOUSEMOVE:
        if (box && !box->hovered) {
            box->hovered = true;
            TRACKMOUSEEVENT tme{sizeof(tme), TME_LEAVE, hwnd, 0};
            TrackMouseEvent(&tme);
            if (box->parent) {
                RECT rc = inflateRectPx(box->box, S(box->parent, 4));
                InvalidateRect(box->parent, &rc, FALSE);
            }
        }
        break;
    case WM_MOUSELEAVE:
        if (box && box->hovered) {
            box->hovered = false;
            if (box->parent) {
                RECT rc = inflateRectPx(box->box, S(box->parent, 4));
                InvalidateRect(box->parent, &rc, FALSE);
            }
        }
        break;
    }
    return DefSubclassProc(hwnd, msg, wParam, lParam);
}

HWND createCossInput(HWND parent, int id, const RECT& box, bool password, HFONT font,
                     HINSTANCE inst, const wchar_t* cue) {
    DWORD style = WS_CHILD | WS_VISIBLE | ES_AUTOHSCROLL | WS_TABSTOP;
    if (password) style |= ES_PASSWORD;
    HWND edit = CreateWindowExW(0, L"EDIT", L"", style,
                                box.left, box.top, box.right - box.left, box.bottom - box.top,
                                parent, reinterpret_cast<HMENU>(id), inst, nullptr);
    if (!edit) return nullptr;
    if (font) SendMessageW(edit, WM_SETFONT, reinterpret_cast<WPARAM>(font), TRUE);
    UiEngine* e = g_engine;
    if (e) {
        UiEngine::InputFieldBox* ib = ensureInputBox(e, parent, edit, box);
        positionInputEdit(e, *ib);
        SetWindowSubclass(edit, cossEditProc, 3, reinterpret_cast<DWORD_PTR>(e));
    }
    if (cue && *cue) {
#ifdef EM_SETCUEBANNER
        SendMessageW(edit, EM_SETCUEBANNER, TRUE, reinterpret_cast<LPARAM>(cue));
#endif
    }
    return edit;
}

// Paints all coss::Input containers belonging to `parent`.
void paintInputBoxes(UiEngine* e, HWND parent, Graphics& g) {
    for (auto& box : e->inputBoxes) {
        if (box.parent != parent || (box.edit==e->settingsSttModel && e->localOnly)) continue;
        RectF rc(static_cast<REAL>(box.box.left), static_cast<REAL>(box.box.top),
                 static_cast<REAL>(box.box.right - box.box.left),
                 static_cast<REAL>(box.box.bottom - box.box.top));
        REAL radius = S(parent, 8);
        GraphicsPath path;
        roundRectPath(path, rc, radius);
        SolidBrush fill(Color(255, GetRValue(coss::kInputBg), GetGValue(coss::kInputBg), GetBValue(coss::kInputBg)));
        g.FillPath(&fill, &path);
        Color border = box.focused ? coss::kFocusBorder
                     : box.hovered ? coss::kInputBorderHover : coss::kInputBorder;
        Pen pen(border, 1.0f);
        g.DrawPath(&pen, &path);
        if (box.focused) {
            // Soft 2px focus ring just outside the container.
            GraphicsPath ringPath;
            roundRectPath(ringPath, inflateRect(rc, S(parent, 2)), radius + S(parent, 2));
            Pen ring(coss::kFocusRing, S(parent, 2.0f));
            g.DrawPath(&ring, &ringPath);
        }
    }
}

// ---------------------------------------------------------------------------
// Select dropdown (coss::Select)
// ---------------------------------------------------------------------------

// Keep wire names stable across interface languages. Index zero is always inert.
const wchar_t* kProviderItems[] = {
    L"Sem fornecedor", L"Ollama", L"LM Studio",
    L"QuebraGalho",
    L"QuebraGalho (Anthropic)",
    L"OpenCode",
    L"OpenCode (Plano Go)",
    L"openAICompatible",
    L"anthropic",
    L"gemini",
    L"jev",
    L"OpenRouter",
    L"Claude (assinatura)",
};
constexpr int kProviderCount = static_cast<int>(sizeof(kProviderItems) / sizeof(kProviderItems[0]));

// These first three entries are the only choices in local-only mode.
constexpr int kLocalProviderCount = 3;
bool isLocalPreset(int index) { return index > 0 && index < kLocalProviderCount; }

int visibleProviderCount(const UiEngine* e) {
    return (!e || e->localOnly) ? kLocalProviderCount : kProviderCount;
}

struct SpeechChoice { const char* wire; const char* displayID; int nativeIndex = -1; };
constexpr SpeechChoice kSpeechChoices[] = {
    {"portuguesePortugal", "r12.voice-language.pt-pt"},
    {"english", "r12.voice-language.en"},
    {"portuguese", "r12.voice-language.pt-br"},
    {"automatic", "r12.voice-language.automatic"},
    {"spanish", nullptr, 2},
    {"french", nullptr, 3},
    {"german", nullptr, 4},
    {"japanese", nullptr, 5},
    {"chinese", nullptr, 6},

};
constexpr int kSpeechChoiceCount = static_cast<int>(sizeof(kSpeechChoices) / sizeof(kSpeechChoices[0]));
int speechChoiceIndex(const std::string& value) {
    for (int i = 0; i < kSpeechChoiceCount; ++i) if (value == kSpeechChoices[i].wire) return i;
    return 0;
}

std::string providerLabelUtf8(int index) {
    if (index <= 0 || index >= kProviderCount) return "none";
    if (index == 1) return "ollama";
    if (index == 2) return "lmstudio";
    return utf8FromWide(kProviderItems[index]);
}

int providerIndexForLabel(const std::string& utf8) {
    if (utf8 == "none") return 0;
    if (utf8 == "lmstudio" || utf8 == "lmStudio") return 2;
    std::wstring wanted = wideFromUtf8(utf8);
    for (int i = 0; i < kProviderCount; ++i) {
        if (_wcsicmp(kProviderItems[i], wanted.c_str()) == 0) return i;
    }
    return -1;
}

const wchar_t* providerDisplayText(int index) {
    // Display only: kProviderItems remains the stable wire/lookup table.
    if (index == 0) return uiText("d25a4a74dacc8d0f");
    if (index == 6) return uiText("0742eed1e07d50f8");
    if (index == 7) return uiText("r12.provider.openai-compatible");
    if (index == 12) return uiText("11b3206333eadb5a");
    return index >= 0 && index < kProviderCount ? kProviderItems[index] : L"";
}

// Keeps the select trigger's window text in sync with selectedProvider —
// WM_DRAWITEM reads the label via GetWindowText.
void syncSelectTriggerText(UiEngine* e) {
    if (e->settingsProvider && e->selectedProvider >= 0 && e->selectedProvider < kProviderCount) {
        SetWindowTextW(e->settingsProvider, providerDisplayText(e->selectedProvider));
        invalidateControl(e, e->settingsProvider);
    }
}

std::string editTextUtf8(HWND hwnd) {
    if (!hwnd) return {};
    int len = GetWindowTextLengthW(hwnd);
    if (len <= 0) return {};
    std::wstring buf(static_cast<size_t>(len + 1), L'\0');
    const int copied = GetWindowTextW(hwnd, buf.data(), len + 1);
    buf.resize(static_cast<size_t>(copied));
    return utf8FromWide(buf);
}

void setEditTextUtf8(HWND hwnd, const std::string& value) {
    if (hwnd) SetWindowTextW(hwnd, wideFromUtf8(value).c_str());
}

// Preset auto-fill on provider switch: only overwrite fields that are empty
// or still hold a known preset value, so custom endpoints survive.
void applyProviderPreset(UiEngine* e, const std::string& provider) {
    static const char* kPresetURLs[] = {
        "https://api.quebragalho.dev/v1",
        "https://api.quebragalho.dev",
        "https://opencode.ai/inference/anthropic",
        "https://opencode.ai/inference/openai/v1",
        "https://opencode.ai/inference/go/anthropic",
        "https://opencode.ai/inference/go/openai/v1",
        "https://api.openai.com/v1",
        "https://api.anthropic.com",
        "https://openrouter.ai/api/v1",
    };
    std::string currentURL = editTextUtf8(e->settingsBaseURL);
    bool urlIsPreset = currentURL.empty();
    for (const char* preset : kPresetURLs) {
        if (currentURL == preset) { urlIsPreset = true; break; }
    }
    std::string newURL;
    std::string newModel;
    bool clearURL = false;
    if (provider == "ollama" || provider == "lmstudio") {
        setEditTextUtf8(e->settingsBaseURL, provider == "ollama"
            ? "http://127.0.0.1:11434/v1" : "http://127.0.0.1:1234/v1");
        return; // Local model is chosen by the user; no external default or key.
    }
    if (provider == "QuebraGalho") {
        newURL = "https://api.quebragalho.dev/v1";
        newModel = "muse-ember-1.1";
    } else if (provider == "QuebraGalho (Anthropic)") {
        newURL = "https://api.quebragalho.dev";
        newModel = "muse-ember-1.1";
    } else if (provider == "OpenCode") {
        newURL = "https://opencode.ai/inference/anthropic";
        newModel = "claude-haiku-5-5";
    } else if (provider == "OpenCode (Plano Go)") {
        newURL = "https://opencode.ai/inference/go/anthropic";
        // Go is a separate catalogue; never guess a model from the API balance plan.
    } else if (provider == "openAICompatible") {
        newURL = "https://api.openai.com/v1";
    } else if (provider == "anthropic") {
        newURL = "https://api.anthropic.com";
    } else if (provider == "gemini" || provider == "jev" || provider == "Claude (assinatura)") {
        clearURL = true;
    } else if (provider == "OpenRouter") {
        newURL = "https://openrouter.ai/api/v1";
    }
    if (urlIsPreset) {
        if (clearURL) setEditTextUtf8(e->settingsBaseURL, "");
        else if (!newURL.empty()) setEditTextUtf8(e->settingsBaseURL, newURL);
    }
    std::string currentModel = editTextUtf8(e->settingsModel);
    if (provider == "Claude (assinatura)") newModel = "sonnet";
    // "sonnet" is only that preset's: no other provider keeps it.
    if (currentModel == "sonnet" ||
        (!newModel.empty() && (currentModel.empty() || currentModel == "muse-ember-1.1" || currentModel == "claude-haiku-5-5"))) {
        setEditTextUtf8(e->settingsModel, newModel);
    }
}

bool remoteVisionEligible(UiEngine* e) {
    return e && !e->localOnly && e->selectedProvider >= kLocalProviderCount && e->selectedProvider < kProviderCount &&
           providerLabelUtf8(e->selectedProvider)!="Claude (assinatura)" &&
           editTextUtf8(e->settingsBaseURL).rfind("https://",0)==0;
}

bool visionEligible(UiEngine* e) {
    return e && (isLocalPreset(e->selectedProvider) || remoteVisionEligible(e)) &&
        editTextUtf8(e->settingsModel).find_first_not_of(" \t\r\n")!=std::string::npos;
}

void refreshVisionControl(UiEngine* e) {
    if (!e || !e->settingsVision) return;
    auto& toggle=e->controls[e->settingsVision];
    const bool eligible=visionEligible(e);
    if (!eligible) toggle.on=false;
    const bool local=isLocalPreset(e->selectedProvider);
    std::wstring name=local ? uiText("a62fc261402a37e6") :
        uiText("662ce5c0808bfb01");
    name+=toggle.on ? uiText("8f2340526a21e0b3") : uiText("d3d9bfb0017a3d3e");
    SetWindowTextW(e->settingsVision,name.c_str());
    EnableWindow(e->settingsVision,eligible);
    invalidateControl(e,e->settingsVision);
    if (e->settingsHwnd) InvalidateRect(e->settingsHwnd,&e->settingsLayout.rowVision,FALSE);
}

void resetVisionConsent(UiEngine* e) {
    if (!e || !e->settingsVision) return;
    e->controls[e->settingsVision].on=false;
    refreshVisionControl(e);
}

bool hasKeyForSelectedProvider(UiEngine* e) {
    return e && !e->localOnly && e->selectedProvider > 0 && e->savedKeyProvider > 0 &&
        lumiere_provider_selection::savedKeyHint(providerLabelUtf8(e->selectedProvider),
            editTextUtf8(e->settingsBaseURL), providerLabelUtf8(e->savedKeyProvider), e->savedKeyURL);
}

void updateKeyHint(UiEngine* e) {
    if (!e || !e->settingsApiKey) return;
#ifdef EM_SETCUEBANNER
    SendMessageW(e->settingsApiKey, EM_SETCUEBANNER, TRUE, reinterpret_cast<LPARAM>(
        hasKeyForSelectedProvider(e) ? uiText("63dcd9d55ba17a6f") : uiText("4c7af7a36a523645")));
#endif
    if (e->settingsHwnd) InvalidateRect(e->settingsHwnd, &e->settingsLayout.lblApiKey, FALSE);
}

// Called only on the UI thread. Distinguish the saved-but-unavailable engine
// from Whisper instead of silently falling back to it in the controls.
LRESULT selectedLocalEngine(const UiEngine* e) {
    if (!e || !e->settingsLocalEngine) return CB_ERR;
    const auto ix=SendMessageW(e->settingsLocalEngine,CB_GETCURSEL,0,0);
    return ix==CB_ERR ? CB_ERR : SendMessageW(e->settingsLocalEngine,CB_GETITEMDATA,ix,0);
}

void refreshWhisperControls(UiEngine* e) {
    // The profile/folder preferences are never consumed by this build: an
    // approved Whisper distribution uses only its bundled, verified model.
    // Keep the controls hidden and disabled so they do not advertise local
    // dictation that does not exist; stored preferences stay untouched
    // because settingsFormJSON no longer sends these fields.
    for (HWND control : {e->settingsWhisperModel, e->settingsWhisperDir}) {
        if (!control) continue;
        EnableWindow(control, FALSE);
        ShowWindow(control, SW_HIDE);
    }
}

void updateProviderFields(UiEngine* e) {
    if (!e) return;
    std::string label = (e->selectedProvider >= 0 && e->selectedProvider < kProviderCount)
        ? providerLabelUtf8(e->selectedProvider) : "";
    bool none = label.empty() || label == "none";
    bool localPreset = label == "ollama" || label == "lmstudio";
    bool subscription = label == "Claude (assinatura)";
    if (none) {
        setEditTextUtf8(e->settingsApiKey, "");
        setEditTextUtf8(e->settingsBaseURL, "");
        setEditTextUtf8(e->settingsModel, "");
    }
    EnableWindow(e->settingsModel, !none);
    EnableWindow(e->settingsTestButton, !none);
    if (e->settingsGoModelsButton)
        ShowWindow(e->settingsGoModelsButton, !e->localOnly && label == "OpenCode (Plano Go)" ? SW_SHOWNOACTIVATE : SW_HIDE);
    // The local endpoint comes from the explicit preset selection or the validated
    // Swift settings snapshot. A UI refresh must not replace a saved loopback port.
    // The URL remains read-only here and Swift revalidates it on save and on test.
    if (localPreset && !editTextUtf8(e->settingsApiKey).empty()) setEditTextUtf8(e->settingsApiKey, "");
    // The local-engine combo and the remote-STT controls occupy the same row.
    for (HWND local : {e->settingsLocalEngineLabel,e->settingsLocalEngine})
        if (local) ShowWindow(local, e->localOnly ? SW_SHOWNOACTIVATE : SW_HIDE);
    for (HWND remote : {e->settingsSttEnabled,e->settingsSttModel})
        if (remote) ShowWindow(remote, e->localOnly ? SW_HIDE : SW_SHOWNOACTIVATE);
    bool supportsConfiguredStt = !none && !e->localOnly && !localPreset;
    if (e->settingsSttEnabled) {
        EnableWindow(e->settingsSttEnabled, supportsConfiguredStt);
        if (!supportsConfiguredStt) e->controls[e->settingsSttEnabled].on = false;
        invalidateControl(e, e->settingsSttEnabled);
    }
    if (e->settingsSttModel) EnableWindow(e->settingsSttModel, supportsConfiguredStt);
    bool supportsAzureTts = !e->localOnly;
    if (e->settingsAzureEnabled) {
        EnableWindow(e->settingsAzureEnabled, supportsAzureTts);
        if (!supportsAzureTts) e->controls[e->settingsAzureEnabled].on = false;
        invalidateControl(e, e->settingsAzureEnabled);
    }
    if (e->settingsAzureRegion) EnableWindow(e->settingsAzureRegion, supportsAzureTts);
    if (e->settingsAzureKey) EnableWindow(e->settingsAzureKey, supportsAzureTts);
    if (e->settingsAzureVoice) EnableWindow(e->settingsAzureVoice, supportsAzureTts);
    if (e->settingsAzureSttEnabled) {
        EnableWindow(e->settingsAzureSttEnabled, supportsAzureTts);
        if (!supportsAzureTts) e->controls[e->settingsAzureSttEnabled].on = false;
        invalidateControl(e, e->settingsAzureSttEnabled);
    }
    refreshWhisperControls(e);
    bool openCode = label == "OpenCode" || label == "OpenCode (Plano Go)";
    bool sharedKey = openCode || label == "QuebraGalho" || label == "QuebraGalho (Anthropic)";
    EnableWindow(e->settingsBaseURL, (none || localPreset || subscription || openCode) ? FALSE : TRUE);
    EnableWindow(e->settingsApiKey, (none || localPreset || subscription) ? FALSE : TRUE);
    if (e->settingsShareDecision) {
        EnableWindow(e->settingsShareDecision,sharedKey && !e->localOnly);
        if (!sharedKey || e->localOnly) e->controls[e->settingsShareDecision].on = false;
        // The left column is only relevant for shared-key providers.
        ShowWindow(e->settingsShareDecision,sharedKey && !e->localOnly ? SW_SHOWNOACTIVATE : SW_HIDE);
        invalidateControl(e, e->settingsShareDecision);
    }
#ifdef EM_SETCUEBANNER
    if (e->settingsModel) SendMessageW(e->settingsModel,EM_SETCUEBANNER,TRUE,reinterpret_cast<LPARAM>(
        label == "OpenCode (Plano Go)" ? uiText("ea5201b4f81c1345") : uiText("c2440898ffba131b")));
#endif
    if (e->settingsBaseURL) InvalidateRect(e->settingsBaseURL, nullptr, FALSE);
    refreshVisionControl(e);
    updateKeyHint(e);
    if (e->settingsApiKey) InvalidateRect(e->settingsApiKey, nullptr, FALSE);
}

void closeSelectPopup(UiEngine* e) {
    if (e->selectPopup) {
        DestroyWindow(e->selectPopup);
        e->selectPopup = nullptr;
    }
    e->selectAnchor = nullptr;
    e->selectHover = -1;
    if (e->settingsProvider) {
        auto it = e->controls.find(e->settingsProvider);
        if (it != e->controls.end()) it->second.on = false;
        invalidateControl(e, e->settingsProvider);
    }
}

// Invalidate both in-flight replies and the list already displayed. A changed
// provider, key, policy or dialog cannot accept a result from the previous draft.
void invalidateGoModels(UiEngine* e) {
    if (!e) return;
    const bool hadCatalogue = !e->goModelsPending.empty() || !e->goModels.empty();
    ++e->goModelsCycle;
    e->goModelsPending.clear();
    e->goModelsLoadedID.clear();
    e->goModels.clear();
    if (e->settingsGoModelsButton) {
        SetWindowTextW(e->settingsGoModelsButton,uiText("603db5ed5c71e007"));
        EnableWindow(e->settingsGoModelsButton,TRUE);
    }
    if (hadCatalogue) {
        e->settingsStatusCaption={};
        e->settingsStatusText.clear();
        e->settingsStatusOk=-1;
        if (e->settingsHwnd) InvalidateRect(e->settingsHwnd,&e->settingsLayout.statusSlot,FALSE);
    }
}

// Return keyboard navigation to its trigger, never to a background window.
void dismissProviderPopup(UiEngine* e) {
    HWND anchor = e->selectAnchor;
    closeSelectPopup(e);
    if (anchor && e->settingsHwnd && GetForegroundWindow() == e->settingsHwnd &&
        IsChild(e->settingsHwnd, anchor) && IsWindowVisible(anchor) && IsWindowEnabled(anchor))
        SetFocus(anchor);
}

void applyProviderSelection(UiEngine* e, int index) {
    if (index < 0 || index >= visibleProviderCount(e)) return;
    // Only keep custom values within the same selection. Do not silently pair a
    // newly typed provider key with another provider's previously edited URL.
    if (index != e->selectedProvider) {
        e->saveReceipt.cancel();
        e->connectionReceipt.cancel();
        e->openCodeDrafts.remember(providerLabelUtf8(e->selectedProvider),
            editTextUtf8(e->settingsBaseURL), editTextUtf8(e->settingsModel));
        invalidateGoModels(e);
        resetVisionConsent(e);
        setEditTextUtf8(e->settingsApiKey, "");
        setEditTextUtf8(e->settingsBaseURL, "");
        setEditTextUtf8(e->settingsModel, "");
        if (e->settingsShareDecision) e->controls[e->settingsShareDecision].on = false;
        e->settingsStatusCaption={};
        e->settingsStatusText.clear();
        e->settingsStatusOk = -1;
        applyProviderPreset(e, providerLabelUtf8(index));
        if (const auto* draft = e->openCodeDrafts.find(providerLabelUtf8(index))) {
            setEditTextUtf8(e->settingsBaseURL, draft->url);
            setEditTextUtf8(e->settingsModel, draft->model);
        }
    }
    e->selectedProvider = index;
    syncSelectTriggerText(e);
    updateProviderFields(e);
}

LRESULT CALLBACK selectPopupProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam);

void openSelectPopup(UiEngine* e) {
    if (!e || !e->settingsProvider || !e->settingsHwnd) return;
    if (e->selectPopup) {
        closeSelectPopup(e);
        return;
    }
    static bool registered = false;
    if (!registered) {
        WNDCLASSEXW wc{};
        wc.cbSize = sizeof(wc);
        wc.lpfnWndProc = selectPopupProc;
        wc.hInstance = GetModuleHandleW(nullptr);
        wc.lpszClassName = L"LumiereSelectPopup";
        wc.hbrBackground = CreateSolidBrush(coss::kPopoverBg);
        RegisterClassExW(&wc);
        registered = true;
    }
    RECT anchor{};
    GetWindowRect(e->settingsProvider, &anchor);
    int w = anchor.right - anchor.left;
    int itemH = S(e->settingsHwnd, 34);
    int pad = S(e->settingsHwnd, 6);
    int h = pad * 2 + itemH * visibleProviderCount(e);
    int x = anchor.left;
    int y = anchor.bottom + S(e->settingsHwnd, 4);
    // Keep the popup beside its parent, including on monitors left of the primary.
    RECT work = monitorWorkArea(activeMonitor(e->settingsProvider));
    if (x + w > work.right) x = work.right - w;
    if (x < work.left) x = work.left;
    if (y + h > work.bottom) y = anchor.top - h - S(e->settingsHwnd, 4);
    if (y < work.top) y = work.top;

    e->selectPopup = CreateWindowExW(
        WS_EX_TOPMOST | WS_EX_TOOLWINDOW,
        L"LumiereSelectPopup", L"",
        WS_POPUP,
        x, y, w, h,
        nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
    if (!e->selectPopup) return;
    SetWindowLongPtrW(e->selectPopup, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(e));
    applyCossWindowChrome(e->selectPopup, false);
    e->selectAnchor = e->settingsProvider;
    e->selectHover = e->selectedProvider;
    if (auto it = e->controls.find(e->settingsProvider); it != e->controls.end()) {
        it->second.on = true;
        invalidateControl(e, e->settingsProvider);
    }
    ShowWindow(e->selectPopup, SW_SHOW);
    SetForegroundWindow(e->selectPopup);
    SetFocus(e->selectPopup);
}

int selectPopupItemAt(const UiEngine* e, HWND hwnd, int clientY) {
    int itemH = S(hwnd, 34);
    int pad = S(hwnd, 6);
    int index = (clientY - pad) / itemH;
    if (index < 0 || index >= visibleProviderCount(e)) return -1;
    if (clientY < pad || clientY >= pad + itemH * visibleProviderCount(e)) return -1;
    return index;
}

LRESULT CALLBACK selectPopupProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    UiEngine* e = reinterpret_cast<UiEngine*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (!e && msg != WM_NCDESTROY && msg != WM_DESTROY) {
        return DefWindowProcW(hwnd, msg, wParam, lParam);
    }
    switch (msg) {
    case WM_PAINT: {
        PAINTSTRUCT ps;
        HDC hdc = BeginPaint(hwnd, &ps);
        RECT rc{};
        GetClientRect(hwnd, &rc);
        int w = rc.right - rc.left, h = rc.bottom - rc.top;
        {
            PaintBuffer buffer(hdc, w, h);
            Graphics g(buffer.dc());
            g.SetSmoothingMode(SmoothingModeAntiAlias);
            g.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
            SolidBrush bg(Color(255, GetRValue(coss::kPopoverBg), GetGValue(coss::kPopoverBg), GetBValue(coss::kPopoverBg)));
            g.FillRectangle(&bg, 0, 0, w, h);
            // 1px border.
            Pen borderPen(coss::kBorder, 1.0f);
            g.DrawRectangle(&borderPen, 0.5f, 0.5f, w - 1.0f, h - 1.0f);

            FontFamily family(uiGdiPlusFamily());
            Font itemFont(&family, S(hwnd, 13.0f), FontStyleRegular, UnitPixel);
            SolidBrush textBrush(Color(255, GetRValue(coss::kFg), GetGValue(coss::kFg), GetBValue(coss::kFg)));
            SolidBrush hoverBrush(Color(255, GetRValue(coss::kMenuItemHover), GetGValue(coss::kMenuItemHover), GetBValue(coss::kMenuItemHover)));
            Pen checkPen(Color(255, GetRValue(coss::kFg), GetGValue(coss::kFg), GetBValue(coss::kFg)), S(hwnd, 1.6f));
            checkPen.SetStartCap(LineCapRound);
            checkPen.SetEndCap(LineCapRound);
            checkPen.SetLineJoin(LineJoinRound);

            int itemH = S(hwnd, 34);
            int pad = S(hwnd, 6);
            for (int i = 0; i < visibleProviderCount(e); ++i) {
                int iy = pad + i * itemH;
                if (e && i == e->selectHover) {
                    RectF hr(static_cast<REAL>(pad + S(hwnd, 3)), static_cast<REAL>(iy + S(hwnd, 2)),
                             static_cast<REAL>(w - pad * 2 - S(hwnd, 6)), static_cast<REAL>(itemH - S(hwnd, 4)));
                    GraphicsPath hp;
                    roundRectPath(hp, hr, S(hwnd, 6));
                    g.FillPath(&hoverBrush, &hp);
                }
                // Checkmark on the selected item (right side).
                if (e && i == e->selectedProvider) {
                    REAL cx = static_cast<REAL>(w - pad - S(hwnd, 16));
                    REAL cy = static_cast<REAL>(iy + itemH / 2);
                    REAL s = S(hwnd, 4);
                    g.DrawLine(&checkPen, cx - s, cy, cx - s * 0.25f, cy + s * 0.75f);
                    g.DrawLine(&checkPen, cx - s * 0.25f, cy + s * 0.75f, cx + s, cy - s * 0.8f);
                }
                StringFormat sf;
                sf.SetLineAlignment(StringAlignmentCenter);
                sf.SetTrimming(StringTrimmingEllipsisCharacter);
                RectF tr(static_cast<REAL>(pad + S(hwnd, 12)), static_cast<REAL>(iy),
                         static_cast<REAL>(w - pad * 2 - S(hwnd, 40)), static_cast<REAL>(itemH));
                g.DrawString(providerDisplayText(i), -1, &itemFont, tr, &sf, &textBrush);
            }
            g.Flush(FlushIntentionSync);
        }
        EndPaint(hwnd, &ps);
        return 0;
    }
    case WM_MOUSEMOVE: {
        int idx = selectPopupItemAt(e, hwnd, GET_Y_LPARAM(lParam));
        if (idx != e->selectHover) {
            e->selectHover = idx;
            InvalidateRect(hwnd, nullptr, FALSE);
        }
        TRACKMOUSEEVENT tme{sizeof(tme), TME_LEAVE, hwnd, 0};
        TrackMouseEvent(&tme);
        return 0;
    }
    case WM_MOUSELEAVE:
        if (e->selectHover != -1) {
            e->selectHover = -1;
            InvalidateRect(hwnd, nullptr, FALSE);
        }
        return 0;
    case WM_LBUTTONDOWN: {
        int idx = selectPopupItemAt(e, hwnd, GET_Y_LPARAM(lParam));
        if (idx >= 0 && e) {
            applyProviderSelection(e, idx);
            dismissProviderPopup(e);
        }
        return 0;
    }
    case WM_KEYDOWN:
        if (!e) break;
        if (wParam == VK_UP || wParam == VK_DOWN) {
            int cur = e->selectHover < 0 ? e->selectedProvider : e->selectHover;
            int next = cur + (wParam == VK_DOWN ? 1 : -1);
            if (next < 0) next = visibleProviderCount(e) - 1;
            if (next >= visibleProviderCount(e)) next = 0;
            e->selectHover = next;
            InvalidateRect(hwnd, nullptr, FALSE);
            return 0;
        }
        if (wParam == VK_RETURN) {
            int idx = e->selectHover >= 0 ? e->selectHover : e->selectedProvider;
            applyProviderSelection(e, idx);
            dismissProviderPopup(e);
            return 0;
        }
        if (wParam == VK_ESCAPE) {
            dismissProviderPopup(e);
            return 0;
        }
        break;
    case WM_ACTIVATE:
        if (e && LOWORD(wParam) == WA_INACTIVE) {
            closeSelectPopup(e);
        }
        return 0;
    case WM_ERASEBKGND:
        return 1;
    case WM_DESTROY:
        if (e) {
            e->selectPopup = nullptr;
            e->selectAnchor = nullptr;
            e->selectHover = -1;
            if (e->settingsProvider) {
                auto it = e->controls.find(e->settingsProvider);
                if (it != e->controls.end()) it->second.on = false;
                invalidateControl(e, e->settingsProvider);
            }
        }
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

// ---------------------------------------------------------------------------
// Status labels
// ---------------------------------------------------------------------------

const wchar_t* stateLabel(int state) {
    switch (state) {
    case 1: return uiText("644574cc347485de");
    case 2: return uiText("d8e0fdc39d02809d");
    case 3: return uiText("340b3e6cfbce5075");
    case 4: return uiText("3ae809e1b00f6376");
    case 5: return uiText("377178a93d3907f9");
    case 6: return uiText("ef6b6b7eaa6a962a");
    case 7: return uiText("6dba8ec2689fbc05");
    case 8: return uiText("0be593cb641650ec");
    default: return uiText("039eb59231cce07c");
    }
}

const wchar_t* objectiveCaption(UiEngine* e) {
    return e->sessionAvailable && (e->showObjective || e->pillState == 8)
        ? e->objective.caption(e->pillState) : nullptr;
}

std::wstring pillStateTitle(UiEngine* e) {
    if (const auto* caption = objectiveCaption(e)) return caption;
    return e->pillTitle.empty() ? std::wstring(stateLabel(e->pillState)) : wideFromUtf8(e->pillTitle);
}

// ---------------------------------------------------------------------------
// Pill (status overlay) rendering — coss floating capsule / AlertDialog
// ---------------------------------------------------------------------------

// Visible confirmation risk label (PT-PT). The wire value in confirmRisk is
// never rewritten or shown raw: unknown values read "N\u00c3O INDICADO"
// instead of leaking an internal/English token onto the card.
std::wstring visibleRiskLabel(const std::string& wire, int language) {
    std::wstring value = wideFromUtf8(wire.c_str());
    for (auto& c : value) c = static_cast<wchar_t>(towlower(c));
    if (value.empty() || value == L"medium" || value == L"medio" || value == L"m\u00e9dio")
        return uiTextFor("490992804788dbc0", language);
    if (value == L"none" || value == L"nenhum") return uiTextFor("5ca2dd06f3e02daf", language);
    if (value == L"low" || value == L"baixo") return uiTextFor("1f62844836c012c6", language);
    if (value == L"high" || value == L"alto") return uiTextFor("7272e8923e989e2a", language);
    if (value == L"blocked" || value == L"bloqueado") return uiTextFor("52fc523baf24cb46", language);
    return uiTextFor("cf12bc7a386a4aec", language);
}

struct PillLayout {
    int width = 0;
    int height = 0;
    int footerHeight = 0; // confirmation only, physical pixels
    bool confirmStacked = false;
    RECT stopButton{};
    RECT approveButton{};
    RECT denyButton{};
};

PillLayout computePillLayout(UiEngine* e, HWND dpiHwnd, Graphics& measureG) {
    PillLayout layout;
    UINT dpi = dpiForWindow(dpiHwnd);
    auto px = [&](float v) { return v * static_cast<float>(dpi) / 96.0f; };
    FontFamily family(uiGdiPlusFamily());
    FontFamily monoFam(pickFamily(L"Cascadia Mono", L"Consolas"));
    Font titleFont(&family, px(13), FontStyleBold, UnitPixel);
    Font detailFont(&family, px(11.5f), FontStyleRegular, UnitPixel);
    Font smallFont(&family, px(11), FontStyleRegular, UnitPixel);
    Font monoFont(&monoFam, px(11), FontStyleRegular, UnitPixel);
    Font confirmTitleFont(&family, px(14), FontStyleBold, UnitPixel);
    Font summaryFont(&family, px(12.5f), FontStyleRegular, UnitPixel);
    Font buttonFont(&family, px(12), FontStyleBold, UnitPixel);

    bool confirming = (e->pillState == 4);
    std::wstring title = pillStateTitle(e);
    std::wstring detail = wideFromUtf8(e->pillDetail);
    std::wstring summary = wideFromUtf8(e->confirmSummary.c_str());
    // A live decision keeps the language (and therefore geometry) it was
    // presented in; an ACK mid-confirmation applies to the next decision.
    std::wstring risk = visibleRiskLabel(e->confirmRisk, e->confirmLanguage);

    if (confirming) {
        REAL padX = px(18), padY = px(16);
        const int lang = e->confirmLanguage;
        // Measure with the same face/weight/size that draws each label.
        // Consent buttons are never truncated: they grow to measured text
        // plus padding, the cue ellipsizes first, the card widens next and
        // the buttons stack only when the work area is too narrow.
        SizeF titleSize = measureText(measureG, uiTextFor("97efbb872032313d", lang), confirmTitleFont, px(1000));
        std::wstring countdown = std::to_wstring(e->confirmRemaining) + uiTextFor("043a718774c572bd", lang);
        SizeF countSize = measureText(measureG, countdown, smallFont, px(200));
        SizeF riskSize = measureText(measureG, risk, smallFont, px(400));
        const REAL badgeW = riskSize.Width + px(22);
        const REAL headerW = padX + titleSize.Width + px(10) + badgeW + px(12) +
                             countSize.Width + px(8) + padX;
        const REAL approveW = max(px(92),
            measureText(measureG, uiTextFor("c764f8c3621fb0ab", lang), buttonFont, px(400)).Width + px(32));
        const REAL denyW = max(px(88),
            measureText(measureG, uiTextFor("ce432849d60ed1ca", lang), buttonFont, px(400)).Width + px(32));
        const REAL footerW = padX + denyW + px(10) + approveW + padX;
        const RECT work = monitorWorkArea(e->confirmMonitor ? e->confirmMonitor : activeMonitor());
        const REAL workW = static_cast<REAL>(work.right - work.left);
        const REAL workH = static_cast<REAL>(work.bottom - work.top);
        std::wstring hint = wideFromUtf8(e->confirmHint.empty() ? e->confirmInvitation : e->confirmHint);
        // Widen in steps so a long summary fits the work-area height
        // instead of failing closed; the review window remains the full
        // scrollable text. Fail closed only when no width can fit.
        REAL chosenW = max(px(440), max(headerW, footerW));
        REAL chosenH = 0;
        bool stacked = false;
        for (REAL candidate : {chosenW, px(520), px(600), px(680), px(760)}) {
            if (candidate < chosenW) continue;
            const bool stackHere = candidate < footerW;
            const REAL footerH = stackHere ? px(104) : px(56);
            SizeF summarySize = measureText(measureG, summary, summaryFont, candidate - padX * 2);
            SizeF hintSize = hint.empty() ? SizeF(0, 0)
                : measureText(measureG, hint, smallFont, candidate - padX * 2);
            const REAL hintBlock = hint.empty() ? 0 : px(6) + hintSize.Height;
            const REAL height = padY + px(30) + px(12) + summarySize.Height +
                                hintBlock + px(14) + footerH + padY;
            chosenW = candidate; chosenH = height; stacked = stackHere;
            if (candidate + px(24) <= workW && height + px(42) <= workH) break;
        }
        if (chosenW + px(24) > workW && footerW > workW - px(24)) {
            // Narrow work area: stack full-width consent buttons.
            stacked = true;
            chosenW = max(px(280), min(chosenW, workW - px(24)));
            SizeF summarySize = measureText(measureG, summary, summaryFont, chosenW - padX * 2);
            SizeF hintSize = hint.empty() ? SizeF(0, 0)
                : measureText(measureG, hint, smallFont, chosenW - padX * 2);
            const REAL hintBlock = hint.empty() ? 0 : px(6) + hintSize.Height;
            chosenH = padY + px(30) + px(12) + summarySize.Height + hintBlock +
                      px(14) + px(104) + padY;
        }
        layout.width = static_cast<int>(chosenW);
        layout.height = static_cast<int>(chosenH);
        layout.footerHeight = static_cast<int>(stacked ? px(104) : px(56));
        layout.confirmStacked = stacked;
        const REAL btnH = px(32);
        if (stacked) {
            const REAL approveY = layout.height - padY - btnH;
            const REAL denyY = approveY - px(8) - btnH;
            layout.approveButton = {static_cast<LONG>(padX), static_cast<LONG>(approveY),
                                    static_cast<LONG>(layout.width - padX), static_cast<LONG>(approveY + btnH)};
            layout.denyButton = {static_cast<LONG>(padX), static_cast<LONG>(denyY),
                                 static_cast<LONG>(layout.width - padX), static_cast<LONG>(denyY + btnH)};
        } else {
            const REAL btnY = layout.height - padY - btnH;
            layout.approveButton = {static_cast<LONG>(layout.width - padX - approveW), static_cast<LONG>(btnY),
                                    static_cast<LONG>(layout.width - padX), static_cast<LONG>(btnY + btnH)};
            layout.denyButton = {static_cast<LONG>(layout.width - padX - approveW - px(10) - denyW), static_cast<LONG>(btnY),
                                 static_cast<LONG>(layout.width - padX - approveW - px(10)), static_cast<LONG>(btnY + btnH)};
        }
        return layout;
    }

    // Normal pill.
    REAL padX = px(14), padY = px(12);
    REAL textX = px(54);
    REAL maxTextW = px(430);
    SizeF titleSize = measureText(measureG, title, titleFont, maxTextW);
    SizeF detailSize = detail.empty() ? SizeF(0, 0) : measureText(measureG, detail, detailFont, maxTextW);
    bool canStop = (e->pillState == 1 || e->pillState == 2 || e->pillState == 3 || e->pillState == 5);
    REAL stopW = canStop ? px(36) : (e->pillState == 8 ? px(30) : 0);
    if (e->pillState == 1) stopW += px(59);
    bool hasDetail = !detail.empty();
    REAL contentW = textX + max(titleSize.Width, detailSize.Width);
    layout.width = static_cast<int>(min(px(560.0f), contentW + padX + stopW + px(16)));
    layout.width = max(layout.width, static_cast<int>(px(e->pillState == 1 ? 268 : (e->pillState == 3 ? 254 : 230))));
    REAL textBlockH = hasDetail ? titleSize.Height + px(3) + detailSize.Height
                                : titleSize.Height;
    layout.height = static_cast<int>(padY * 2 + textBlockH);
    layout.height = max(layout.height, static_cast<int>(px(56)));
    if (canStop) {
        REAL bh = px(30);
        layout.stopButton = {static_cast<LONG>(layout.width - padX - bh),
                             static_cast<LONG>((layout.height - bh) / 2),
                             static_cast<LONG>(layout.width - padX),
                             static_cast<LONG>((layout.height + bh) / 2)};
    }
    return layout;
}

// Draws a coss Badge pill (tinted fill + border + dot + text).
void drawBadge(Graphics& g, const RectF& rc, const std::wstring& text, Font& font,
               COLORREF dotColor, const Color& fill, const Color& border, const Color& textColor,
               REAL lineHeight=0.0f) {
    const REAL metric=lineHeight>0 ? lineHeight : rc.Height;
    GraphicsPath path;
    roundRectPath(path, rc, metric / 2);
    SolidBrush fb(fill);
    g.FillPath(&fb, &path);
    Pen bp(border, 1.0f);
    g.DrawPath(&bp, &path);
    // Dot.
    REAL dot = metric * 0.32f;
    REAL dx = rc.X + metric * 0.32f;
    REAL dy = rc.Y + (rc.Height - dot) / 2;
    SolidBrush db(Color(255, GetRValue(dotColor), GetGValue(dotColor), GetBValue(dotColor)));
    g.FillEllipse(&db, dx, dy, dot, dot);
    // Text after dot.
    SolidBrush tb(textColor);
    StringFormat sf;
    sf.SetLineAlignment(StringAlignmentCenter);
    sf.SetTrimming(StringTrimmingEllipsisCharacter);
    RectF tr(rc.X + metric * 0.75f, rc.Y, rc.Width - metric * 0.85f, rc.Height);
    g.DrawString(text.c_str(), -1, &font, tr, &sf, &tb);
}

// Four compass points and four stepped Art Deco wings, reconstructed from symbol 07.
// No clock input: the mark remains stationary (also while listening).
void drawLumiereStar(Graphics& g, REAL x, REAL y, REAL r, bool highContrast, bool lightSurface=false) {
    // Same beam/star geometry; burnished gold keeps it visible on light glass.
    const COLORREF ink=highContrast ? GetSysColor(COLOR_WINDOWTEXT) :
        lightSurface ? RGB(134,88,18) : RGB(232,183,91);
    SolidBrush wing(highContrast ? colorFromRgb(ink) : lightSurface ? Color(255,102,70,19) : Color(255,198,150,71)),
        core(colorFromRgb(ink));
    for (int q = 0; q < 4; ++q) {
        const auto saved = g.Save();
        g.TranslateTransform(x,y); g.RotateTransform(90.0f*q);
        PointF step[]={{.14f*r,-.17f*r},{.22f*r,-.57f*r},{.34f*r,-.57f*r},{.34f*r,-.42f*r},
                       {.48f*r,-.42f*r},{.48f*r,-.29f*r},{.63f*r,-.29f*r},{.63f*r,-.21f*r}};
        g.FillPolygon(&wing,step,8); g.Restore(saved);
    }
    PointF star[]={{x,y-r},{x+.15f*r,y-.16f*r},{x+.94f*r,y},{x+.15f*r,y+.16f*r},
                   {x,y+r},{x-.15f*r,y+.16f*r},{x-.94f*r,y},{x-.15f*r,y-.16f*r}};
    g.FillPolygon(&core,star,8);
}

void hidePill(UiEngine* e);
void closeConfirmationReview(UiEngine* e);
void closeTrainingPreview(UiEngine* e);
void requestTrainingPreview(UiEngine* e, const char* scenario);
void showTrainingPreview(UiEngine* e, const std::string& requestId, const std::string& text, bool isPreview);
void updateConfirmationReview(UiEngine* e);
bool showConfirmationReview(UiEngine* e);

// A stale bitmap must never resolve a different request. Fail closed if its
// controls cannot be presented, including when a display has been disconnected.
void finishPillDecision(UiEngine* e, int action) {
    const std::string id = e->pillState == 4 ? e->confirmId : std::string{};
    // An approval can never land while the session is unavailable (locked,
    // disconnected, or WTS registration failed), however it was triggered.
    if (action == 2 && (!e->sessionAvailable || !e->confirmDeadline ||
                        GetTickCount64() >= e->confirmDeadline)) action = 3;
    hidePill(e);
    if (!id.empty()) fireAction(e, action, id.c_str());
}

lumiere_capsule::Box pillBox(const RECT& r) { return {r.left,r.top,r.right,r.bottom}; }
void invalidatePillPresentation(UiEngine* e) {
    e->pillGesture.invalidate(GetTickCount());
    // ReleaseCapture can synchronously re-enter the window procedure. Never hold a rect lock.
    if (e->pillHwnd && GetCapture()==e->pillHwnd) ReleaseCapture();
}
bool renderPill(UiEngine* e) {
    auto failed = [&]() { finishPillDecision(e, 3); return false; };
    if (!e->pillHwnd) return failed();
    if (e->pillState == 4 && (!e->confirmDeadline || GetTickCount64() >= e->confirmDeadline)) return failed();

    const HMONITOR display = e->pillState == 4 && e->confirmMonitor ? e->confirmMonitor : activeMonitor();
    const HWND foreground = GetForegroundWindow();
    // Size on the destination monitor immediately, including when reduced motion prevents a second draw.
    HWND dpiHwnd = foreground && MonitorFromWindow(foreground,MONITOR_DEFAULTTONEAREST) == display
        ? foreground : e->pillHwnd;
    UINT dpi = dpiForWindow(dpiHwnd);
    auto px = [&](float v) { return v * static_cast<float>(dpi) / 96.0f; };

    // Measure with a scratch surface first.
    LayeredSurface scratch;
    if (!scratch.create(8, 8)) return failed();
    Graphics measureG(scratch.memDC);
    if (measureG.GetLastStatus() != Ok) return failed();
    measureG.SetSmoothingMode(SmoothingModeAntiAlias);
    measureG.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
    PillLayout layout = computePillLayout(e, dpiHwnd, measureG);
    if (measureG.GetLastStatus() != Ok) return failed();

    int shadowPad = static_cast<int>(px(12));
    int extraBottom = static_cast<int>(px(8));
    int surfW = layout.width + shadowPad * 2;
    int surfH = layout.height + shadowPad * 2 + extraBottom;
    REAL cardX = static_cast<REAL>(shadowPad);
    REAL cardY = static_cast<REAL>(shadowPad);
    RECT workArea = monitorWorkArea(display);
    if (e->pillState == 4) {
        MONITORINFO current{}; current.cbSize = sizeof(current);
        // A clipped or relocated confirmation cannot be approved safely.
        if (!display || !GetMonitorInfoW(display, &current) ||
            surfW > workArea.right - workArea.left ||
            surfH + static_cast<int>(px(18)) > workArea.bottom - workArea.top) return failed();
    }

    LayeredSurface surface;
    if (!surface.create(surfW, surfH)) return failed();
    // Render to the PARGB DIB directly: GDI context painting can discard its alpha byte.
    Bitmap pixels(surfW, surfH, surfW*4, PixelFormat32bppPARGB, static_cast<BYTE*>(surface.bits));
    if (pixels.GetLastStatus() != Ok) return failed();
    Graphics g(&pixels);
    if (g.GetLastStatus() != Ok) return failed();
    g.SetSmoothingMode(SmoothingModeAntiAlias);
    g.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
    g.SetCompositingQuality(CompositingQualityHighQuality);

    RectF card(cardX, cardY, static_cast<REAL>(layout.width), static_cast<REAL>(layout.height));
    REAL radius = e->pillState == 4 ? px(14) : card.Height/2;
    if (e->pillState != 4) {
        // Capsule when the content is single-line-ish.
        radius = min(radius, card.Height / 2);
    }
    GraphicsPath cardPath;
    roundRectPath(cardPath, card, radius);

    // Soft layered drop shadow (3 passes, offset downward).
    for (int i = 0; i < 3; ++i) {
        REAL off = px(3 + i * 3);
        REAL grow = px(i * 1.5f);
        GraphicsPath sp;
        roundRectPath(sp, RectF(card.X - grow, card.Y - grow + off,
                                card.Width + grow * 2, card.Height + grow * 2), radius + grow);
        int alpha = 16 - i * 5;
        SolidBrush sb(Color(alpha, 0, 0, 0));
        g.FillPath(&sb, &sp);
    }

    // Card surface: #16161A at high alpha + 1px border + top sheen.
    const bool highContrast = e->contrastPill;
    // Never change a pending confirmation or error's approved dark/opaque treatment.
    const bool lightTheme=lightBarTheme(e) && e->pillState!=4 && e->pillState!=7;
    const bool decision=e->pillState==4, protectedSurface=decision || e->pillState==7;
    const COLORREF background=highContrast ? GetSysColor(COLOR_WINDOW) :
        decision ? static_cast<COLORREF>(lumiere_themes::kRiskBackground.colorRef()) :
        protectedSurface ? coss::kPillBg : barSurface(e);
    const COLORREF mainInk=highContrast ? GetSysColor(COLOR_WINDOWTEXT) :
        decision ? static_cast<COLORREF>(lumiere_themes::kRiskForeground.colorRef()) :
        protectedSurface ? coss::kFg : barText(e);
    const COLORREF secondaryInk=highContrast || decision ? mainInk :
        protectedSurface ? coss::kFgSecondary : barText(e,true);
    // Maintain contrast for decisions and errors. The neutral veil of normal states
    // lets the actual wallpaper through; white rim/reflection do not tint it gold.
    // Confirmation/error stay opaque under every appearance preference.
    const BYTE alpha = e->allowGlass && e->pillState != 4 && e->pillState != 7
        ? barAlpha(e,e->glassDensity==GlassDensity::dense ? 218 : 177) : 255;
    SolidBrush veil(colorFromRgb(background, alpha)); g.FillPath(&veil,&cardPath);
    Pen rim(highContrast ? colorFromRgb(GetSysColor(COLOR_WINDOWTEXT)) :
        lightTheme ? colorFromRgb(kLightBarBorder,150) : Color(110,215,221,231),px(1));
    g.DrawPath(&rim,&cardPath);
    if (e->allowGlass && e->pillState != 4) {
        const auto saved = g.Save(); g.SetClip(&cardPath);
        const BYTE sheen=e->glassDensity==GlassDensity::dense ? 26 : 52;
        LinearGradientBrush reflection(RectF(card.X,card.Y,card.Width,card.Height),Color(sheen,255,255,255),
                                       Color(0,255,255,255),LinearGradientModeForwardDiagonal);
        g.FillRectangle(&reflection,card); g.Restore(saved);
    }

    FontFamily family(uiGdiPlusFamily());
    FontFamily monoFam(pickFamily(L"Cascadia Mono", L"Consolas"));
    Font titleFont(&family, px(13), FontStyleBold, UnitPixel);
    Font detailFont(&family, px(11.5f), FontStyleRegular, UnitPixel);
    Font smallFont(&family, px(11), FontStyleRegular, UnitPixel);
    Font buttonFont(&family, px(12), FontStyleBold, UnitPixel);
    Font confirmTitleFont(&family, px(14), FontStyleBold, UnitPixel);
    Font summaryFont(&family, px(12.5f), FontStyleRegular, UnitPixel);
    Font monoFont(&monoFam, px(11), FontStyleRegular, UnitPixel);

    const COLORREF hcText = GetSysColor(COLOR_WINDOWTEXT);
    SolidBrush fgBrush(colorFromRgb(mainInk));
    SolidBrush mutedBrush(colorFromRgb(secondaryInk));
    SolidBrush secondaryBrush(colorFromRgb(secondaryInk));

    // Convert card-local rects to surface coords for button hit storage.
    auto toSurface = [&](const RECT& rc) {
        return RECT{static_cast<LONG>(cardX + rc.left), static_cast<LONG>(cardY + rc.top),
                    static_cast<LONG>(cardX + rc.right), static_cast<LONG>(cardY + rc.bottom)};
    };

    if (e->pillState == 4) {
        // ---- coss AlertDialog ----
        REAL padX = px(18), padY = px(16);
        // Header row: title + risk badge + countdown.
        StringFormat nf;
        nf.SetFormatFlags(StringFormatFlagsNoWrap);
        g.DrawString(uiTextFor("97efbb872032313d", e->confirmLanguage), -1, &confirmTitleFont,
                     PointF(card.X + padX, card.Y + padY), &nf, &fgBrush);
        SizeF titleSize = measureText(g, uiTextFor("97efbb872032313d", e->confirmLanguage), confirmTitleFont, px(1000));

        // Risk badge: PT-PT label only; confirmRisk (wire) stays untouched.
        std::wstring risk = visibleRiskLabel(e->confirmRisk, e->confirmLanguage);
        COLORREF dotColor = coss::kWarningDot;
        Color badgeFill = coss::kWarningBadgeFill;
        Color badgeBorder = coss::kWarningBadgeBorder;
        Color badgeText = Color(255, GetRValue(coss::kWarningText), GetGValue(coss::kWarningText), GetBValue(coss::kWarningText));
        if (risk == uiTextFor("7272e8923e989e2a", e->confirmLanguage) || risk == uiTextFor("52fc523baf24cb46", e->confirmLanguage)) {
            dotColor = coss::kDestructiveDot;
            badgeFill = coss::kDestructiveBadgeFill;
            badgeBorder = coss::kDestructiveBadgeBorder;
            badgeText = Color(255, GetRValue(coss::kDestructiveText), GetGValue(coss::kDestructiveText), GetBValue(coss::kDestructiveText));
        } else if (risk == uiTextFor("1f62844836c012c6", e->confirmLanguage) || risk == uiTextFor("5ca2dd06f3e02daf", e->confirmLanguage)) {
            dotColor = coss::kSuccessDot;
            badgeFill = coss::kSuccessBadgeFill;
            badgeBorder = coss::kSuccessBadgeBorder;
            badgeText = Color(255, GetRValue(coss::kSuccessText), GetGValue(coss::kSuccessText), GetBValue(coss::kSuccessText));
        }
        if (highContrast) {
            dotColor = hcText;
            badgeFill = colorFromRgb(background);
            badgeBorder = badgeText = colorFromRgb(hcText);
        }
        SizeF riskSize = measureText(g, risk, smallFont, px(400));
        REAL badgeW = riskSize.Width + px(22);
        REAL badgeH = px(20);
        RectF badgeRect(card.X + padX + titleSize.Width + px(10), card.Y + padY + px(4), badgeW, badgeH);
        drawBadge(g, badgeRect, risk, smallFont, dotColor, badgeFill, badgeBorder, badgeText);

        // Countdown, right aligned, monospace.
        std::wstring countdown = std::to_wstring(e->confirmRemaining) + uiTextFor("043a718774c572bd", e->confirmLanguage);
        SizeF cs = measureText(g, countdown, smallFont, px(200));
        StringFormat cf;
        cf.SetAlignment(StringAlignmentFar);
        cf.SetLineAlignment(StringAlignmentCenter);
        RectF countRect(card.X + card.Width - padX - cs.Width - px(8),
                        card.Y + padY + px(4), cs.Width + px(8), badgeH);
        if (badgeRect.GetRight() > countRect.X) return failed();
        g.DrawString(countdown.c_str(), -1, &smallFont, countRect, &cf, &mutedBrush);

        // Summary.
        REAL summaryTop = card.Y + padY + px(30) + px(12);
        RectF summaryBox(card.X + padX, summaryTop, card.Width - padX * 2,
                         card.Height - (summaryTop - card.Y) - layout.footerHeight - px(14));
        if (summaryBox.Height > 1) {
            std::wstring summary = wideFromUtf8(e->confirmSummary);
            std::wstring hint = wideFromUtf8(e->confirmHint.empty() ? e->confirmInvitation : e->confirmHint);
            SizeF summarySize = measureText(g, summary, summaryFont, summaryBox.Width);
            SizeF hintSize = hint.empty() ? SizeF(0, 0) : measureText(g, hint, smallFont, summaryBox.Width);
            REAL hintBlock = hint.empty() ? 0 : px(6) + hintSize.Height;
            if (summary.empty() || summarySize.Height <= 0 || summarySize.Height > summaryBox.Height - hintBlock)
                return failed();
            REAL summaryHeight = summarySize.Height;
            drawWrappedText(g, summary, summaryFont, secondaryBrush,
                            RectF(summaryBox.X, summaryBox.Y, summaryBox.Width, summaryHeight));
            if (!hint.empty() && summaryBox.Height - hintBlock > 0) {
                REAL hintY = summaryBox.Y + summaryHeight + px(6);
                RectF hintBox(summaryBox.X, hintY, summaryBox.Width,
                              min(hintSize.Height, summaryBox.Y + summaryBox.Height - hintY));
                drawWrappedText(g, hint, smallFont, mutedBrush, hintBox);
            }
        }

        // Footer divider.
        REAL divY = card.Y + card.Height - layout.footerHeight;
        Pen divPen(colorFromRgb(highContrast ? hcText : coss::kSeparator), 1.0f);
        g.DrawLine(&divPen, card.X + px(12), divY, card.X + card.Width - px(12), divY);

        // The native tray/hotkey can open the same question as real Windows controls.
        if (e->enableShell && !layout.confirmStacked) {
            StringFormat cue; cue.SetLineAlignment(StringAlignmentCenter);
            cue.SetTrimming(StringTrimmingEllipsisCharacter);
            const REAL cueX = card.X + px(18);
            const RectF cueRect(cueX, card.Y+layout.denyButton.top,
                max(px(12),card.X+layout.denyButton.left-cueX-px(12)),px(32));
            g.DrawString(uiTextFor("87ea15217d18218f", e->confirmLanguage),
                         -1,&smallFont,cueRect,&cue,&mutedBrush);
        }
        // Buttons: Recusar (destructive outline), Aprovar (primary).
        auto drawActionButton = [&](const RECT& rcCard, const wchar_t* label, bool primary, int hoverId) {
            RectF br(static_cast<REAL>(rcCard.left) + cardX, static_cast<REAL>(rcCard.top) + cardY,
                     static_cast<REAL>(rcCard.right - rcCard.left), static_cast<REAL>(rcCard.bottom - rcCard.top));
            bool hov = (e->pillHoverButton == hoverId);
            GraphicsPath bp;
            roundRectPath(bp, br, px(8));
            if (highContrast) {
                SolidBrush fb(colorFromRgb(GetSysColor(hov ? COLOR_HIGHLIGHT : COLOR_BTNFACE)));
                SolidBrush tb(colorFromRgb(GetSysColor(hov ? COLOR_HIGHLIGHTTEXT : COLOR_BTNTEXT)));
                Pen pen(colorFromRgb(hcText), px(1));
                g.FillPath(&fb, &bp); g.DrawPath(&pen, &bp);
                StringFormat bf;
                bf.SetAlignment(StringAlignmentCenter);
                bf.SetFormatFlags(StringFormatFlagsNoWrap);
                bf.SetLineAlignment(StringAlignmentCenter);
                g.DrawString(label, -1, &buttonFont, br, &bf, &tb);
            } else if (primary) {
                COLORREF fill = hov ? coss::kPrimaryHover : coss::kPrimary;
                SolidBrush fb(Color(255, GetRValue(fill), GetGValue(fill), GetBValue(fill)));
                g.FillPath(&fb, &bp);
                SolidBrush tb(Color(255, GetRValue(coss::kPrimaryFg), GetGValue(coss::kPrimaryFg), GetBValue(coss::kPrimaryFg)));
                StringFormat bf;
                bf.SetAlignment(StringAlignmentCenter);
                bf.SetFormatFlags(StringFormatFlagsNoWrap);
                bf.SetLineAlignment(StringAlignmentCenter);
                g.DrawString(label, -1, &buttonFont, br, &bf, &tb);
            } else {
                SolidBrush fb(hov ? coss::kDestructiveHoverFill : coss::kDestructiveFill);
                g.FillPath(&fb, &bp);
                Pen pen(hov ? coss::kDestructiveHoverBorder : coss::kDestructiveBorder, 1.0f);
                g.DrawPath(&pen, &bp);
                SolidBrush tb(Color(255, GetRValue(coss::kDestructiveText), GetGValue(coss::kDestructiveText), GetBValue(coss::kDestructiveText)));
                StringFormat bf;
                bf.SetAlignment(StringAlignmentCenter);
                bf.SetFormatFlags(StringFormatFlagsNoWrap);
                bf.SetLineAlignment(StringAlignmentCenter);
                g.DrawString(label, -1, &buttonFont, br, &bf, &tb);
            }
        };
        drawActionButton(layout.denyButton, uiTextFor("ce432849d60ed1ca", e->confirmLanguage), false, 3);
        drawActionButton(layout.approveButton, uiTextFor("c764f8c3621fb0ab", e->confirmLanguage), true, 2);
    } else {
        const COLORREF text=mainInk;
        const COLORREF light=highContrast ? text : lightTheme ? kLightBarMotion : RGB(182,224,246);
        SolidBrush waves(colorFromRgb(light)), titleBrush(colorFromRgb(text));
        SolidBrush detailBrush(colorFromRgb(secondaryInk));
        const REAL mid = card.Y+card.Height/2, starX = card.X+px(27);
        const float phase = e->animatePill ? static_cast<float>(e->pillAnimPhase % 44)/44.0f : 0.0f;
        drawLumiereStar(g,starX,mid,px(14),highContrast,lightTheme);
        if (e->pillState == 2) {
            const REAL r=px(19);
            Pen bright(colorFromRgb(light),px(1.6f)), dim(colorFromRgb(light,148),px(1));
            g.DrawArc(&bright,starX-r,mid-r,2*r,2*r,-122.0f+phase*360,80.0f);
            g.DrawArc(&dim,starX-r,mid-r,2*r,2*r,64.0f+phase*360,48.0f);
        }
        const bool stop = layout.stopButton.right > layout.stopButton.left;
        REAL textX=card.X+px(54), right=stop ? card.X+layout.stopButton.left-px(12) : card.GetRight()-px(15);
        if (e->pillState == 1) {
            // Ordered as on the original Mac: mark, measured level, title, stop.
            const float rms=e->audioLevel.load(); const float shape[]={.48f,.8f,1.f,.72f,.55f,.81f,.46f};
            for (int i=0;i<7;++i) {
                const REAL bh=px(3)+px(19)*(e->animatePill ? rms*shape[i] : .26f*shape[i]);
                RectF bar(textX+px(5*i),mid-bh/2,px(3.2f),bh);
                GraphicsPath bp; roundRectPath(bp,bar,px(1.5f)); g.FillPath(&waves,&bp);
            }
            textX+=px(47);
        }
        if (e->pillState == 3) {
            const REAL band=px(62), a=textX, b=(std::max)(a,card.GetRight()-px(26)-band);
            const REAL x=a+(b-a)*(.5f-.5f*std::cos(phase*6.2831853f)), y=card.GetBottom()-px(4);
            for (int i=0;i<16;++i) {
                const REAL t=(i+.5f)/16.0f;
                Pen p(colorFromRgb(light,static_cast<BYTE>(45+135*std::sin(t*3.14159265f))),px(1.5f));
                g.DrawLine(&p,x+band*i/16,y,x+band*(i+1)/16,y);
            }
        }
        if (e->pillState == 8) {
            right-=px(26);
            const REAL pulse=e->animatePill ? static_cast<REAL>(lumiere_motion::pulseEnvelope(e->pillAnimPhase,8)) : 0.0f;
            const REAL inset=px(3)+pulse*px(1.5f);
            RectF inner(card.X+inset,card.Y+inset,card.Width-2*inset,card.Height-2*inset);
            GraphicsPath path; roundRectPath(path,inner,inner.Height/2);
            Pen edge(colorFromRgb(light,135),px(1)); g.DrawPath(&edge,&path);
            Pen tick(colorFromRgb(text),px(2.4f)); const REAL x=card.GetRight()-px(28);
            g.DrawLine(&tick,x-px(6),mid,x-px(2),mid+px(4)); g.DrawLine(&tick,x-px(2),mid+px(4),x+px(8),mid-px(6));
        }
        const auto title=pillStateTitle(e), detail=wideFromUtf8(e->pillDetail);
        StringFormat nf; nf.SetFormatFlags(StringFormatFlagsNoWrap); nf.SetTrimming(StringTrimmingEllipsisCharacter);
        const REAL textW=(std::max)(px(16),right-textX), ty=detail.empty() ? mid-px(10) : card.Y+px(9);
        g.DrawString(title.c_str(),-1,&titleFont,RectF(textX,ty,textW,px(22)),&nf,&titleBrush);
        if (!detail.empty()) g.DrawString(detail.c_str(),-1,&detailFont,RectF(textX,ty+px(20),textW,px(20)),&nf,&detailBrush);
        if (stop) {
            const REAL x=card.X+layout.stopButton.left, y=card.Y+layout.stopButton.top;
            const REAL d=static_cast<REAL>(layout.stopButton.right-layout.stopButton.left);
            SolidBrush back(colorFromRgb(highContrast ? GetSysColor(COLOR_BTNFACE) :
                lightTheme ? (e->pillHoverButton==1 ? RGB(195,202,214) : RGB(220,225,233)) :
                (e->pillHoverButton==1 ? RGB(74,76,83) : RGB(51,53,60))));
            g.FillEllipse(&back,x,y,d,d);
            SolidBrush ink(colorFromRgb(highContrast ? GetSysColor(COLOR_BTNTEXT) : mainInk));
            RectF sq(x+d/2-px(4),y+d/2-px(4),px(8),px(8)); GraphicsPath sp;
            roundRectPath(sp,sq,px(1.6f)); g.FillPath(&ink,&sp);
        }
    }

    g.Flush(FlushIntentionSync);
    if (g.GetLastStatus() != Ok) return failed();
    // A pending decision is pinned to the monitor on which it appeared.
    int x = workArea.left + (workArea.right - workArea.left - surfW) / 2;
    int y = workArea.top + static_cast<int>(px(18));
    if (!presentLayered(e->pillHwnd, surface, x, y)) return failed();
    ShowWindow(e->pillHwnd, SW_SHOWNOACTIVATE);
    if (!IsWindowVisible(e->pillHwnd)) return failed();

    {
        std::lock_guard<std::mutex> lock(e->pillRectMutex);
        // pillScreenRect = visible card bounds only (excludes shadow margin).
        e->pillScreenRect = {x + shadowPad, y + shadowPad,
                             x + shadowPad + layout.width, y + shadowPad + layout.height};
        e->pillApproveRectLocal = toSurface(layout.approveButton);
        e->pillDenyRectLocal = toSurface(layout.denyButton);
        e->pillStopRectLocal = toSurface(layout.stopButton);
        e->pillGesture.publish({{x,y,x+surfW,y+surfH},pillBox(e->pillApproveRectLocal),
            pillBox(e->pillDenyRectLocal)},GetTickCount());
    }
    e->pillVisible.store(true);
    return true;
}

void refreshObjective(UiEngine* e) {
    if (!e->pillHwnd || !e->pillVisible.load() || e->pillState == 4) return;
    const auto* caption = objectiveCaption(e);
    SetWindowTextW(e->pillHwnd, caption ? caption : stateLabel(e->pillState));
    NotifyWinEvent(EVENT_OBJECT_NAMECHANGE,e->pillHwnd,OBJID_WINDOW,CHILDID_SELF);
    renderPill(e);
}

void fenceObjective(UiEngine* e) {
    retireLocalGuide(e);
    e->objectiveVoicePressed = false;
    e->objective.invalidate(); // an old native admission cannot be revived
    if (e->pillState == 8 && e->pillVisible.load()) hidePill(e);
    else if (e->sessionAvailable) refreshObjective(e);
}

// Exact native visual scope, separate from all permission/effect gates.
// This atomic epoch can be invalidated before a queued confirmation reaches
// the UI thread, so a pre-confirmation queued bind cannot revive afterwards.
void revokeVisualMarkEpoch(UiEngine* e) {
    auto old=e->visualEpoch.load();
    while (old!=UINT64_MAX && !e->visualEpoch.compare_exchange_weak(old,old+1)) {}
}
bool visualMarkAvailable(UiEngine* e) {
    return e->sessionAvailable && !e->stopRequested.load() &&
        !e->queuedConfirmations.load() && e->pillState!=4;
}
bool visualMarkAllowed(UiEngine* e,lumiere_visual_mark::Scope scope) {
    if (!visualMarkAvailable(e)) return false;
    if (!e->enableShell) return scope.unbound(); // classic non-shell preview only
    return e->answerOpen && e->visualMarks.allows(scope,e->answerAdmission.load(),
        e->answerTurnGeneration,e->visualEpoch.load(),true);
}
bool visualMarkVisible(UiEngine* e) {
    return visualMarkAllowed(e,e->enableShell?e->visualMarks.active:lumiere_visual_mark::Scope{});
}
void eraseManagedVisual(UiEngine* e) {
    // The local read-only guide owns its separate six-second admission and
    // timer. Do not disturb it merely because a managed lease retired.
    if (!e->shownGuide) {
        e->hlVisible=false;
        if (e->highlightHwnd) {ShowWindow(e->highlightHwnd,SW_HIDE);KillTimer(e->highlightHwnd,IDT_HIGHLIGHT_PULSE);}
    }
    e->ptrMode=0;
    if (e->pointerHwnd) {ShowWindow(e->pointerHwnd,SW_HIDE);KillTimer(e->pointerHwnd,IDT_POINTER_PULSE);}
}
void retireManagedVisual(UiEngine* e) {
    e->visualMarks.retire();
    eraseManagedVisual(e);
}
// Pill status/hide/read timers do not own a step. Even a turn-scoped
// status is not a step-scoped end receipt, and an old generic idle may
// arm a later WM_TIMER. Preserve exactly the still-current managed mark.
// Real native boundaries and explicit matching step/turn endings retire it.
// The independent local guide retains its original dismissal behavior.
void clearMarks(UiEngine* e) {
    hideLocalGuide(e);
    if (!e->enableShell || !visualMarkVisible(e)) retireManagedVisual(e);
}

void hidePill(UiEngine* e) {
    invalidatePillPresentation(e);
    closeConfirmationReview(e);
    clearMarks(e);
    if (e->pillHwnd) {
        KillTimer(e->pillHwnd, IDT_PILL_ANIM);
        KillTimer(e->pillHwnd, IDT_PILL_READ);
        ShowWindow(e->pillHwnd, SW_HIDE);
        SetWindowTextW(e->pillHwnd,stateLabel(0));
    }
    e->pillVisible.store(false);
    e->pillReplyAdmission=0;
    e->pillHolding = false;
    e->readUntil = 0;
    e->pillState = 0;
    e->confirmDeadline = 0;
    e->confirmRemaining = 0;
    {
        std::lock_guard<std::mutex> lock(e->pillRectMutex);
        e->pillScreenRect = {};
        e->pillApproveRectLocal = {};
        e->pillDenyRectLocal = {};
        e->pillStopRectLocal = {};
    }
    e->confirmId.clear();
    e->confirmMonitor = nullptr;
    e->pillHoverButton = 0;
    e->confirmHint.clear();
    e->confirmInvitation.clear();
}

// Whether the pill and the answer let the mouse (and lookups by point) reach what is under them.
void setInputThrough(UiEngine* e, bool through) {
    for (HWND hwnd : {e->pillHwnd, e->answerHwnd}) {
        if (!hwnd) continue;
        LONG_PTR style = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
        LONG_PTR wanted = through ? (style | WS_EX_TRANSPARENT) : (style & ~static_cast<LONG_PTR>(WS_EX_TRANSPARENT));
        if (wanted != style) SetWindowLongPtrW(hwnd, GWL_EXSTYLE, wanted);
    }
}

void hideAnswer(UiEngine* e) {
    if (!e) return;
    e->answerExposedViewVersion=0; // before native hide can reenter a client query
    if (e->answerHwnd) {
        KillTimer(e->answerHwnd, IDT_ANSWER_READ);
        ShowWindow(e->answerHwnd, SW_HIDE);
    }
    e->answerVisible = false;
    e->answerShown.store(false);
    e->answerText.clear();
    e->replyBackdropSamples={};
    e->replyBackdropArea={};
    e->replyBackdropAttempted=false;
    e->answerComplete = false;
    e->answerHeld = false;
    e->answerTextSize = e->preferredAnswerTextSize;
    e->answerReadUntil = 0;
    e->answerHardUntil = 0;
    e->answerAutoScroll = true;
    e->answerScroll = 0;
    {
        std::lock_guard<std::mutex> lock(e->answerRectMutex);
        e->answerScreenRect = {};
    }
}

// ---------------------------------------------------------------------------
// Streaming answer panel
// ---------------------------------------------------------------------------

// Arm an absolute deadline; a timer creation failure must not retain an answer.
bool armReplyTimer(UiEngine* e, ULONGLONG deadline) {
    const auto ms=lumiere_reply_reading::remaining(GetTickCount64(),deadline);
    if (!ms || !SetTimer(e->answerHwnd,IDT_ANSWER_READ,ms,nullptr)) {
        e->suppressedAnswerEpoch=e->answerEpoch.load(); hideAnswer(e); return false;
    }
    e->answerReadUntil=deadline;
    return true;
}

// Same monotonic counter at export submission and successful compositor handoff.
static lumiere_reply_latency::Tick replyLatencyCounter() noexcept {
    LARGE_INTEGER tick{};
    return QueryPerformanceCounter(&tick) && tick.QuadPart>0 ?
        static_cast<lumiere_reply_latency::Tick>(tick.QuadPart) : 0;
}

lumiere_reply_reading::Lease replyPresentationLease(UiEngine* e, ULONGLONG now) {
    const bool allowed=e->sessionAvailable && !e->stopRequested.load() &&
        !e->queuedConfirmations.load() && e->pillState!=4 &&
        (!e->enableShell || e->answerOpen) && e->suppressedAnswerEpoch!=e->answerEpoch.load();
    return lumiere_reply_reading::presentationLease(now,e->answerReadUntil,e->answerHardUntil,allowed);
}
bool replyCanRender(UiEngine* e) {
    if (!e || !e->answerHwnd || !e->answerVisible) return false;
    const auto lease=replyPresentationLease(e,GetTickCount64());
    if (lease==lumiere_reply_reading::Lease::current) return true;
    if (lease==lumiere_reply_reading::Lease::expired) e->suppressedAnswerEpoch=e->answerEpoch.load();
    // Expiry is terminal for this answer epoch. An outstanding confirmation
    // only clears the old view; its later authorized reply may still appear.
    hideAnswer(e); return false;
}

// A tray menu pumps messages and can temporarily put its hidden owner in
// the foreground. Preserve the exact old card and its physical monitor,
// never borrow the successor's scope or fall back to the tray's monitor.
struct ReplyMenuSelection {
    HWND window{};
    std::uint64_t epoch=0,admission=0,generation=0,view=0,readUntil=0,hardUntil=0;
};
ReplyMenuSelection currentReplyMenuSelection(UiEngine* e) {
    return {e->answerHwnd,e->answerEpoch.load(),e->answerAdmission.load(),
        e->answerTurnGeneration,e->answerViewVersion,e->answerReadUntil,e->answerHardUntil};
}
bool replyPresentationIdentityMatches(UiEngine* e,const ReplyMenuSelection& selected) {
    return e && selected.window && e->answerHwnd==selected.window && e->answerEpoch.load()==selected.epoch &&
        e->answerAdmission.load()==selected.admission && e->answerTurnGeneration==selected.generation &&
        e->answerViewVersion==selected.view && e->answerReadUntil==selected.readUntil &&
        e->answerHardUntil==selected.hardUntil;
}
bool replyMenuSelectionMatches(UiEngine* e,const ReplyMenuSelection& selected) {
    return selected.epoch!=UINT64_MAX && selected.view && selected.view!=UINT64_MAX &&
        replyPresentationIdentityMatches(e,selected);
}
bool replyInspectionIsCurrent(UiEngine* e,HWND window) {
    if (!e || !window || window!=e->answerHwnd) return false;
    const auto selected=currentReplyMenuSelection(e);
    return replyMenuSelectionMatches(e,selected) && e->answerExposedViewVersion==selected.view &&
        e->answerComplete && e->answerVisible && e->answerShown.load() &&
        IsWindowVisible(window) && replyPresentationLease(e,GetTickCount64())==lumiere_reply_reading::Lease::current &&
        replyMenuSelectionMatches(e,selected) && e->answerExposedViewVersion==selected.view;
}
void commitReplyInspection(UiEngine* e,const ReplyMenuSelection& rendered) {
    if (replyMenuSelectionMatches(e,rendered) && e->answerComplete && e->answerVisible &&
        e->answerShown.load() && IsWindowVisible(rendered.window) &&
        replyPresentationLease(e,GetTickCount64())==lumiere_reply_reading::Lease::current &&
        replyMenuSelectionMatches(e,rendered))
        e->answerExposedViewVersion=rendered.view;
}
bool replyMenuSelectionIsCurrent(UiEngine* e,const ReplyMenuSelection& selected) {
    return replyMenuSelectionMatches(e,selected) && e->answerVisible && e->answerComplete &&
        !e->answerText.empty() && !e->reviewHwnd && (!e->enableShell || selected.admission) &&
        IsWindow(selected.window) && IsWindowVisible(selected.window) &&
        replyPresentationLease(e,GetTickCount64())==lumiere_reply_reading::Lease::current;
}
struct ReplyMenuAnchor {
    ReplyMenuSelection selection{};
    HMONITOR monitor{};
    RECT work{};
};
bool captureReplyMenuAnchor(UiEngine* e,const ReplyMenuSelection& selected,ReplyMenuAnchor& anchor) {
    if (!replyMenuSelectionIsCurrent(e,selected)) return false;
    const auto monitor=MonitorFromWindow(selected.window,MONITOR_DEFAULTTONULL);
    MONITORINFO info{}; info.cbSize=sizeof(info);
    if (!monitor || !GetMonitorInfoW(monitor,&info) || info.rcWork.right<=info.rcWork.left ||
        info.rcWork.bottom<=info.rcWork.top || MonitorFromWindow(selected.window,MONITOR_DEFAULTTONULL)!=monitor ||
        !replyMenuSelectionIsCurrent(e,selected)) return false;
    anchor={selected,monitor,info.rcWork}; return true;
}
bool replyMenuAnchorIsCurrent(UiEngine* e,const ReplyMenuAnchor& anchor) {
    if (!anchor.monitor || !replyMenuSelectionIsCurrent(e,anchor.selection) ||
        MonitorFromWindow(anchor.selection.window,MONITOR_DEFAULTTONULL)!=anchor.monitor) return false;
    MONITORINFO info{}; info.cbSize=sizeof(info);
    return GetMonitorInfoW(anchor.monitor,&info) && info.rcWork.left==anchor.work.left &&
        info.rcWork.top==anchor.work.top && info.rcWork.right==anchor.work.right &&
        info.rcWork.bottom==anchor.work.bottom &&
        MonitorFromWindow(anchor.selection.window,MONITOR_DEFAULTTONULL)==anchor.monitor &&
        replyMenuSelectionIsCurrent(e,anchor.selection);
}

void refreshReplyBackdrop(UiEngine* e,HWND hwnd,RECT area,const RECT& workArea) {
    if (!e || e->contrastPill || !e->sessionAvailable || e->stopRequested.load()) return;
    if (e->replyBackdropAttempted && EqualRect(&e->replyBackdropArea,&area)) return;
    e->replyBackdropAttempted=true;
    e->replyBackdropArea=area;
    if (area.right<=area.left || area.bottom<=area.top) return;
    RECT old{};
    const bool ownVisible=IsWindowVisible(hwnd) && GetWindowRect(hwnd,&old);
    auto dc=GetDC(nullptr);
    if (!dc) return;
    lumiere_reply_contrast::Samples samples;
    // 25 colour-only points, bounded to the proposed reply region; do not
    // sample our own already-presented pixels on streaming redraws. Nothing
    // is copied as an image, stored to disk, attributed to text, or exported.
    for (int row=0; row<5; ++row) for (int col=0; col<5; ++col) {
        POINT p{area.left+static_cast<LONG>((static_cast<long long>(area.right-area.left)*(2*col+1))/10),
                area.top+static_cast<LONG>((static_cast<long long>(area.bottom-area.top)*(2*row+1))/10)};
        if (!PtInRect(&workArea,p) || (ownVisible && PtInRect(&old,p))) continue;
        const auto colour=GetPixel(dc,p.x,p.y);
        if (colour!=CLR_INVALID) samples.add({GetRValue(colour),GetGValue(colour),GetBValue(colour)});
    }
    ReleaseDC(nullptr,dc);
    // Keep an earlier valid aggregate when an overlapping streaming resize
    // leaves too few new points. A new response always resets this state.
    if (samples.usable()) e->replyBackdropSamples=samples;
}

void renderAnswer(UiEngine* e, lumiere_reply_latency::Probe::Attempt measured={},const ReplyMenuAnchor* anchor=nullptr) {
    // Native presentation can reenter a window procedure. When explicitly
    // reading, fail closed on the original scope/monitor before every paint
    // boundary; never hide a newer card because an old repaint failed.
    if (!e) return;
    const auto rendered=currentReplyMenuSelection(e);
    const auto canRender=[&] {
        if (!replyPresentationIdentityMatches(e,rendered) ||
            (anchor && !replyMenuSelectionMatches(e,anchor->selection))) return false;
        if (!replyCanRender(e)) return false;
        return !anchor || replyMenuAnchorIsCurrent(e,*anchor);
    };
    const auto discardFailedView=[&] {
        if (replyPresentationIdentityMatches(e,rendered) &&
            (!anchor || replyMenuSelectionMatches(e,anchor->selection))) hideAnswer(e);
    };
    if (!canRender()) return;
    HWND hwnd = e->answerHwnd;
    const auto monitor=anchor ? anchor->monitor : activeMonitor();
    const auto workArea=anchor ? anchor->work : monitorWorkArea(monitor);
    UINT dpi = dpiForWindow(hwnd);
    // As with the pointer guide, use the display's scale instead of the
    // previous window DPI when moving across monitors. Pixel bounds are still
    // clamped to the selected monitor's physical work area.
    DEVICE_SCALE_FACTOR factor = SCALE_100_PERCENT;
    if (monitor && SUCCEEDED(GetScaleFactorForMonitor(monitor,&factor))) {
        const auto percent=static_cast<int>(factor);
        if (percent>=100 && percent<=500) dpi=static_cast<UINT>((percent*96+50)/100);
    }
    lumiere_reply_reading::Rect pill{};
    if (e->pillVisible.load()) {
        std::lock_guard<std::mutex> lock(e->pillRectMutex);
        pill={static_cast<int>(e->pillScreenRect.left),static_cast<int>(e->pillScreenRect.top),
              static_cast<int>(e->pillScreenRect.right),static_cast<int>(e->pillScreenRect.bottom)};
    }
    const auto limits=lumiere_reply_reading::bounds(
        {static_cast<int>(workArea.left),static_cast<int>(workArea.top),
         static_cast<int>(workArea.right),static_cast<int>(workArea.bottom)},dpi,pill);
    if (!limits.visible()) { discardFailedView(); return; }
    auto px = [&](float v) { return v * static_cast<float>(dpi) / 96.0f; };

    LayeredSurface scratch;
    if (!scratch.create(8, 8)) { discardFailedView(); return; }
    Graphics measureG(scratch.memDC);
    measureG.SetSmoothingMode(SmoothingModeAntiAlias);
    measureG.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
    FontFamily family(uiGdiPlusFamily());
    Font answerFont(&family, px(static_cast<float>(lumiere_reply_reading::textSizeDIP(e->answerTextSize))), FontStyleRegular, UnitPixel);
    std::wstring text = wideFromUtf8(e->answerText);
    REAL padX = px(18), padY = px(14);
    const int maxCardW=limits.maxCardWidth;
    StringFormat format;
    format.SetTrimming(StringTrimmingNone);
    bool measurementsOK=true;
    auto measureReply = [&](REAL width) {
        RectF bounds;
        // The text is bounded upstream. At small widths/high DPI it can exceed
        // the generic label helper's 10000-pixel measuring box. Only the
        // bounded viewport gets a surface, not this full scroll extent.
        if (measureG.MeasureString(text.c_str(),-1,&answerFont,RectF(0,0,width,1000000),&format,&bounds)!=Ok ||
            !std::isfinite(bounds.Width) || !std::isfinite(bounds.Height) ||
            bounds.Width<0 || bounds.Width>1000000 || bounds.Height<=0 || bounds.Height>1000000) {
            measurementsOK=false; return SizeF(0,0);
        }
        return SizeF(bounds.Width,bounds.Height);
    };
    SizeF singleSize = measureReply(10000);
    if (!measurementsOK) { discardFailedView(); return; }
    int cardW = static_cast<int>(ceil(singleSize.Width + padX * 2));
    cardW = max(cardW, static_cast<int>(px(220)));
    cardW = min(cardW, maxCardW);
    REAL textW = cardW - padX * 2;
    SizeF wrappedSize = measureReply(textW);
    if (!measurementsOK) { discardFailedView(); return; }
    int contentH = max(static_cast<int>(ceil(wrappedSize.Height)), static_cast<int>(px(20)));

    const int maxCardH=limits.maxCardHeight;
    int cardH = min(contentH + static_cast<int>(padY * 2), maxCardH);
    int viewportH = max(1, cardH - static_cast<int>(padY * 2));
    int maxScroll = max(0, contentH - viewportH);
    if (e->answerAutoScroll) e->answerScroll = maxScroll;
    e->answerScroll = min(max(0, e->answerScroll), maxScroll);
    e->answerContentHeight = contentH;
    e->answerViewportHeight = viewportH;

    const int shadowPad=limits.shadow;
    const int surfW=cardW+2*shadowPad;
    const int surfH=cardH+2*shadowPad+limits.tail;
    // Already bounded in physical coordinates, including shadow and the
    // visible pill below which the card opens. No focus or monitor change.
    int x=limits.centerLeft(cardW), y=limits.top;
    if (e->replyTextOnly) {
        // Freeze the exclusions for this answer. Scrolling over the panel
        // must never move it to the other side of the pointer.
        if (monitor!=e->readingMonitor) {
            e->readingMonitor=monitor;
            e->readingOccupied={};
            GetCursorPos(&e->readingFocus);
            if (HWND front=GetForegroundWindow(); front && front!=hwnd && !IsIconic(front)) {
                GetWindowRect(front,&e->readingOccupied);
                GUITHREADINFO info{sizeof(GUITHREADINFO)};
                if (GetGUIThreadInfo(GetWindowThreadProcessId(front,nullptr),&info) && info.hwndCaret) {
                    POINT caret{info.rcCaret.left,info.rcCaret.top};
                    if (ClientToScreen(info.hwndCaret,&caret)) e->readingFocus=caret;
                }
            }
        }
        const auto& r=e->readingOccupied;
        const auto area=lumiere_reply_reading::readingCorner(
            {int(workArea.left),int(workArea.top),int(workArea.right),int(workArea.bottom)},
            limits.top,surfW,surfH,{int(r.left),int(r.top),int(r.right),int(r.bottom)},
            e->readingFocus.x,e->readingFocus.y,int(px(4)));
        if (area.right>area.left) { x=area.left; y=area.top; }
    }
    if (!canRender()) return;
    const bool bare=!e->contrastPill && e->replyPresentation==lumiere_reply_contrast::Presentation::bare;
    if (!e->contrastPill)
        refreshReplyBackdrop(e,hwnd,{x+shadowPad,y+shadowPad,x+shadowPad+cardW,y+shadowPad+cardH},workArea);
    if (!canRender()) return;
    const auto adaptive=lumiere_reply_contrast::choose(e->replyBackdropSamples,
        bare ? lumiere_reply_contrast::Presentation::bare : lumiere_reply_contrast::Presentation::panel,
        e->allowGlass,e->glassDensity==GlassDensity::dense,lightBarTheme(e));
    LayeredSurface surface;
    if (!surface.create(surfW, surfH)) { discardFailedView(); return; }
    Bitmap pixels(surfW, surfH, surfW * 4, PixelFormat32bppPARGB, static_cast<BYTE*>(surface.bits));
    if (pixels.GetLastStatus() != Ok) { discardFailedView(); return; }
    Graphics g(&pixels);
    if (g.GetLastStatus() != Ok) { discardFailedView(); return; }
    g.SetSmoothingMode(SmoothingModeAntiAlias);
    g.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
    g.SetCompositingQuality(CompositingQualityHighQuality);

    RectF card(static_cast<REAL>(shadowPad), static_cast<REAL>(shadowPad),
               static_cast<REAL>(cardW), static_cast<REAL>(cardH));
    REAL radius = min(px(16), card.Height / 2);
    GraphicsPath cardPath;
    roundRectPath(cardPath, card, radius);
    const COLORREF background=e->contrastPill ? barSurface(e) : static_cast<COLORREF>(adaptive.surface.colorRef());
    const COLORREF foreground=e->contrastPill ? barText(e,true) : static_cast<COLORREF>(adaptive.text.colorRef());
    // Bare mode has no panel, translucent rectangle, border, or panel shadow.
    // High-contrast Windows mode remains an opaque system-colour card.
    if (!bare) {
        for (int i = 0; i < 3; ++i) {
            REAL off = px(3 + i * 3);
            REAL grow = px(i * 1.5f);
            GraphicsPath shadowPath;
            roundRectPath(shadowPath, RectF(card.X - grow, card.Y - grow + off,
                                           card.Width + grow * 2, card.Height + grow * 2), radius + grow);
            SolidBrush shadow(Color(16 - i * 5, 0, 0, 0));
            g.FillPath(&shadow, &shadowPath);
        }
        const BYTE answerAlpha=e->contrastPill ? 255 : adaptive.alpha;
        SolidBrush cardBrush(colorFromRgb(background, answerAlpha));
        g.FillPath(&cardBrush, &cardPath);
        Pen cardBorder(colorFromRgb(e->contrastPill ? foreground : static_cast<COLORREF>(adaptive.border.colorRef())), 1.0f);
        g.DrawPath(&cardBorder, &cardPath);
        if (e->allowGlass) {
            Pen sheenPen(coss::kSheen, 1.0f);
            g.DrawLine(&sheenPen, card.X + radius, card.Y + 0.5f, card.X + card.Width - radius, card.Y + 0.5f);
        }
    }

    SolidBrush textBrush(colorFromRgb(foreground));
    RectF textBox(card.X + padX, card.Y + padY - e->answerScroll,
                  card.Width - padX * 2, static_cast<REAL>(contentH));
    const REAL haloWidth=bare ? px(1.6f) : 0.0f;
    g.SetClip(RectF(card.X + padX - haloWidth, card.Y + padY - haloWidth,
                    card.Width - padX * 2 + 2*haloWidth, static_cast<REAL>(viewportH)+2*haloWidth), CombineModeIntersect);
    if (bare) {
        // Preserve DrawString's multilingual font fallback and shaping; an
        // eight-direction glyph halo gives the same contrast on busy pixels
        // without drawing any rectangular backing surface.
        SolidBrush haloBrush(colorFromRgb(static_cast<COLORREF>(adaptive.halo.colorRef())));
        for (int dy=-1; dy<=1; ++dy) for (int dx=-1; dx<=1; ++dx) {
            if (!dx && !dy) continue;
            const REAL scale=dx && dy ? haloWidth*0.707107f : haloWidth;
            RectF haloBox=textBox;
            haloBox.X+=dx*scale; haloBox.Y+=dy*scale;
            g.DrawString(text.c_str(), -1, &answerFont, haloBox, &format, &haloBrush);
        }
    }
    g.DrawString(text.c_str(), -1, &answerFont, textBox, &format, &textBrush);
    g.ResetClip();
    if (e->replyTextOnly && maxScroll>0) {
        const REAL thumb=max(REAL(px(14)),REAL(viewportH)*viewportH/contentH);
        const REAL offset=(viewportH-thumb)*e->answerScroll/maxScroll;
        g.FillRectangle(&textBrush,card.GetRight()-REAL(px(9)),card.Y+padY+offset,REAL(px(3)),thumb);
    }

    g.Flush(FlushIntentionSync);
    if (g.GetLastStatus() != Ok) { discardFailedView(); return; }
    // A render can span a deadline or the arrival of a queued confirmation.
    if (!canRender()) return;
    if (!presentLayered(hwnd, surface, x, y)) { discardFailedView(); return; }
    if (!canRender()) return;
    // UpdateLayeredWindow returned success. No claim that a monitor has painted it.
    if (measured.revision && e->answerOpen && e->sessionAvailable && !e->stopRequested.load() &&
        !e->queuedConfirmations.load() && e->pillState!=4 && measured.admission==e->answerAdmission.load() &&
        measured.generation==e->answerTurnGeneration)
        e->replyLatency.complete(measured,replyLatencyCounter);
    ShowWindow(hwnd, SW_SHOWNOACTIVATE);
    if (!canRender()) return;
    if (!IsWindowVisible(hwnd)) { discardFailedView(); return; }
    {
        std::lock_guard<std::mutex> lock(e->answerRectMutex);
        e->answerScreenRect = {x + shadowPad, y + shadowPad,
                               x + shadowPad + cardW, y + shadowPad + cardH};
    }
    e->answerShown.store(true);
    commitReplyInspection(e,rendered); // exact completed current view only
}

void changeReplyTextSize(UiEngine* e,const ReplyMenuAnchor& anchor,int choice) {
    if (!lumiere_reply_reading::validTextSize(choice) || !replyMenuAnchorIsCurrent(e,anchor) ||
        e->answerTextSize==choice) return;
    // Reflow changes pixel offsets. Begin at the top, rather than pretending
    // the old offset points to the same words. No timer renewal or new reply.
    e->answerTextSize=choice;
    e->answerAutoScroll=false;
    e->answerScroll=0;
    renderAnswer(e,{},&anchor);
}

bool setPreferredReplySize(UiEngine* e,int choice) {
    if(!e||!lumiere_reply_reading::validTextSize(choice)||!writeReplyFontSize(choice)) return false;
    e->preferredAnswerTextSize=choice;
    if(e->settingsReplySize&&IsWindow(e->settingsReplySize))
        SendMessageW(e->settingsReplySize,CB_SETCURSEL,lumiere_reply_reading::rowFromSize(choice),0);
    if(e->answerVisible&&replyCanRender(e)) {
        e->answerTextSize=choice;e->answerScroll=0;e->answerAutoScroll=false;renderAnswer(e);
    } else e->answerTextSize=choice;
    return true;
}
// ---------------------------------------------------------------------------
// Highlight window (unchanged visuals)
// ---------------------------------------------------------------------------

void renderHighlight(UiEngine* e) {
    if (!e->highlightHwnd || !e->hlVisible) return;
    if (!e->shownGuide && !visualMarkVisible(e)) {ShowWindow(e->highlightHwnd,SW_HIDE);return;}
    const int pad = 8;
    int w = static_cast<int>(e->hlW) + pad * 2;
    int h = static_cast<int>(e->hlH) + pad * 2;
    if (w < 4 || h < 4) return;
    int x = static_cast<int>(e->hlX) - pad;
    int y = static_cast<int>(e->hlY) - pad;

    LayeredSurface surface;
    if (!surface.create(w, h)) { ShowWindow(e->highlightHwnd, SW_HIDE); return; }
    Bitmap pixels(w, h, w * 4, PixelFormat32bppPARGB, static_cast<BYTE*>(surface.bits));
    if (pixels.GetLastStatus() != Ok) { ShowWindow(e->highlightHwnd, SW_HIDE); return; }
    Graphics g(&pixels);
    if (g.GetLastStatus() != Ok) { ShowWindow(e->highlightHwnd, SW_HIDE); return; }
    g.SetSmoothingMode(SmoothingModeAntiAlias);

    RectF inner(static_cast<REAL>(pad), static_cast<REAL>(pad), static_cast<REAL>(w - pad * 2), static_cast<REAL>(h - pad * 2));
    GraphicsPath path;
    roundRectPath(path, inner, 8);

    if (e->hlStyle == 1) {
        SolidBrush fill(Color(70, 255, 214, 10));
        g.FillPath(&fill, &path);
    } else {
        int alpha = 200;
        if (e->hlStyle == 2 && e->animatePill) {
            alpha = 120 + static_cast<int>(80 * lumiere_motion::kEaseInOut(0.5 + 0.5 * std::sin(e->hlPhase * 0.4f)));
        }
        Pen pen(Color(alpha, 255, 214, 10), e->hlStyle == 2 ? 3.0f : 2.0f);
        g.DrawPath(&pen, &path);
        if (e->hlStyle == 2) {
            Pen glow(Color(60, 255, 214, 10), 6.0f);
            g.DrawPath(&glow, &path);
        }
    }
    g.Flush(FlushIntentionSync);
    if ((!e->shownGuide && !visualMarkVisible(e)) || g.GetLastStatus() != Ok ||
        !presentLayered(e->highlightHwnd, surface, x, y) || (!e->shownGuide && !visualMarkVisible(e))) {
        ShowWindow(e->highlightHwnd, SW_HIDE); return;
    }
    ShowWindow(e->highlightHwnd, SW_SHOWNOACTIVATE);
    if (!e->shownGuide && !visualMarkVisible(e)) ShowWindow(e->highlightHwnd,SW_HIDE);
}

// ---------------------------------------------------------------------------
// Pointer guide window (existing artwork in DIPs; anchor in physical pixels)
// ---------------------------------------------------------------------------

void renderPointer(UiEngine* e) {
    if (!e->pointerHwnd) return;
    if (!visualMarkVisible(e)) {ShowWindow(e->pointerHwnd,SW_HIDE);return;}
    const auto layout = lumiere_pointer::forTarget(e->ptrX, e->ptrY, e->ptrMode,
        e->stopRequested.load(), [](int x, int y) -> int {
            // Foreground, cursor and last guide HWND can all be on a different monitor.
            HMONITOR display = MonitorFromPoint(POINT{x, y}, MONITOR_DEFAULTTONULL);
            DEVICE_SCALE_FACTOR factor{};
            if (!display || FAILED(GetScaleFactorForMonitor(display, &factor))) return 0;
            return static_cast<int>(factor);
        });
    if (!layout.size) { ShowWindow(e->pointerHwnd, SW_HIDE); return; }
    const int size = layout.size;
    LayeredSurface surface;
    if (!surface.create(size, size)) { ShowWindow(e->pointerHwnd, SW_HIDE); return; }
    Bitmap pixels(size, size, size * 4, PixelFormat32bppPARGB, static_cast<BYTE*>(surface.bits));
    if (pixels.GetLastStatus() != Ok) { ShowWindow(e->pointerHwnd, SW_HIDE); return; }
    Graphics g(&pixels);
    if (g.GetLastStatus() != Ok) { ShowWindow(e->pointerHwnd, SW_HIDE); return; }
    g.SetSmoothingMode(SmoothingModeAntiAlias);

    // Scale artwork (including pen widths), not screen coordinates.
    if (g.SetPageUnit(UnitPixel) != Ok || g.ScaleTransform(layout.scale, layout.scale) != Ok) {
        ShowWindow(e->pointerHwnd, SW_HIDE); return;
    }
    const float cx = size / (2.0f * layout.scale), cy = cx;
    using namespace lumiere_pointer::artwork;
    if (e->ptrMode == 1) {
        // A fixed two-tone ring stays visible on light and dark surfaces
        // without inspecting any desktop pixels. The original centre/extent
        // and blue point remain unchanged; contrast mode uses system colours.
        const Color casing=e->contrastPill ? colorFromRgb(GetSysColor(COLOR_WINDOW)) :
            Color(255,casingRed,casingGreen,casingBlue);
        const Color foreground=e->contrastPill ? colorFromRgb(GetSysColor(COLOR_WINDOWTEXT)) :
            Color(guideAlpha,255,255,255);
        Pen edge(casing,guideCasingStroke);
        Pen ring(foreground,guideStroke);
        g.DrawEllipse(&edge,cx-guideRadius,cy-guideRadius,2.0f*guideRadius,2.0f*guideRadius);
        g.DrawEllipse(&ring,cx-guideRadius,cy-guideRadius,2.0f*guideRadius,2.0f*guideRadius);
        SolidBrush dot(Color(255, 10, 132, 255));
        g.FillEllipse(&dot, cx - 3.0f, cy - 3.0f, 6.0f, 6.0f);
    } else if (e->ptrMode == 2) {
        float phase = e->animatePill ? 0.5f + 0.5f * std::sin(e->ptrPhase * 0.5f) : 0.5f;
        float radius = 8.0f + phase * 12.0f;
        int alpha = static_cast<int>(220 * (1.0f - phase * 0.6f));
        Pen ring(Color(alpha, 255, 69, 58), 3.0f);
        g.DrawEllipse(&ring, cx - radius, cy - radius, radius * 2.0f, radius * 2.0f);
        SolidBrush dot(Color(255, 255, 255, 255));
        g.FillEllipse(&dot, cx - 4.0f, cy - 4.0f, 8.0f, 8.0f);
    } else {
        const Color casing=e->contrastPill ? colorFromRgb(GetSysColor(COLOR_WINDOW)) :
            Color(255,casingRed,casingGreen,casingBlue);
        const Color foreground=e->contrastPill ? colorFromRgb(GetSysColor(COLOR_WINDOWTEXT)) :
            Color(255,255,255,255);
        SolidBrush underDot(casing),dot(foreground);
        for (int i = 0; i < 3; ++i) {
            float off = e->animatePill ? std::sin(e->ptrPhase * 0.4f - i * 0.8f) * waitWave : 0.0f;
            const float left=cx+waitDotLeft+i*waitDotSpacing,top=cy-waitDotRadius+off;
            g.FillEllipse(&underDot,left-waitCasingBorder,top-waitCasingBorder,waitCasingDiameter,waitCasingDiameter);
            g.FillEllipse(&dot,left,top,waitDotDiameter,waitDotDiameter);
        }
    }
    g.Flush(FlushIntentionSync);
    if (!visualMarkVisible(e) || g.GetLastStatus() != Ok ||
        !presentLayered(e->pointerHwnd, surface, layout.left, layout.top)) {
        ShowWindow(e->pointerHwnd, SW_HIDE); return;
    }
    ShowWindow(e->pointerHwnd, visualMarkVisible(e) ? SW_SHOWNOACTIVATE : SW_HIDE);
    if (!visualMarkVisible(e)) ShowWindow(e->pointerHwnd,SW_HIDE);
}

// ---------------------------------------------------------------------------
// Invocation bar — coss Command palette
// ---------------------------------------------------------------------------

constexpr int ID_INV_EDIT = 2001;
constexpr int ID_INV_SEND = 2003;
constexpr int ID_INV_VOICE = 2004;

struct InvocationLayout {
    int w = 0, h = 0, bodyH = 0;
    RECT label{}, edit{}, commands{};
    RECT btnVoice{}, btnSend{};
    const wchar_t* commandsText=L"";
};

InvocationLayout computeInvocationLayout(HWND hwnd,int widthLimit=0,int rows=1,int heightLimit=INT_MAX) {
    InvocationLayout L;
    L.w = widthLimit>0 ? min(S(hwnd,446),max(S(hwnd,230),widthLimit)) : S(hwnd,446);
    L.bodyH = S(hwnd, 64 + 20 * (rows - 1));
    // Keep the original text editor and buttons at their original dimensions.
    // The passive footer is optional and never makes a previously fitting
    // composer exceed the monitor's available height.
    const int glyph = S(hwnd, 36), edge = S(hwnd, 15), gap = S(hwnd, 4);
    const int available = L.w - S(hwnd,28) - S(hwnd,55) - S(hwnd,4);
    const int footer = lumiere_invocation_hint::extraHeight(L.bodyH, S(hwnd, 16), heightLimit);
    if (footer) L.commandsText=lumiere_invocation_hint::fittingText(available,
        {uiText("r11.commands.all"),uiText("r11.commands.pair"),uiText("r11.commands.single")},
        [&](const wchar_t* candidate) { return measureUiTextWidth(hwnd,candidate,11,FW_SEMIBOLD); });
    L.h = L.bodyH + (*L.commandsText ? footer : 0);
    const int y = (L.bodyH - glyph) / 2;
    L.btnSend = { L.w - edge - glyph, y, L.w - edge, y + glyph };
    L.btnVoice = { L.btnSend.left - gap - glyph, y, L.btnSend.left - gap, y + glyph };
    const int x = S(hwnd, 55), end = L.btnVoice.left - S(hwnd, 8);
    // Measure the localized label with its drawing face; the status line
    // starts after it and ellipsizes, the label itself never truncates.
    const int labelW = max(S(hwnd, 68),
        measureUiTextWidth(hwnd, uiText("12775c8ae87abadc"), 11, FW_SEMIBOLD) + S(hwnd, 8));
    L.label = { x, S(hwnd, 10), min(end - S(hwnd, 40), x + labelW), S(hwnd, 25) };
    L.edit = { x, S(hwnd, 29), end, L.bodyH - S(hwnd, 11) };
    if (*L.commandsText) L.commands = { x, L.bodyH - S(hwnd, 4), L.w - S(hwnd,28), L.h - S(hwnd, 3) };
    return L;
}

LRESULT CALLBACK invocationBarProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam);
void hideInvocationBar(UiEngine* e);
void showInvocationBar(UiEngine* e, int focusVoice);

constexpr size_t kInvocationLimit = 32767;

struct InvocationDraftSnapshot {
    DWORD start=0,end=0;
    std::wstring text;
};

bool readInvocationDraft(HWND edit,InvocationDraftSnapshot& draft) {
    if (!IsWindow(edit)) return false;
    SendMessageW(edit,EM_GETSEL,reinterpret_cast<WPARAM>(&draft.start),reinterpret_cast<LPARAM>(&draft.end));
    const auto length=static_cast<size_t>(GetWindowTextLengthW(edit));
    if (draft.start>draft.end || draft.end>length || length>kInvocationLimit) return false;
    draft.text.assign(length+1,L'\0');
    draft.text.resize(static_cast<size_t>(GetWindowTextW(edit,draft.text.data(),static_cast<int>(draft.text.size()))));
    return draft.text.size()==length;
}

bool invocationLifetimeCurrent(UiEngine* e,HWND edit,ULONGLONG generation) {
    return e && !e->stopRequested.load() && e->invocationShown &&
        e->invocationHwnd && e->invocationEdit==edit && e->invocationGeneration==generation &&
        IsWindowVisible(edit);
}

bool canPasteIntoInvocation(UiEngine* e,HWND edit,ULONGLONG generation) {
    return invocationLifetimeCurrent(e,edit,generation) &&
        GetForegroundWindow()==e->invocationHwnd && GetFocus()==edit;
}

bool invocationPasteBlocksSubmit(const UiEngine* e) {
    return e->invocationPasteInProgress && e->invocationPasteGeneration==e->invocationGeneration;
}

// A failed native replacement may be a truncated prefix, or may be another
// edit that arrived reentrantly. Only the former is a candidate for rollback.
constexpr bool looksLikePartialPaste(std::wstring_view before,size_t start,size_t end,
                                    std::wstring_view pasted,std::wstring_view observed) {
    if (start>end || end>before.size()) return false;
    const size_t suffix=before.size()-end;
    if (observed.size()<start+suffix) return false;
    const size_t inserted=observed.size()-start-suffix;
    return inserted<=pasted.size() && observed.substr(0,start)==before.substr(0,start) &&
        observed.substr(start,inserted)==pasted.substr(0,inserted) &&
        observed.substr(start+inserted)==before.substr(end);
}
static_assert(looksLikePartialPaste(L"abc",1,2,L"XYZ",L"aXc"));
static_assert(looksLikePartialPaste(L"abc",1,2,L"XYZ",L"ac"));
static_assert(!looksLikePartialPaste(L"abc",1,2,L"XYZ",L"new draft"));
static_assert(!looksLikePartialPaste(L"abc",1,2,L"XYZ",L"aXZc"));
static_assert(!looksLikePartialPaste(L"abc",2,4,L"XYZ",L"abc"));

// Called only on an explicit paste in the focused editor; never read the
// clipboard at startup, focus or submission. Normalize CR/LF while bounding
// the entire replacement; never submit an unverified/truncated command.
bool pasteInvocationText(UiEngine* e,HWND edit,ULONGLONG generation) {
    if (!canPasteIntoInvocation(e,edit,generation) || !IsClipboardFormatAvailable(CF_UNICODETEXT)) return false;
    const ULONGLONG beforeRevision=e->invocationDraftRevision;
    InvocationDraftSnapshot before;
    if (!readInvocationDraft(edit,before) || e->invocationDraftRevision!=beforeRevision ||
        !canPasteIntoInvocation(e,edit,generation)) return false;
    const size_t room=kInvocationLimit-(before.text.size()-(before.end-before.start));
    std::wstring result;
    {
        if (!OpenClipboard(edit)) return false;
        struct ClipboardScope { ~ClipboardScope() { CloseClipboard(); } } scope;
        HGLOBAL data = static_cast<HGLOBAL>(GetClipboardData(CF_UNICODETEXT));
        if (!data) return false;
        const size_t count = GlobalSize(data) / sizeof(wchar_t);
        const auto* src = static_cast<const wchar_t*>(GlobalLock(data));
        if (!src) return false;
        struct Locked { HGLOBAL handle; ~Locked() { GlobalUnlock(handle); } } locked{data};
        size_t i=0;
        while (i<count && src[i]) {
            const wchar_t c=src[i++];
            if (c==L'\r' || c==L'\n') {
                if (room-result.size()<2) return false;
                if (c==L'\r' && i<count && src[i]==L'\n') ++i;
                result.append(L"\r\n");
            } else {
                if (result.size()==room) return false;
                result.push_back(c);
            }
        }
        if (i==count) return false;
    }
    // A non-text or empty paste must not clear a prior refusal and accidentally
    // allow the old draft to be sent. Verify the whole replacement, including
    // Unicode, rather than assuming a native EDIT accepted it without truncation.
    if (result.empty()) return false;
    std::wstring expected=before.text;
    expected.replace(before.start,before.end-before.start,result);
    if (!WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,expected.c_str(),
        static_cast<int>(expected.size()),nullptr,0,nullptr,nullptr)) return false;
    // GetClipboardData may request delayed rendering from another thread.
    // Revalidate the same editor lifetime, original text and selection after
    // the clipboard has been closed. Never overwrite a newer draft/selection.
    InvocationDraftSnapshot current;
    if (!canPasteIntoInvocation(e,edit,generation) || !readInvocationDraft(edit,current) ||
        e->invocationDraftRevision!=beforeRevision || current.text!=before.text ||
        current.start!=before.start || current.end!=before.end ||
        !canPasteIntoInvocation(e,edit,generation)) return false;
    SendMessageW(edit,EM_REPLACESEL,TRUE,reinterpret_cast<LPARAM>(result.c_str()));
    InvocationDraftSnapshot observed;
    if (!canPasteIntoInvocation(e,edit,generation) || !readInvocationDraft(edit,observed) ||
        !canPasteIntoInvocation(e,edit,generation)) return false;
    if (observed.text==expected) return true;

    // Do not restore an old snapshot into another composer or over a newer
    // edit. If the replacement changed only the selected span to a prefix
    // of our input, and no competing edit notification was seen, restore it.
    if (observed.text!=before.text && e->invocationDraftRevision-beforeRevision<=1 &&
        looksLikePartialPaste(before.text,before.start,before.end,result,observed.text)) {
        InvocationDraftSnapshot restored;
        if (SetWindowTextW(edit,before.text.c_str()) &&
            canPasteIntoInvocation(e,edit,generation) && readInvocationDraft(edit,restored) &&
            restored.text==before.text && canPasteIntoInvocation(e,edit,generation))
            SendMessageW(edit,EM_SETSEL,before.start,before.end);
    }
    return false;
}

LRESULT CALLBACK invocationEditSubclassProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam, UINT_PTR, DWORD_PTR refData) {
    UiEngine* e = reinterpret_cast<UiEngine*>(refData);
    if (!e) return DefSubclassProc(hwnd, msg, wParam, lParam);
    if (msg == WM_PASTE) {
        const ULONGLONG generation=e->invocationGeneration;
        if (!canPasteIntoInvocation(e,hwnd,generation)) return 0;
        if (e->invocationPasteInProgress) {
            // A nested notification in the original generation cannot
            // start another clipboard read or change its status. A new
            // focused composer is a separate, explicit paste attempt:
            // mark its refusal so its old draft cannot be sent by mistake.
            if (e->invocationPasteGeneration!=generation) {
                e->pasteRefused=true;
                InvalidateRect(e->invocationHwnd,nullptr,FALSE);
            }
            return 0;
        }
        struct PasteScope { bool& active; ~PasteScope() { active=false; } } scope{e->invocationPasteInProgress};
        // Even a new composer must not nest a second clipboard transaction.
        // Submission/status fencing below applies only to the original draft.
        e->invocationPasteGeneration=generation;
        e->invocationPasteInProgress=true;
        const bool pasted=pasteInvocationText(e,hwnd,generation);
        // Hiding/reopening the composer invalidates this paste. Do not write
        // a status into the next composer, even if its HWND is reused.
        if (invocationLifetimeCurrent(e,hwnd,generation)) {
            e->pasteRefused=!pasted;
            InvalidateRect(e->invocationHwnd,nullptr,FALSE);
        }
        return 0;
    }
    if (msg == WM_IME_STARTCOMPOSITION) e->invocationComposing = true;
    if (msg == WM_IME_ENDCOMPOSITION || msg == WM_KILLFOCUS) e->invocationComposing = false;
    if (msg == WM_SETFOCUS || msg == WM_KILLFOCUS)
        InvalidateRect(e->invocationHwnd, nullptr, FALSE);
    // Enter sends; Shift+Enter inserts a newline and never sends. While an
    // IME composition is active both fall through so Enter can confirm the
    // candidate instead of submitting. Other modifiers never submit either.
    if ((msg == WM_KEYDOWN || msg == WM_SYSKEYDOWN) && wParam == VK_RETURN &&
        !e->invocationComposing) {
        const bool shift = (GetKeyState(VK_SHIFT) & 0x8000) != 0;
        const bool other = (GetKeyState(VK_CONTROL) & 0x8000) != 0 ||
                           (GetKeyState(VK_MENU) & 0x8000) != 0;
        if (shift && !other) {
            DWORD start=0, end=0;
            SendMessageW(hwnd, EM_GETSEL, reinterpret_cast<WPARAM>(&start),
                         reinterpret_cast<LPARAM>(&end));
            const auto length = static_cast<size_t>(GetWindowTextLengthW(hwnd));
            // Respect the same hard limit as paste: never truncate silently.
            if (start <= end && end <= length &&
                length - (end - start) + 2 <= kInvocationLimit)
                SendMessageW(hwnd, EM_REPLACESEL, TRUE,
                             reinterpret_cast<LPARAM>(L"\r\n"));
        } else if (!shift && !other && msg == WM_KEYDOWN) {
            SendMessageW(e->invocationHwnd, WM_COMMAND,
                         MAKEWPARAM(ID_INV_SEND, BN_CLICKED), 0);
        }
        return 0;
    }
    if (msg == WM_CHAR && (wParam == L'\r' || wParam == L'\n') &&
        !e->invocationComposing) return 0;
    return DefSubclassProc(hwnd, msg, wParam, lParam);
}

// Unlike the ambient status pill, the invocation bar is explicitly interactive.
// A real edit control needs a normally activatable top-level window.
void applyInvocationAppearance(UiEngine* e) {
    if (!e || !e->invocationHwnd) return;
    HWND hwnd = e->invocationHwnd;
    const LONG_PTR style = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
    if (e->allowGlass && !e->contrastPill) {
        if (!(style & WS_EX_LAYERED)) SetWindowLongPtrW(hwnd, GWL_EXSTYLE, style | WS_EX_LAYERED);
        // The entire EDIT HWND is blended rather than just its background. Light-theme
        // controls need a stronger minimum opacity over arbitrary wallpapers.
        const BYTE alpha = barAlpha(e, lightBarTheme(e) ? (e->glassDensity==GlassDensity::dense ? 241 : 224)
            : (e->glassDensity==GlassDensity::dense ? 233 : 192));
        if (!SetLayeredWindowAttributes(hwnd, 0, alpha, LWA_ALPHA))
            SetWindowLongPtrW(hwnd, GWL_EXSTYLE, style & ~static_cast<LONG_PTR>(WS_EX_LAYERED));
    } else if (style & WS_EX_LAYERED) {
        SetWindowLongPtrW(hwnd, GWL_EXSTYLE, style & ~static_cast<LONG_PTR>(WS_EX_LAYERED));
    }
    RECT rc{};
    if (!e->contrastPill && GetClientRect(hwnd, &rc) && rc.right > 0 && rc.bottom > 0) {
        const int radius = rc.bottom;
        HRGN region = CreateRoundRectRgn(0, 0, rc.right + 1, rc.bottom + 1, radius, radius);
        if (region && !SetWindowRgn(hwnd, region, TRUE)) DeleteObject(region);
    } else {
        SetWindowRgn(hwnd, nullptr, TRUE);
    }
    // The shaped invocation window paints its own rounded outline. Suppress the
    // extra DWM frame outside that region, retaining the default high-contrast frame.
    const COLORREF nativeBorder = e->contrastPill ? 0xFFFFFFFFu : 0xFFFFFFFEu;
    DwmSetWindowAttribute(hwnd, 34 /*DWMWA_BORDER_COLOR*/, &nativeBorder, sizeof(nativeBorder));
    RedrawWindow(hwnd, nullptr, nullptr, RDW_ERASE | RDW_FRAME | RDW_INVALIDATE | RDW_ALLCHILDREN);
}

// Only static, catalogue-owned command descriptions are measured and written.
// This helper cannot touch the EDIT, send a command, or change keyboard focus.
void placeInvocationCommands(UiEngine* e, const InvocationLayout& L) {
    if (!e || !e->invocationCommands) return;
    HWND hint=e->invocationCommands;
    const int w=L.commands.right-L.commands.left, h=L.commands.bottom-L.commands.top;
    if (w<=0 || h<=0 || !*L.commandsText || !e->invocationLabelFont ||
        e->invocationFontDpi!=dpiForWindow(e->invocationHwnd)) { ShowWindow(hint,SW_HIDE); return; }
    // If the actual label uses an older/fallback font, do not draw a clipped
    // token. Recheck with the very HFONT installed in this child.
    HDC dc=GetDC(hint); SIZE measured{};
    if (!dc) { ShowWindow(hint,SW_HIDE); return; }
    HGDIOBJ old=SelectObject(dc,e->invocationLabelFont);
    const bool ok=old && old!=HGDI_ERROR && GetTextExtentPoint32W(dc,L.commandsText,
        static_cast<int>(wcslen(L.commandsText)),&measured);
    if (old && old!=HGDI_ERROR) SelectObject(dc,old);
    ReleaseDC(hint,dc);
    if (!ok || measured.cx<=0 || measured.cx>w || measured.cy<=0 || measured.cy>h) {
        ShowWindow(hint,SW_HIDE); return;
    }
    SetWindowTextW(hint,L.commandsText);
    SetWindowPos(hint,nullptr,L.commands.left,L.commands.top,w,h,
        SWP_NOZORDER|SWP_NOACTIVATE|SWP_SHOWWINDOW);
}

void refreshInvocationFonts(UiEngine* e) {
    if (!e || !e->invocationHwnd) return;
    const UINT dpi = dpiForWindow(e->invocationHwnd);
    if (e->invocationFontDpi == dpi && e->invocationFont && e->invocationLabelFont) return;
    HFONT editFont = makeFont(e->invocationHwnd, 15, FW_NORMAL);
    HFONT labelFont = makeFont(e->invocationHwnd, 11, FW_SEMIBOLD);
    // Keep the entire old font pair on allocation failure, and retry on the
    // next layout; do not leave a child referring to a deleted GDI object.
    if (!editFont || !labelFont) {
        if (editFont) DeleteObject(editFont);
        if (labelFont) DeleteObject(labelFont);
        return;
    }
    for (HWND child : {e->invocationEdit, e->invocationVoiceBtn,
                      GetDlgItem(e->invocationHwnd,ID_INV_SEND)}) {
        if (child) SendMessageW(child,WM_SETFONT,reinterpret_cast<WPARAM>(editFont),TRUE);
    }
    for (HWND child : {e->invocationLabel,e->invocationCommands})
        if (child) SendMessageW(child,WM_SETFONT,reinterpret_cast<WPARAM>(labelFont),TRUE);
    if (e->invocationFont) DeleteObject(e->invocationFont);
    if (e->invocationLabelFont) DeleteObject(e->invocationLabelFont);
    e->invocationFont = editFont;
    e->invocationLabelFont = labelFont;
    e->invocationFontDpi = dpi;
}

void positionInvocationBar(HWND hwnd, HMONITOR display = nullptr) {
    UiEngine* e = g_engine;
    if (!e || e->stopRequested.load() || e->invocationHwnd != hwnd || e->invocationRelayout) return;
    // Moving a window and changing child fonts send synchronous messages.
    // Avoid re-entering this layout through a notification from those calls.
    struct LayoutScope {
        bool& active;
        ~LayoutScope() { active = false; }
    } scope{e->invocationRelayout};
    e->invocationRelayout = true;
    const RECT workArea = monitorWorkArea(display ? display : activeMonitor());
    auto layout = [&] {
        return computeInvocationLayout(hwnd,workArea.right-workArea.left-S(hwnd,16),e ? e->invocationRows : 1,
            max(0,workArea.bottom-workArea.top-S(hwnd,32)));
    };
    auto place = [&](const InvocationLayout& L) {
        const int x = workArea.left + (workArea.right - workArea.left - L.w) / 2;
        const int y = max(workArea.top,workArea.bottom - L.h - S(hwnd,32));
        SetWindowPos(hwnd,HWND_TOPMOST,x,y,L.w,L.h,SWP_NOACTIVATE | SWP_SHOWWINDOW);
    };
    const UINT originalDpi = dpiForWindow(hwnd);
    InvocationLayout L = layout();
    place(L);
    // A hidden HWND can still have the DPI of its previous monitor. Use its
    // actual DPI after moving, never GetDpiForWindow on another app's HWND.
    if (dpiForWindow(hwnd) != originalDpi) {
        L = layout();
        place(L);
    }
    // Keep children glued to the layout.
    if (e) {
        SetWindowPos(e->invocationLabel, nullptr, L.label.left, L.label.top,
                     L.label.right - L.label.left, L.label.bottom - L.label.top,
                     SWP_NOZORDER | SWP_NOACTIVATE);
        SetWindowPos(e->invocationEdit, nullptr, L.edit.left, L.edit.top,
                     L.edit.right - L.edit.left, L.edit.bottom - L.edit.top,
                     SWP_NOZORDER | SWP_NOACTIVATE);
        SetWindowPos(e->invocationVoiceBtn, nullptr, L.btnVoice.left, L.btnVoice.top,
                     L.btnVoice.right - L.btnVoice.left, L.btnVoice.bottom - L.btnVoice.top,
                     SWP_NOZORDER | SWP_NOACTIVATE);
        HWND sendBtn = GetDlgItem(hwnd, ID_INV_SEND);
        if (sendBtn) {
            SetWindowPos(sendBtn, nullptr, L.btnSend.left, L.btnSend.top,
                         L.btnSend.right - L.btnSend.left, L.btnSend.bottom - L.btnSend.top,
                         SWP_NOZORDER | SWP_NOACTIVATE);
        }
        refreshInvocationFonts(e);
        placeInvocationCommands(e,L);
        if (e->invocationTips) SendMessageW(e->invocationTips,TTM_SETMAXTIPWIDTH,0,
            max(1,min(S(hwnd,320),workArea.right-workArea.left-S(hwnd,16))));
    }
}

void showInvocationBar(UiEngine* e, int focusVoice) {
    closeTrainingPreview(e);
    if (!e->invocationHwnd) return;
    if (!e->invocationShown) {
        retireLocalGuide(e);
        e->guideOrigin = foregroundGuideScope();
        ++e->invocationGeneration;
        SetWindowTextW(e->invocationEdit,L"");
    }
    positionInvocationBar(e->invocationHwnd);
    applyInvocationAppearance(e);
    ShowWindow(e->invocationHwnd, SW_SHOW);
    e->invocationShown = true;
    SetForegroundWindow(e->invocationHwnd);
    // If Windows rejects explicit activation, leave it clickable; never force focus into another app.
    if (GetForegroundWindow() == e->invocationHwnd)
        SetFocus(focusVoice && e->invocationVoiceBtn ? e->invocationVoiceBtn : e->invocationEdit);
}

void hideInvocationBar(UiEngine* e) {
    // Clearing the EDIT generates EN_CHANGE. Do not redisplay it during teardown.
    ++e->invocationGeneration;
    e->invocationShown = false;
    e->invocationRows = 1;
    e->pasteRefused = false;
    if (e->invocationHwnd) {
        if (e->invocationTips) SendMessageW(e->invocationTips,TTM_POP,0,0);
        ShowWindow(e->invocationHwnd, SW_HIDE);
        if (e->invocationEdit) SetWindowTextW(e->invocationEdit,L"");
    }
    e->invocationComposing=false;
}

// The native EDIT, STATIC and BUTTON children share the exact same base colour.
// The compositor blends the entire island with the desktop; the narrow reflective rim
// is outside their bounds. No captured wallpaper, fake glass or rectangular input panel.
void drawInvocationChrome(UiEngine* e, HWND hwnd, Graphics& g, const InvocationLayout& L) {
    FontFamily family(uiGdiPlusFamily());
    Font font(&family, S(hwnd, 10.5f), FontStyleRegular, UnitPixel);
    SolidBrush ink(colorFromRgb(barText(e,true)));
    const std::wstring status = e->pasteRefused ? uiText("e2ef105af6a8f455") : e->invocationStatusText.empty()
        ? uiText("f7fcb9b2978b3731") : wideFromUtf8(e->invocationStatusText);
    StringFormat fmt;
    fmt.SetLineAlignment(StringAlignmentCenter);
    fmt.SetFormatFlags(StringFormatFlagsNoWrap);
    fmt.SetTrimming(StringTrimmingEllipsisCharacter);
    const REAL left = static_cast<REAL>(L.label.right);
    if (L.edit.right<=left+S(hwnd,40)) return;
    RectF line(left, static_cast<REAL>(L.label.top), static_cast<REAL>(L.edit.right) - left,
               static_cast<REAL>(L.label.bottom - L.label.top));
    g.DrawString(status.c_str(),-1,&font,line,&fmt,&ink);
}

// Paint only the mark, not a second toolbar. The real buttons retain their
// native names, tab order, keyboard activation and accessibility roles.
bool drawComposerAction(UiEngine* e, HWND parent, const DRAWITEMSTRUCT* item) {
    if (!item || item->CtlType != ODT_BUTTON ||
        (item->CtlID != ID_INV_SEND && item->CtlID != ID_INV_VOICE)) return false;
    const int w=item->rcItem.right-item->rcItem.left, h=item->rcItem.bottom-item->rcItem.top;
    if (w<=0 || h<=0) return true;
    PaintBuffer buffer(item->hDC,w,h);
    Graphics g(buffer.dc());
    g.SetSmoothingMode(SmoothingModeAntiAlias);
    const bool hc=e->contrastPill, send=item->CtlID==ID_INV_SEND;
    const bool lightTheme=lightBarTheme(e);
    g.Clear(colorFromRgb(barSurface(e)));
    const auto it=e->controls.find(item->hwndItem);
    const bool hovered=it!=e->controls.end() && it->second.hovered;
    const bool pressed=(item->itemState & ODS_SELECTED)!=0 || (it!=e->controls.end() && it->second.pressed);
    const REAL cx=w/2.0f, cy=h/2.0f, inset=S(parent,3.0f), diam=min(w,h)-2.0f*inset;
    if (send || hovered || pressed) {
        const COLORREF tint=hc ? GetSysColor(COLOR_BTNFACE) :
            lightTheme ? (pressed ? RGB(183,190,204) : hovered ? RGB(197,204,217) : RGB(217,223,232)) :
            (pressed ? RGB(95,95,101) : hovered ? RGB(74,74,80) : RGB(57,57,63));
        SolidBrush face(colorFromRgb(tint));
        g.FillEllipse(&face,cx-diam/2,cy-diam/2,diam,diam);
    }
    if ((item->itemState & ODS_FOCUS)!=0 || item->hwndItem==GetFocus()) {
        Pen ring(colorFromRgb(hc ? GetSysColor(COLOR_HIGHLIGHT) : barText(e,true)),S(parent,1.3f));
        const REAL d=diam+S(parent,3.0f);
        g.DrawEllipse(&ring,cx-d/2,cy-d/2,d,d);
    }
    const COLORREF mark=hc ? GetSysColor((send || hovered || pressed) ? COLOR_BTNTEXT : COLOR_WINDOWTEXT) : barText(e);
    const REAL u=S(parent,1.0f);
    Pen stroke(colorFromRgb(mark),1.75f*u);
    stroke.SetStartCap(LineCapRound); stroke.SetEndCap(LineCapRound); stroke.SetLineJoin(LineJoinRound);
    if (send) {
        g.DrawLine(&stroke,cx,cy+6*u,cx,cy-6*u);
        g.DrawLine(&stroke,cx,cy-6*u,cx-5*u,cy-u);
        g.DrawLine(&stroke,cx,cy-6*u,cx+5*u,cy-u);
    } else {
        GraphicsPath mic; roundRectPath(mic,RectF(cx-2.8f*u,cy-7*u,5.6f*u,9*u),2.8f*u);
        g.DrawPath(&stroke,&mic);
        g.DrawArc(&stroke,cx-6*u,cy-5*u,12*u,11*u,0.0f,180.0f);
        g.DrawLine(&stroke,cx,cy+6*u,cx,cy+8*u);
        g.DrawLine(&stroke,cx-2.5f*u,cy+8*u,cx+2.5f*u,cy+8*u);
    }
    return true;
}

// The old accessibility/programmatic button still toggles voice, but cannot mint
// a progress ticket. Only direct hardware input on this foreground button can.
LRESULT CALLBACK objectiveVoiceButtonProc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp,UINT_PTR id,DWORD_PTR data) {
    auto* e=reinterpret_cast<UiEngine*>(data);
    if (!e) return DefSubclassProc(hwnd,msg,wp,lp);
    if (msg==WM_NCDESTROY) {
        e->objectiveVoicePressed=false; RemoveWindowSubclass(hwnd,objectiveVoiceButtonProc,id);
        return DefSubclassProc(hwnd,msg,wp,lp);
    }
    auto allowed=[&] { return e->sessionAvailable && e->invocationShown && e->invocationVoiceBtn==hwnd &&
        IsWindowVisible(hwnd) && IsWindowEnabled(hwnd) && GetForegroundWindow()==e->invocationHwnd; };
    if (msg==WM_CAPTURECHANGED || msg==WM_CANCELMODE || msg==WM_KILLFOCUS || msg==WM_SHOWWINDOW)
        e->objectiveVoicePressed=false;
    if (msg==WM_KEYDOWN && (wp==VK_RETURN || wp==VK_SPACE) && allowed() &&
        GetFocus()==hwnd && approvalMessageSourceAllowed(false)) {
        if (!(static_cast<ULONG_PTR>(lp)&(1ULL<<30))) {
            closeTrainingPreview(e); fireAction(e,6,"direct-gesture");
        }
        return 0;
    }
    if (msg==WM_KEYUP && (wp==VK_RETURN || wp==VK_SPACE) && approvalMessageSourceAllowed(false)) return 0;
    if (msg==WM_LBUTTONDOWN) e->objectiveVoicePressed=allowed() && approvalMessageSourceAllowed(true);
    if (msg==WM_LBUTTONUP && e->objectiveVoicePressed) {
        const bool same=allowed() && GetCapture()==hwnd && approvalMessageSourceAllowed(true);
        e->objectiveVoicePressed=false;
        RECT rect{}; POINT p{GET_X_LPARAM(lp),GET_Y_LPARAM(lp)};
        // Do not call the default click as well as dispatching our own.
        if (GetCapture()==hwnd) ReleaseCapture();
        SendMessageW(hwnd,BM_SETSTATE,FALSE,0);
        if (same && GetClientRect(hwnd,&rect) && PtInRect(&rect,p)) {
            closeTrainingPreview(e); fireAction(e,6,"direct-gesture");
        }
        return 0;
    }
    return DefSubclassProc(hwnd,msg,wp,lp);
}

void createInvocationBar(UiEngine* e) {
    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.lpfnWndProc = DefWindowProcW;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = L"LumiereInvocationBar";
    wc.hCursor = LoadCursorW(nullptr,reinterpret_cast<LPCWSTR>(IDC_ARROW));
    wc.hbrBackground = nullptr;
    RegisterClassExW(&wc);

    InvocationLayout L = computeInvocationLayout(nullptr);
    e->invocationHwnd = CreateWindowExW(
        WS_EX_TOPMOST | WS_EX_TOOLWINDOW,
        L"LumiereInvocationBar", L"Lumi\u00e8re",
        WS_POPUP | WS_CLIPCHILDREN,
        0, 0, L.w, L.h,
        nullptr, nullptr, wc.hInstance, nullptr
    );
    if (!e->invocationHwnd) return;
    applyCossWindowChrome(e->invocationHwnd, false);

    // Store engine for the dedicated window proc, then swap it in before
    // any child traffic arrives.
    SetWindowLongPtrW(e->invocationHwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(e));
    SetWindowLongPtrW(e->invocationHwnd, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(invocationBarProc));

    HFONT editFont = makeFont(e->invocationHwnd, 15, FW_NORMAL);
    e->invocationFont = editFont;
    e->invocationLabelFont = makeFont(e->invocationHwnd, 11, FW_SEMIBOLD);
    e->invocationFontDpi = dpiForWindow(e->invocationHwnd);
    // Keep the label immediately before the input in the child order for MSAA/UIA.
    e->invocationLabel = CreateWindowExW(0,L"STATIC",uiText("12775c8ae87abadc"),
        WS_CHILD | WS_VISIBLE | SS_LEFT | SS_CENTERIMAGE,0,0,0,0,
        e->invocationHwnd,nullptr,wc.hInstance,nullptr);
    SendMessageW(e->invocationLabel,WM_SETFONT,reinterpret_cast<WPARAM>(e->invocationLabelFont),TRUE);

    // Borderless edit over the painted input area.
    e->invocationEdit = CreateWindowExW(0, L"EDIT", L"",
                                        WS_CHILD | WS_VISIBLE | WS_TABSTOP | ES_MULTILINE | ES_AUTOHSCROLL | ES_AUTOVSCROLL,
                                        L.edit.left, L.edit.top,
                                        L.edit.right - L.edit.left, L.edit.bottom - L.edit.top,
                                        e->invocationHwnd, reinterpret_cast<HMENU>(ID_INV_EDIT), wc.hInstance, nullptr);
    SendMessageW(e->invocationEdit, EM_SETLIMITTEXT, kInvocationLimit, 0);
    SendMessageW(e->invocationEdit, WM_SETFONT, reinterpret_cast<WPARAM>(editFont), TRUE);
    // EM_SETCUEBANNER cannot be used with ES_MULTILINE (Microsoft Learn).
    // The actual edit stays empty/inert until the user supplies a draft.
    SetWindowSubclass(e->invocationEdit, invocationEditSubclassProc, 1, reinterpret_cast<DWORD_PTR>(e));

    // Native button accessibility names remain available when only their icons are visible.
    e->invocationVoiceBtn = createCossButton(e->invocationHwnd, uiText("eb8fac38907c99ec"), ID_INV_VOICE,
                                             L.btnVoice.left, L.btnVoice.top,
                                             L.btnVoice.right - L.btnVoice.left,
                                             L.btnVoice.bottom - L.btnVoice.top,
                                             kBtnIconMic, editFont, wc.hInstance);
    SetWindowSubclass(e->invocationVoiceBtn,objectiveVoiceButtonProc,31,reinterpret_cast<DWORD_PTR>(e));
    HWND sendButton = createCossButton(e->invocationHwnd, uiText("e1d12d1a29a77b00"), ID_INV_SEND,
                     L.btnSend.left, L.btnSend.top,
                     L.btnSend.right - L.btnSend.left,
                     L.btnSend.bottom - L.btnSend.top,
                     kBtnPrimary, editFont, wc.hInstance);
    // Hover labels are local, static and owned by the invocation window.
    HWND tips=CreateWindowExW(WS_EX_TOPMOST|WS_EX_NOACTIVATE,TOOLTIPS_CLASSW,nullptr,
        WS_POPUP|TTS_ALWAYSTIP|TTS_NOPREFIX,0,0,0,0,e->invocationHwnd,nullptr,wc.hInstance,nullptr);
    auto describe=[&](HWND control,const wchar_t* name) {
        if (!tips || !control) return;
        TOOLINFOW tool{}; tool.cbSize=sizeof(tool); tool.hwnd=e->invocationHwnd;
        tool.uFlags=TTF_IDISHWND|TTF_SUBCLASS; tool.uId=reinterpret_cast<UINT_PTR>(control);
        tool.lpszText=const_cast<wchar_t*>(name);
        SendMessageW(tips,TTM_ADDTOOLW,0,reinterpret_cast<LPARAM>(&tool));
    };
    e->invocationSendBtn = sendButton;
    e->invocationTips = tips;
    // Created after the input and action buttons: the original edit label,
    // tab order and UI Automation relationship are unchanged. No TABSTOP.
    e->invocationCommands = CreateWindowExW(0,L"STATIC",L"",
        WS_CHILD | SS_LEFTNOWORDWRAP | SS_NOPREFIX | SS_CENTERIMAGE,0,0,0,0,
        e->invocationHwnd,nullptr,wc.hInstance,nullptr);
    if (e->invocationCommands) SendMessageW(e->invocationCommands,WM_SETFONT,
        reinterpret_cast<WPARAM>(e->invocationLabelFont),TRUE);
    // Long descriptions use TTN_GETDISPINFO (catalogue lifetime), not the
    // 80-character standard tooltip buffer. They are never draft content.
    describe(e->invocationEdit,LPSTR_TEXTCALLBACKW);
    describe(e->invocationCommands,LPSTR_TEXTCALLBACKW);
    if (tips) SendMessageW(tips,TTM_SETMAXTIPWIDTH,0,S(e->invocationHwnd,320));
    describe(e->invocationVoiceBtn,uiText("eb8fac38907c99ec"));
    describe(sendButton,uiText("e79e2c6ff8a14b91"));
}

LRESULT CALLBACK invocationBarProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    UiEngine* eng = reinterpret_cast<UiEngine*>(GetWindowLongPtrW(hwnd,GWLP_USERDATA));
    if (msg==WM_NOTIFY && eng && lParam) {
        auto* info=reinterpret_cast<NMTTDISPINFOW*>(lParam);
        if (eng->invocationTips && info->hdr.hwndFrom==eng->invocationTips && info->hdr.code==TTN_GETDISPINFOW &&
            (info->uFlags&TTF_IDISHWND) && info->hdr.idFrom &&
            (info->hdr.idFrom==reinterpret_cast<UINT_PTR>(eng->invocationEdit) ||
             info->hdr.idFrom==reinterpret_cast<UINT_PTR>(eng->invocationCommands))) {
            // Fixed static catalogue memory; no callback to the model or input.
            info->lpszText=const_cast<wchar_t*>(uiText("r11.commands.help"));
            info->hinst=nullptr;
            return 0;
        }
    }
    if (msg==WM_DPICHANGED && eng) {
        // This is a docked bar, not a freely dragged window. Recompute its
        // bottom-centred position from its own monitor after the DPI/move
        // transition, not inside a nested SetWindowPos. Never reopen a hidden
        // composer or steal focus from the app that is now in front.
        postCommand(eng,[eng,hwnd] {
            if (eng->stopRequested.load() || !eng->invocationShown ||
                eng->invocationHwnd != hwnd || !IsWindowVisible(hwnd)) return;
            positionInvocationBar(hwnd,activeMonitor(hwnd));
            applyInvocationAppearance(eng);
        });
        return 0;
    }
    if (msg==WM_LBUTTONDOWN && eng && eng->invocationEdit && GetForegroundWindow()==hwnd) {
        // Clicking the glass padding beside the input also focuses the native field.
        RECT client{}; GetClientRect(hwnd,&client);
        const auto layout=computeInvocationLayout(hwnd,client.right,eng->invocationRows,client.bottom);
        const int focusBottom=*layout.commandsText ? layout.commands.top : layout.bodyH;
        if (GET_Y_LPARAM(lParam)<focusBottom && GET_X_LPARAM(lParam)<layout.btnVoice.left) SetFocus(eng->invocationEdit);
        return 0;
    }
    if (msg == WM_COMMAND && eng) {
        int id = LOWORD(wParam);
        if (id==ID_INV_EDIT && HIWORD(wParam)==EN_CHANGE && eng->invocationShown &&
            reinterpret_cast<HWND>(lParam)==eng->invocationEdit) {
            ++eng->invocationDraftRevision;
            if (!invocationPasteBlocksSubmit(eng)) eng->pasteRefused=false;
            const auto lines=SendMessageW(eng->invocationEdit,EM_GETLINECOUNT,0,0);
            const int rows=lines>3 ? 3 : lines>1 ? static_cast<int>(lines) : 1;
            if (rows!=eng->invocationRows) {
                eng->invocationRows=rows;
                positionInvocationBar(hwnd,activeMonitor(hwnd));
                applyInvocationAppearance(eng);
            }
            InvalidateRect(hwnd,nullptr,FALSE);
            return 0;
        }
        if (id == ID_INV_SEND && HIWORD(wParam)==BN_CLICKED && eng->invocationShown) {
            // A reentrant native message during delayed clipboard rendering
            // or replacement verification must never submit a partial draft.
            if (invocationPasteBlocksSubmit(eng)) return 0;
            const std::string text = editTextUtf8(eng->invocationEdit);
            if (text.find_first_not_of(" \t\r\n")==std::string::npos) {
                SetFocus(eng->invocationEdit);
                return 0;
            }
            closeTrainingPreview(eng);
            // A rejected paste leaves the previous draft intact. Do not silently send that
            // previous draft instead: the user must edit, paste successfully or cancel.
            if (eng->pasteRefused) { SetFocus(eng->invocationEdit); return 0; }
            hideInvocationBar(eng);
            fireAction(eng, 5, text.c_str());
            return 0;
        }
        if (id == ID_INV_VOICE && HIWORD(wParam)==BN_CLICKED && eng->invocationShown) {
            closeTrainingPreview(eng);
            fireAction(eng, 6, "toggle");
            return 0;
        }
    }
    if (msg == WM_DRAWITEM && eng) {
        const DRAWITEMSTRUCT* dis = reinterpret_cast<const DRAWITEMSTRUCT*>(lParam);
        if (drawComposerAction(eng, hwnd, dis)) return TRUE;
    }
    if (msg == WM_PAINT) {
        PAINTSTRUCT ps;
        HDC hdc = BeginPaint(hwnd, &ps);
        RECT rc{};
        GetClientRect(hwnd, &rc);
        int w = rc.right - rc.left, h = rc.bottom - rc.top;
        {
            PaintBuffer buffer(hdc, w, h);
            Graphics g(buffer.dc());
            g.SetSmoothingMode(SmoothingModeAntiAlias);
            g.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
            InvocationLayout L = computeInvocationLayout(hwnd,w,eng ? eng->invocationRows : 1,h);
            // One neutral smoked-glass capsule, not a separate rectangular command palette.
            const bool contrast = eng && eng->contrastPill;
            const bool lightTheme=lightBarTheme(eng);
            const COLORREF fill=barSurface(eng);
            SolidBrush body(Color(255, GetRValue(fill), GetGValue(fill), GetBValue(fill)));
            g.FillRectangle(&body, 0, 0, w, h);
            if (eng && eng->allowGlass && !contrast) {
                RectF sheenRect(0.0f, 0.0f, static_cast<REAL>(w), S(hwnd, 7.0f));
                const BYTE sheen = eng->glassDensity == GlassDensity::dense ? 14 : 32;
                LinearGradientBrush reflection(sheenRect, Color(sheen,255,255,255),Color(0,255,255,255),LinearGradientModeVertical);
                g.FillRectangle(&reflection,sheenRect);
            }
            const RectF outline(1.0f,1.0f,static_cast<REAL>(w)-2.0f,static_cast<REAL>(h)-2.0f);
            GraphicsPath frame;
            if (!contrast) roundRectPath(frame, outline, outline.Height/2.0f); else frame.AddRectangle(outline);
            Pen outer(contrast ? Color(255, GetRValue(GetSysColor(COLOR_WINDOWTEXT)), GetGValue(GetSysColor(COLOR_WINDOWTEXT)), GetBValue(GetSysColor(COLOR_WINDOWTEXT))) : lightTheme ? colorFromRgb(kLightBarBorder,150) : Color(105,225,230,235), 1.0f);
            g.DrawPath(&outer,&frame);
            drawLumiereStar(g, S(hwnd, 29.0f), L.bodyH/2.0f, S(hwnd, 12.0f), contrast,lightTheme);
            // Keyboard hints share the message header.
            if (eng) drawInvocationChrome(eng, hwnd, g, L);
            // Visible focus outline for the borderless EDIT, painted just
            // outside its bounds (the child keeps its native caret/text).
            // Focus changes already invalidate this parent via the subclass.
            if (eng && eng->invocationEdit && GetFocus() == eng->invocationEdit) {
                const REAL pad = S(hwnd, 4.0f);
                RectF focusRect(static_cast<REAL>(L.edit.left) - pad,
                                static_cast<REAL>(L.edit.top) - pad,
                                static_cast<REAL>(L.edit.right - L.edit.left) + pad * 2,
                                static_cast<REAL>(L.edit.bottom - L.edit.top) + pad * 2);
                GraphicsPath focusPath;
                roundRectPath(focusPath, focusRect, S(hwnd, 8.0f));
                Pen focusPen(colorFromRgb(contrast ? GetSysColor(COLOR_HIGHLIGHT)
                                                   : barText(eng, true)),
                             S(hwnd, 1.5f));
                g.DrawPath(&focusPen, &focusPath);
            }
            g.Flush(FlushIntentionSync);
        }
        EndPaint(hwnd, &ps);
        return 0;
    }
    if (msg == WM_CTLCOLOREDIT || msg == WM_CTLCOLORSTATIC) { // STATIC: a disabled edit
        HDC hdc = reinterpret_cast<HDC>(wParam);
        const bool contrast = eng && eng->contrastPill;
        const bool label=eng && (reinterpret_cast<HWND>(lParam)==eng->invocationLabel ||
                                  reinterpret_cast<HWND>(lParam)==eng->invocationCommands);
        SetTextColor(hdc,barText(eng,label));
        SetBkColor(hdc,barSurface(eng));
        SetDCBrushColor(hdc,barSurface(eng));
        return reinterpret_cast<LRESULT>(contrast ? GetSysColorBrush(COLOR_WINDOW) : GetStockObject(DC_BRUSH));
    }
    if (msg == WM_ERASEBKGND) {
        return 1;
    }
    if (msg == WM_DESTROY) {
        if (eng) {
            ++eng->invocationGeneration;
            eng->invocationHwnd = nullptr;
            eng->invocationLabel = nullptr;
            eng->invocationCommands = nullptr;
            eng->invocationEdit = nullptr;
            eng->invocationVoiceBtn = nullptr;
            eng->invocationSendBtn = nullptr;
            eng->invocationTips = nullptr;
            eng->invocationFontDpi = 0;
            eng->invocationShown = false;
        }
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

// ---------------------------------------------------------------------------
// Settings & onboarding window — coss layout
// ---------------------------------------------------------------------------

constexpr int ID_SET_PROVIDER = 3001;
constexpr int ID_SET_BASEURL = 3002;
constexpr int ID_SET_MODEL = 3003;
constexpr int ID_SET_APIKEY = 3004;
constexpr int ID_SET_STT_ENABLED = 3005;
constexpr int ID_SET_STT_MODEL = 3006;
constexpr int ID_SET_SILENT = 3007;
constexpr int ID_SET_STATUS = 3008;
constexpr int ID_SET_SPEECH_LANGUAGE = 3016;
constexpr int ID_SET_POLICY = 3017;
constexpr int ID_SET_SAPI_VOICE = 3018;
constexpr int ID_SET_TEST = 3009;
constexpr int ID_SET_SAVE = 3010;
constexpr int ID_SET_CLOSE = 3011;
constexpr int ID_SET_BROWSER_HISTORY = 3012;
constexpr int ID_SET_LOWERS_SOUND = 3013;
constexpr int ID_SET_SHARE_DECISION = 3014;
constexpr int ID_SET_PERSONAL_WORDS = 3015;
constexpr int ID_SET_GO_MODELS = 3020;
constexpr int ID_SET_VISION = 3021;
constexpr int ID_SET_AZURE_ENABLED = 3022;
constexpr int ID_SET_AZURE_REGION = 3023;
constexpr int ID_SET_AZURE_KEY = 3024;
constexpr int ID_SET_AZURE_VOICE = 3025;
constexpr int ID_SET_AZURE_STT_ENABLED = 3026;
constexpr int ID_SET_WHISPER_MODEL = 3027;
constexpr int ID_SET_WHISPER_DIR = 3028;
constexpr int ID_SET_LOCAL_ENGINE = 3029;
constexpr int ID_SET_MIC_OPEN = 3042;
constexpr int ID_SET_INTERFACE_LANGUAGE = 3043;
constexpr int ID_SET_UI_THEME = 3044;
constexpr int ID_SET_REPLY_SIZE = 3045;
#include "lumiere_microphone_dialog.h"
#include "lumiere_ptt_dialog.h"

struct AzureVoiceOption {
    const char* id;
    const wchar_t* label;
};
constexpr AzureVoiceOption kAzureVoiceOptions[] = {
    {"pt-PT-RaquelNeural", L"Raquel (PT-PT)"},
    {"pt-PT-DuarteNeural", L"Duarte (PT-PT)"},
    {"pt-PT-FernandaNeural", L"Fernanda (PT-PT)"},
    {"en-GB-SoniaNeural", L"Sonia (EN-GB)"},
    {"en-GB-RyanNeural", L"Ryan (EN-GB)"},
    {"en-US-AvaMultilingualNeural", L"Ava (EN-US Multi)"},
    {"en-US-AndrewMultilingualNeural", L"Andrew (EN-US Multi)"},
    {"en-US-AriaNeural", L"Aria (EN-US)"},
    {"en-US-GuyNeural", L"Guy (EN-US)"},
    {"es-ES-ElviraNeural", L"Elvira (ES-ES)"},
    {"es-ES-AlvaroNeural", L"\u00c1lvaro (ES-ES)"},
    {"es-ES-AbrilNeural", L"Abril (ES-ES)"},
    {"fr-FR-DeniseNeural", L"Denise (FR-FR)"},
    {"fr-FR-HenriNeural", L"Henri (FR-FR)"},
    {"fr-FR-VivienneMultilingualNeural", L"Vivienne (FR-FR Multi)"},
    {"fr-FR-RemyMultilingualNeural", L"R\u00e9my (FR-FR Multi)"},
};
constexpr int kAzureVoiceOptionCount = static_cast<int>(sizeof(kAzureVoiceOptions) / sizeof(kAzureVoiceOptions[0]));
int azureVoiceIndexForId(const std::string& id) {
    for (int i = 0; i < kAzureVoiceOptionCount; ++i) {
        if (id == kAzureVoiceOptions[i].id) return i;
    }
    return 0;
}

struct WhisperModelOption {
    const char* id;
    const wchar_t* label;
};
constexpr WhisperModelOption kWhisperModelOptions[] = {
    {"ggml-base.bin", L"ggml-base.bin (~155 MB)"},
    {"ggml-small-q5_1.bin", L"ggml-small-q5_1.bin (~195 MB)"},
    {"ggml-large-v3-turbo-q5_0.bin", L"ggml-large-v3-turbo-q5_0.bin (~560 MB)"},
};
constexpr int kWhisperModelOptionCount = static_cast<int>(sizeof(kWhisperModelOptions) / sizeof(kWhisperModelOptions[0]));
int whisperModelIndexForId(const std::string& id) {
    for (int i = 0; i < kWhisperModelOptionCount; ++i) {
        if (id == kWhisperModelOptions[i].id) return i;
    }
    return 0;
}


// Forward declarations for surfaces refreshed on a confirmed language change.
void relayoutSettings(UiEngine* e);
void ensureSettingsFocusVisible(UiEngine* e);
void refreshTrayTip(UiEngine* e);
bool renderPill(UiEngine* e);
void renderAnswer(UiEngine* e, lumiere_reply_latency::Probe::Attempt measured,const ReplyMenuAnchor* anchor);
const wchar_t* stateLabel(int state);
const wchar_t* objectiveCaption(UiEngine* e);
void relayoutTrainingPreview(UiEngine* e, bool fontChanged);
void relayoutConfirmationReview(UiEngine* e, bool fontChanged);

bool comboDropped(HWND combo) {
    return combo && SendMessageW(combo, CB_GETDROPPEDSTATE, 0, 0) != FALSE;
}
// Replace one combo item's text safely without CB_RESETCONTENT: insert the
// new label BEFORE deleting the old entry so a failed insertion can never
// remove an item or shift downstream voice/device indices out of alignment.
// Selection, item data, focus and enabled state are preserved.
bool replaceComboItemText(HWND combo, LRESULT index, const wchar_t* text, bool knownUnavailableRow = false) {
    if (!combo || index < 0 || !text) return false;
    const LRESULT count = SendMessageW(combo, CB_GETCOUNT, 0, 0);
    if (count == CB_ERR || index >= count) return false;
    const LRESULT selected = SendMessageW(combo, CB_GETCURSEL, 0, 0);
    const LRESULT data = SendMessageW(combo, CB_GETITEMDATA, index, 0);
    // -1 is both CB_ERR and the intentionally unavailable engine sentinel.
    // Only its independently recorded row is allowed to carry that value.
    if ((data == CB_ERR) != knownUnavailableRow) return false;
    const LRESULT inserted = SendMessageW(combo, CB_INSERTSTRING, index,
                                          reinterpret_cast<LPARAM>(text));
    if (inserted != index) {
        if (inserted >= 0) SendMessageW(combo, CB_DELETESTRING, inserted, 0);
        if (selected != CB_ERR) SendMessageW(combo, CB_SETCURSEL, selected, 0);
        return false;
    }
    if (SendMessageW(combo, CB_SETITEMDATA, index, data) == CB_ERR) {
        // The newly inserted row has no trusted metadata. Never substitute
        // its default zero for a saved unavailable engine or another device.
        SendMessageW(combo, CB_DELETESTRING, index, 0);
        if (selected != CB_ERR) SendMessageW(combo, CB_SETCURSEL, selected, 0);
        return false;
    }
    if (SendMessageW(combo, CB_DELETESTRING, index + 1, 0) == CB_ERR) {
        SendMessageW(combo, CB_DELETESTRING, index, 0);
        if (selected != CB_ERR) SendMessageW(combo, CB_SETCURSEL, selected, 0);
        return false;
    }
    if (selected != CB_ERR) SendMessageW(combo, CB_SETCURSEL, selected, 0);
    return true;
}
std::wstring comboItemText(HWND combo, LRESULT index) {
    const LRESULT length = SendMessageW(combo, CB_GETLBTEXTLEN, index, 0);
    if (length <= 0) return {};
    std::wstring text(static_cast<size_t>(length) + 1, L'\0');
    const LRESULT copied = SendMessageW(combo, CB_GETLBTEXT, index,
                                        reinterpret_cast<LPARAM>(text.data()));
    if (copied < 0) return {};
    text.resize(static_cast<size_t>(copied));
    return text;
}
// Relabel native-owned items identified by a known catalog entry in any
// locale. User/Swift/provider/voice names never match and stay untouched.
void relabelKnownComboItems(HWND combo, const char* const* ids, size_t count) {
    if (!combo) return;
    const LRESULT items = SendMessageW(combo, CB_GETCOUNT, 0, 0);
    for (LRESULT i = 0; i < items; ++i) {
        const std::wstring current = comboItemText(combo, i);
        if (current.empty()) continue;
        for (size_t j = 0; j < count; ++j) {
            if (lumiere_interface::matchesAnyLocale(ids[j], current.c_str())) {
                replaceComboItemText(combo, i, uiText(ids[j]));
                break;
            }
        }
    }
}

void syncInterfacePendingLabel(UiEngine* e) {
    if (!e || !e->settingsInterfacePending) return;
    if (e->interfaceState.pendingActive && e->interfaceState.pending >= 0) {
        std::wstring text = uiText("interface-language-pending");
        text += lumiere_interface::kLanguageNames[e->interfaceState.pending];
        SetWindowTextW(e->settingsInterfacePending, text.c_str());
        ShowWindow(e->settingsInterfacePending, SW_SHOWNOACTIVATE);
    } else {
        SetWindowTextW(e->settingsInterfacePending, L"");
        ShowWindow(e->settingsInterfacePending, SW_HIDE);
    }
}
void syncInterfaceCombo(UiEngine* e) {
    // The combo always shows the confirmed language, including while a
    // request is pending. It is never disabled for a pending request.
    if (e && e->settingsInterfaceLanguage)
        SendMessageW(e->settingsInterfaceLanguage, CB_SETCURSEL,
                     e->interfaceState.confirmed, 0);
    syncInterfacePendingLabel(e);
}
void invalidateInterfacePending(UiEngine* e) {
    if (!e) return;
    e->interfaceState.invalidatePending();
    ++e->settingsGeneration;
    e->settingsOpenForLanguage = false;
    e->pendingSettingsHwnd = nullptr;
    e->pendingInterfaceCombo = nullptr;
    syncInterfacePendingLabel(e);
}

// The owner-drawn switch's visible row is painted separately. Its HWND
// caption is the standard native button's accessible name: only the
// acknowledged output mode is described as current (not a TTS receipt).
const wchar_t* replyModeControlName(const UiEngine* e) {
    if (!e->replyModeRevision) return uiText("r11.reply.mode-unconfirmed");
    return e->replyTextOnly ? uiText("r11.reply.mode-text-current") : uiText("r11.reply.mode-voice-current");
}

void refreshReplyModeControl(UiEngine* e) {
    if (!e) return;
    const HWND parent=e->settingsHwnd, control=e->settingsSilent;
    const auto generation=e->settingsGeneration;
    const auto presentation=e->settingsPresentation.generation();
    const auto revision=e->replyModeRevision;
    const bool textOnly=e->replyTextOnly;
    const int language=lumiere_interface::languageIndex();
    const auto current=[&] {
        if (!parent || !control || e->settingsHwnd!=parent || e->settingsSilent!=control ||
            e->settingsGeneration!=generation || e->settingsPresentation.generation()!=presentation ||
            e->replyModeRevision!=revision || e->replyTextOnly!=textOnly ||
            lumiere_interface::languageIndex()!=language || e->stopRequested.load() ||
            !IsWindow(parent) || !IsWindow(control) || GetParent(control)!=parent ||
            GetDlgItem(parent,ID_SET_SILENT)!=control) return false;
        const auto it=e->controls.find(control);
        return it!=e->controls.end() && it->second.variant==kBtnSwitch;
    };
    if (!current()) return;
    // Preserve the existing unconfirmed visual snapshot until the first
    // real ACK, and leave the physical-click gate and enablement unchanged.
    if (revision) {
        e->controls.find(control)->second.on=textOnly;
        invalidateControl(e,control);
    }
    const std::wstring name=replyModeControlName(e);
    wchar_t buffer[256]{};
    const auto matches=[&] {
        const int count=GetWindowTextW(control,buffer,256);
        return count>0 && std::wstring_view(buffer,static_cast<size_t>(count))==name;
    };
    if (matches() || !current()) return;
    if (!SetWindowTextW(control,name.c_str()) || !current()) return;
    // Native caption writes/queries can reenter a window procedure. Never
    // announce a stale/replaced/hidden control or an unverified write.
    if (!matches() || !current() || !e->sessionAvailable ||
        !IsWindowVisible(parent) || !IsWindowVisible(control)) return;
    NotifyWinEvent(EVENT_OBJECT_NAMECHANGE,control,OBJID_CLIENT,CHILDID_SELF);
}

// Relabel-only refresh of every native surface. Drafts, focus, consent
// state, selections and edited fields are preserved: no populate, no
// provider/vision reset, no model invalidation, no forced SetFocus.
// Dynamic Swift-supplied text (status/hardware/permissions/update detail,
// answer, confirmation summary/hint, training content) is not retranslated.
void refreshInterfaceLanguageControls(UiEngine* e, bool settingsOnly=false) {
    if (!e) return;
    auto setText = [](HWND hwnd, const wchar_t* text) {
        if (hwnd) SetWindowTextW(hwnd, text);
    };
    const bool settingsDeferred = comboDropped(e->settingsPolicyCombo) ||
        comboDropped(e->settingsSapiVoice) || comboDropped(e->settingsLocalEngine) ||
        comboDropped(e->settingsSpeechLanguage) || comboDropped(e->settingsInterfaceLanguage);
    if (settingsDeferred) e->comboRelabelDeferred = true;
    if (!settingsDeferred) {
        if (e->settingsHwnd) setText(e->settingsHwnd, uiText("6729b9d0fa76cc22"));
        setText(e->micOpen, uiText("27a021200339b4a8"));
        setText(e->settingsPolicyLabel, uiText("b382dda16e86e1ef"));
        if (e->settingsPolicyCombo && SendMessageW(e->settingsPolicyCombo, CB_GETCOUNT, 0, 0) == 2) {
            replaceComboItemText(e->settingsPolicyCombo, 0, uiText("73222fa0544bb701"));
            replaceComboItemText(e->settingsPolicyCombo, 1, uiText("aba503c0830c9032"));
        }
        setText(e->settingsShareDecision, uiText("b2b0b6c7d777be3b"));
        if (e->settingsVision) {
            // Text only: preserve the consent switch exactly as the user
            // left it; never call refreshVisionControl here.
            const bool on = e->controls[e->settingsVision].on;
            std::wstring name = isLocalPreset(e->selectedProvider)
                ? uiText("a62fc261402a37e6") : uiText("662ce5c0808bfb01");
            name += on ? uiText("8f2340526a21e0b3") : uiText("d3d9bfb0017a3d3e");
            setText(e->settingsVision, name.c_str());
        }
        setText(e->settingsSttEnabled, uiText("b193f943d4243eff"));
        setText(e->settingsAzureEnabled, uiText("f0ee50c5b2c7d70c"));
        setText(e->settingsAzureSttEnabled, uiText("9ae9f702e21ba55a"));
        refreshReplyModeControl(e);
        setText(e->settingsBrowserHistory, uiText("61337d31f02e25bd"));
        setText(e->settingsLowersSound, uiText("68e10ebfe296695a"));
        setText(e->settingsSpeechLabel, uiText("d6b277540813915f"));
        if (e->settingsSpeechLanguage &&
            SendMessageW(e->settingsSpeechLanguage, CB_GETCOUNT, 0, 0) == kSpeechChoiceCount) {
            for (int i = 0; i < kSpeechChoiceCount; ++i) {
                const wchar_t* label = kSpeechChoices[i].nativeIndex >= 0 ? lumiere_interface::kLanguageNames[kSpeechChoices[i].nativeIndex] : uiText(kSpeechChoices[i].displayID);
                if (comboItemText(e->settingsSpeechLanguage, i) != label)
                    replaceComboItemText(e->settingsSpeechLanguage, i, label);
            }
        }
        setText(e->settingsSapiVoiceLabel, uiText("c3121a466523852f"));
        setText(e->settingsLocalEngineLabel, uiText("bc89c5bb76ba0ce0"));
        setText(e->settingsInterfaceLabel, uiText("interface-language-label"));
        // Theme names follow the active interface language.
        setText(e->settingsThemeLabel,
                lumiere_themes::themeSelectorLabel(lumiere_interface::languageIndex()));
        if (e->settingsTheme &&
            SendMessageW(e->settingsTheme, CB_GETCOUNT, 0, 0) == lumiere_themes::kThemeCount) {
            for (const auto& t : lumiere_themes::kThemes)
                replaceComboItemText(e->settingsTheme, static_cast<int>(t.id),
                    lumiere_themes::themeName(t.id, lumiere_interface::languageIndex()));
        }
        setText(e->settingsReplySizeLabel,uiText("r11.reply.size"));
        if(e->settingsReplySize&&SendMessageW(e->settingsReplySize,CB_GETCOUNT,0,0)==5){
            for(int i=0;i<5;i++)replaceComboItemText(e->settingsReplySize,i,replyFontChoiceLabel(lumiere_reply_reading::sizeFromRow(i)));
            SendMessageW(e->settingsReplySize,CB_SETCURSEL,lumiere_reply_reading::rowFromSize(e->preferredAnswerTextSize),0);
        }
        setText(e->settingsTestButton, uiText("ed4ad93f9e21bfef"));
        if (e->settingsGoModelsButton) {
            // Preserve the Go Models state: loading / loaded / idle.
            setText(e->settingsGoModelsButton, !e->goModelsPending.empty()
                ? uiText("bd6c5064e0e18fa9")
                : (!e->goModelsLoadedID.empty() && !e->goModels.empty())
                    ? uiText("464433a5be8133c3") : uiText("603db5ed5c71e007"));
        }
        if (e->settingsHwnd) {
            setText(GetDlgItem(e->settingsHwnd, ID_SET_CLOSE), uiText("0f2bd88ef0acbda9"));
            setText(GetDlgItem(e->settingsHwnd, ID_SET_SAVE), uiText("13e51a210f45ed1b"));
        }
        // A confirmed locale may only relabel an explicitly owned caption.
        // Never deduce a semantic state from arbitrary provider or user text.
        relabelSettingsStatus(e);
        if (e->settingsUpdateStatus && e->settingsUpdateStatusTextID)
            setText(e->settingsUpdateStatus, uiText(e->settingsUpdateStatusTextID));
        static const char* const kSapiIds[] = {
            "d1cca873f1aae596", "149192e3d9fe2d6d", "811230a01ce8b1ff",
            "6c9618a3e4303f49", "15dcd7b9a9d4332c", "2239fe55e0b9fbc0"};
        relabelKnownComboItems(e->settingsSapiVoice, kSapiIds,
                               sizeof(kSapiIds) / sizeof(kSapiIds[0]));
        if (e->settingsLocalEngine) {
            const LRESULT items = SendMessageW(e->settingsLocalEngine, CB_GETCOUNT, 0, 0);
            for (LRESULT i = 0; i < items; ++i) {
                const LRESULT code = SendMessageW(e->settingsLocalEngine, CB_GETITEMDATA, i, 0);
                const wchar_t* label = nullptr;
                if (code == 0) label = uiText(e->localEngineAvailable[0] ? "5da3c52b6f929036" : "4dfeb02e8adf44e6");
                else if (code == 1) label = uiText(e->localEngineAvailable[1] ? "7c05fccb568c6f3f" : "8a219993feda0601");
                else if (code == 2) label = uiText(e->localEngineAvailable[2] ? "b972bd4a909d4db1" : "1719f96d995b80b2");
                else if (code == 3) label = uiText(e->localEngineAvailable[3] ? "r13.local-engine.regional-dual.eligible" : "r13.local-engine.regional-dual.unavailable");
                else if (code == CB_ERR && i == e->unavailableEngineRow) label = uiText("1e0d4d833ff6c63e");
                if (label) replaceComboItemText(e->settingsLocalEngine, i, label, i == e->unavailableEngineRow);
            }
        }
        auto setCue = [](HWND hwnd, const wchar_t* text) {
            if (hwnd) SendMessageW(hwnd, EM_SETCUEBANNER, FALSE,
                                   reinterpret_cast<LPARAM>(text));
        };
        setCue(e->settingsModel, providerLabelUtf8(e->selectedProvider) == "OpenCode (Plano Go)"
            ? uiText("ea5201b4f81c1345") : uiText("c2440898ffba131b"));
        setCue(e->settingsWhisperDir, uiText("316e5870a0ab6e00"));
        updateKeyHint(e);
        syncSelectTriggerText(e);
        // The owner-drawn provider list reads display IDs on paint. Redraw
        // the existing popup only; never reopen it or disturb its selection.
        if (e->selectPopup && IsWindowVisible(e->selectPopup))
            InvalidateRect(e->selectPopup, nullptr, FALSE);
        syncInterfaceCombo(e);
        if (e->settingsHwnd) {
            relayoutSettings(e); // fonts, measured footer, scroll clamp
            ensureSettingsFocusVisible(e);
            InvalidateRect(e->settingsHwnd, nullptr, TRUE);
        }
    }
    if (settingsOnly) return; // opening Settings does not refresh or reposition unrelated windows
    // Tray tooltip re-emit (menus are built on open, so they pick up the
    // new language next time; an already-open menu stays as presented).
    refreshTrayTip(e);
    // Invocation bar: label, cue, accessible names and tooltips.
    if (e->invocationHwnd) {
        setText(e->invocationLabel, uiText("12775c8ae87abadc"));
        setText(e->invocationVoiceBtn, uiText("eb8fac38907c99ec"));
        setText(e->invocationSendBtn, uiText("e1d12d1a29a77b00"));
        if (e->invocationTips) {
            // Edit/footer tips request current language at display time.
            SendMessageW(e->invocationTips,TTM_POP,0,0);
            auto updateTip = [&](HWND control, const wchar_t* text) {
                if (!control) return;
                TOOLINFOW tool{};
                tool.cbSize = sizeof(tool);
                tool.hwnd = e->invocationHwnd;
                tool.uFlags = TTF_IDISHWND | TTF_SUBCLASS;
                tool.uId = reinterpret_cast<UINT_PTR>(control);
                tool.lpszText = const_cast<wchar_t*>(text);
                SendMessageW(e->invocationTips, TTM_UPDATETIPTEXTW, 0,
                             reinterpret_cast<LPARAM>(&tool));
            };
            updateTip(e->invocationVoiceBtn, uiText("eb8fac38907c99ec"));
            updateTip(e->invocationSendBtn, uiText("e79e2c6ff8a14b91"));
        }
        e->invocationFontDpi = 0; // force language-aware font rebuild
        refreshInvocationFonts(e);
        if (e->invocationShown) positionInvocationBar(e->invocationHwnd, activeMonitor(e->invocationHwnd));
        InvalidateRect(e->invocationHwnd, nullptr, TRUE);
    }
    // Pill: a live confirmation keeps its frozen language/geometry until
    // the decision ends; every other state relabels and re-renders now.
    if (e->pillHwnd && e->pillState != 4) {
        const auto* caption = objectiveCaption(e);
        SetWindowTextW(e->pillHwnd, caption ? caption : stateLabel(e->pillState));
        NotifyWinEvent(EVENT_OBJECT_NAMECHANGE, e->pillHwnd, OBJID_WINDOW, CHILDID_SELF);
        if (e->pillVisible.load()) renderPill(e);
    }
    if (e->answerVisible && e->answerHwnd) renderAnswer(e);
    if (e->highlightHwnd && e->hlVisible) {
        SetWindowTextW(e->highlightHwnd, uiText("0e4ba50c5dda6d8c"));
        NotifyWinEvent(EVENT_OBJECT_NAMECHANGE, e->highlightHwnd, OBJID_WINDOW, CHILDID_SELF);
    }
    // Training preview: native chrome only; fictitious content untouched.
    if (e->trainingHwnd) {
        setText(e->trainingHwnd, uiText("5152d693ac90538f"));
        setText(e->trainingLabel, uiText("201cd613a6cb88dc"));
        setText(e->trainingClose, uiText("a561c60a444c3afe"));
        relayoutTrainingPreview(e, true);
    }
    // Microphone dialog: relabel + language font, preserve choice/draft.
    if (e->micWindow) {
        setText(e->micWindow, uiText("b74d951c8960d89e"));
        setText(GetDlgItem(e->micWindow, 1040), uiText("c71c9b6ab6880f6d"));
        setText(GetDlgItem(e->micWindow, 1041), uiText("f0262fc214c18ce6"));
        setText(e->micTest, uiText(e->micMeter ? "50729949a7d2819a" : "06ae64f429c45158"));
        setText(GetDlgItem(e->micWindow, micCloseID), uiText("0c4fd54f77565fa6"));
        static const char* const kMicIds[] = {
            "aac9fcf47b25c7b9", "1d48306add5bd2ac", "041cd0b755372fb7"};
        relabelKnownComboItems(e->micCombo, kMicIds, sizeof(kMicIds) / sizeof(kMicIds[0]));
        if (e->micStatus) {
            const int length = GetWindowTextLengthW(e->micStatus);
            if (length > 0) {
                std::wstring current(static_cast<size_t>(length) + 1, L'\0');
                GetWindowTextW(e->micStatus, current.data(), length + 1);
                current.resize(static_cast<size_t>(length));
                static const char* const kMicStatusIds[] = {
                    "87efd856aaf1fc61", "8164e4bae9ab7627", "d62072f0c55b03ed",
                    "56aab6b85d2939e5", "42c9b7263bff832c", "0e09039ecc717472",
                    "d691bc69e64624ce", "cea2054e65393bf5", "2c9d973a6714ab50",
                    "4ca73ade698b6f57", "4c1433c8e672abe9", "ad8199f9649f78ea",
                    "462444f9fd44af61"};
                for (const char* id : kMicStatusIds) {
                    if (lumiere_interface::matchesAnyLocale(id, current.c_str())) {
                        setText(e->micStatus, uiText(id));
                        break;
                    }
                }
            }
        }
        refreshMicrophoneFont(e);
        layoutMicrophoneWindow(e);
    }
    // PTT draft window: relabel + font, draft text untouched.
    if (e->pttWindow) {
        setText(e->pttWindow, uiText("69858d8e9b001ce3"));
        setText(e->pttButton, uiText("a9f39842bb4bb098"));
        if (e->pttStatus) {
            const int length = GetWindowTextLengthW(e->pttStatus);
            if (length > 0) {
                std::wstring current(static_cast<size_t>(length) + 1, L'\0');
                GetWindowTextW(e->pttStatus, current.data(), length + 1);
                current.resize(static_cast<size_t>(length));
                static const char* const kPttStatusIds[] = {
                    "81488673e5ea7455", "3678075bc4bb3ba3", "c0d30a906bdaa5da",
                    "150e8d3f5935dc97", "1eb4a3a079195454", "b9de254e5b53477c",
                    "c4ade68a26e221de", "1bb4f60323f2877d"};
                for (const char* id : kPttStatusIds) {
                    if (lumiere_interface::matchesAnyLocale(id, current.c_str())) {
                        setText(e->pttStatus, uiText(id));
                        break;
                    }
                }
            }
        }
        refreshPttFont(e);
        layoutPtt(e);
    }
}

// Apply a language Swift has confirmed. UI thread only.
void applyConfirmedInterfaceLanguage(UiEngine* e, int index) {
    const int prior=lumiere_interface::languageIndex(); // accept() already updated interfaceState.confirmed
    if (!e || !lumiere_interface::setLanguageIndex(index)) return;
    if (prior!=index) invalidatePillPresentation(e);
    e->interfaceState.confirmed = index;
    e->interfaceState.confirmedKnown = true;
    syncInterfaceCombo(e);
    refreshInterfaceLanguageControls(e);
}

// Drain the ACK mailbox on the UI thread. The scheduled flag is cleared
// before applying, so a reentrant confirmation during refresh is queued
// afresh instead of being lost or applied recursively.
void deliverInterfaceLanguageAck(UiEngine* e) {
    int index = 0;
    unsigned long long id = 0;
    {
        std::lock_guard<std::mutex> lock(e->interfaceAckMutex);
        e->interfaceAckScheduled = false;
        if (!e->interfaceAckHas) return;
        index = e->interfaceAckIndex;
        id = e->interfaceAckId;
        e->interfaceAckHas = false;
    }
    if (e->stopRequested.load()) return;
    if (id > 0 && !e->interfaceState.pendingActive) {
        // The Settings HWND may have been destroyed and subsequently reused.
        // Reconcile only the authoritative global locale of this live host;
        // never access a control, reuse the old HWND, or resurrect a form.
        if (e->interfaceState.settleDetached(index, id)) {
            // Retire any in-flight gesture purely in memory; no detached HWND is touched.
            if (lumiere_interface::languageIndex()!=index) e->pillGesture.invalidate(GetTickCount());
            (void)lumiere_interface::setLanguageIndex(index);
        }
        return;
    }
    const bool open = e->settingsOpenForLanguage && e->settingsHwnd &&
        e->pendingSettingsHwnd == e->settingsHwnd &&
        e->pendingInterfaceCombo == e->settingsInterfaceLanguage &&
        IsWindowVisible(e->settingsHwnd);
    if (e->interfaceState.accept(index, id, e->settingsGeneration, open)) {
        e->pendingSettingsHwnd = nullptr;
        e->pendingInterfaceCombo = nullptr;
        applyConfirmedInterfaceLanguage(e, index);
    }
    // A stale/future/duplicate ACK never updates this presentation's controls.
}

void populateSapiChoice(UiEngine* e,const std::string& json) {
    HWND combo=e->settingsSapiVoice;
    e->settingsSapiChanged=false;
    e->settingsSapiChoices.clear();
    if(!combo) return;
    SendMessageW(combo,CB_RESETCONTENT,0,0);
    auto add=[&](const std::wstring& label,std::string id,bool local) {
        const LRESULT index=SendMessageW(combo,CB_ADDSTRING,0,reinterpret_cast<LPARAM>(label.c_str()));
        if(index<0 || static_cast<size_t>(index)!=e->settingsSapiChoices.size()) return false;
        e->settingsSapiChoices.push_back({std::move(id),local}); return true;
    };
    auto unavailable=[&]() {
        SendMessageW(combo,CB_RESETCONTENT,0,0); e->settingsSapiChoices.clear();
        add(uiText("d1cca873f1aae596"),{},false);
        SendMessageW(combo,CB_SETCURSEL,0,0); EnableWindow(combo,FALSE);
    };
    if(json.size()>2*1024*1024) { unavailable(); return; }
    std::string stored; size_t pos=topJsonMember(json,"sapiPortugalVoiceID");
    if(!readVoiceJsonString(json,pos,stored,2048)) { unavailable(); return; }
    const size_t remotePos=topJsonMember(json,"sapiPortugalRemoteSelected");
    const bool remote=remotePos!=std::string::npos && json.compare(remotePos,4,"true")==0;
    std::vector<SapiVoiceMetadata> voices;
    const bool known=parseSapiMetadata(json,voices);
    int selected=-1;
    if(remote) {
        if(!add(uiText("2239fe55e0b9fbc0"),{},false)) { unavailable(); return; }
        selected=0;
    }
    const bool complete = jsonGetBool(json,"sapiPortugalInventoryComplete",known);
    const std::wstring automatic = !known || (!complete && voices.empty()) ? uiText("149192e3d9fe2d6d") :
        voices.empty() ? uiText("811230a01ce8b1ff") : uiText("6c9618a3e4303f49");
    const int automaticIndex=static_cast<int>(e->settingsSapiChoices.size());
    if(!add(automatic,{},true)) { unavailable(); return; }
    if(!remote && stored.empty()) selected=automaticIndex;
    bool found=false;
    for(const auto& voice:voices) if(voice.id==stored) { found=true; break; }
    if(!remote && !stored.empty() && !found) {
        selected=static_cast<int>(e->settingsSapiChoices.size());
        if(!add(uiText("15dcd7b9a9d4332c"),std::string(stored),false)) { unavailable(); return; }
    }
    for(const auto& voice:voices) {
        const int index=static_cast<int>(e->settingsSapiChoices.size());
        std::wstring name=wideFromUtf8(voice.name);
        unsigned duplicateCount=0, ordinal=0;
        for(const auto& other:voices) if(other.name==voice.name) {
            ++duplicateCount; if(other.id==voice.id) ordinal=duplicateCount;
        }
        if(duplicateCount>1) name+=L" ("+std::to_wstring(ordinal)+L")";
        if(!add(name,std::string(voice.id),true)) { unavailable(); return; }
        if(!remote && stored==voice.id) selected=index;
    }
    if(selected<0 || SendMessageW(combo,CB_SETCURSEL,selected,0)==CB_ERR) { unavailable(); return; }
    EnableWindow(combo,e->settingsSapiChoices.size()>1);
}

// Item data, rather than a localized label or list position, identifies the engine.
constexpr const char* kLocalEngineIDs[] = {"whisper","parakeet-v3","fluid-speech-pro","regional-dual"};
void populateLocalEngine(UiEngine* e,const std::string& json) {
    e->localEngineEdited=false;
    e->unavailableEngineRow=-1;
    e->localEngineAcceptedRow=CB_ERR;
    // Eligibility is supplied by Swift. Absent, quoted or malformed flags
    // must not advertise this pair of runtimes as selectable.
    const size_t dualPos=topJsonMember(json,"localRegionalDualAvailable");
    const size_t dualEnd=dualPos!=std::string::npos && json.compare(dualPos,4,"true")==0
        ? json.find_first_not_of(" \t\n\r",dualPos+4) : std::string::npos;
    e->localEngineAvailable[3]=dualEnd!=std::string::npos && (json[dualEnd]==',' || json[dualEnd]=='}');
    HWND combo=e->settingsLocalEngine;
    if (!combo) return;
    SendMessageW(combo,CB_RESETCONTENT,0,0);
    EnableWindow(combo,FALSE);
    size_t pos=topJsonMember(json,"localTransducerRuntimeAvailable");
    e->localTransducerRuntime=pos!=std::string::npos && json.compare(pos,4,"true")==0;
    pos=topJsonMember(json,"localSpeechEngine");
    std::string stored;
    if (pos!=std::string::npos && (!readVoiceJsonString(json,pos,stored,40) || stored.empty()))
        stored="unavailable";
    bool identitiesValid=true;
    auto add=[&](const wchar_t* label,int code) -> int {
        if (!identitiesValid) return -1;
        const auto ix=SendMessageW(combo,CB_ADDSTRING,0,reinterpret_cast<LPARAM>(label));
        if (ix<0 || SendMessageW(combo,CB_SETITEMDATA,ix,code)==CB_ERR) {
            identitiesValid=false;
            return -1;
        }
        return static_cast<int>(ix);
    };
    int selected=-1;
    const wchar_t* const labels[]={
        e->localEngineAvailable[0] ? uiText("5da3c52b6f929036") : uiText("4dfeb02e8adf44e6"),
        e->localEngineAvailable[1] ? uiText("7c05fccb568c6f3f") : uiText("8a219993feda0601"),
        e->localEngineAvailable[2] ? uiText("b972bd4a909d4db1") : uiText("1719f96d995b80b2"),
        e->localEngineAvailable[3] ? uiText("r13.local-engine.regional-dual.eligible") : uiText("r13.local-engine.regional-dual.unavailable")};
    for (int i=0;i<(e->localTransducerRuntime ? 3 : 1);++i) {
        int ix=add(labels[i],i);
        if (ix<0) break; // clear the whole partial list through the failure path below
        if ((i==0 && stored.empty()) || stored==kLocalEngineIDs[i]) selected=ix;
    }
    // A truly unknown saved choice remains its own row. Keep that row
    // before a disabled dual choice so keyboard navigation can leave it.
    if (selected<0 && stored!=kLocalEngineIDs[3]) {
        selected=add(uiText("1e0d4d833ff6c63e"),-1);
        if (identitiesValid) e->unavailableEngineRow=selected;
    }
    // A build without these runtimes retains its old option set. A saved
    // dual choice, or positive dual eligibility, remains independently visible.
    if (e->localTransducerRuntime || e->localEngineAvailable[3] || stored==kLocalEngineIDs[3]) {
        const int ix=add(labels[3],3);
        if (stored==kLocalEngineIDs[3]) selected=ix;
    }
    if (!identitiesValid) {
        // Remain disabled. Merely opening/refreshing must not silently save
        // the default data of a partially populated row as a new engine.
        SendMessageW(combo,CB_RESETCONTENT,0,0);
        return;
    }
    if (SendMessageW(combo,CB_SETCURSEL,selected,0)!=CB_ERR) e->localEngineAcceptedRow=selected;
    EnableWindow(combo,SendMessageW(combo,CB_GETCOUNT,0,0)>1);
}

// General Save and Test omit interfaceLanguage entirely. Only the dedicated
// physical-selection gesture sends it, with its request ID.
std::string settingsFormJSON(UiEngine* e, bool includeMicrophone=false) {
    auto checkedOf = [&](HWND hwnd) -> bool {
        if (!hwnd || !e) return false;
        auto it = e->controls.find(hwnd);
        return it != e->controls.end() && it->second.on;
    };
    LRESULT language = e->settingsSpeechLanguage ? SendMessageW(e->settingsSpeechLanguage, CB_GETCURSEL, 0, 0) : CB_ERR;
    if (language < 0 || language >= kSpeechChoiceCount) language = 0;
    std::string json = "{";
    json += "\"sessionProviderPolicy\":\"" + std::string(e->localOnly ? "localOnly" : "configured") + "\",";
    if (!e->goModelsLoadedID.empty()) json += "\"catalogRequestID\":\""+e->goModelsLoadedID+"\",";
    json += "\"speechLanguage\":\"" + std::string(kSpeechChoices[language].wire) + "\",";
    // Merely opening/saving settings must not change a saved local or remote voice.
    if (e->localOnly && e->localEngineEdited && e->settingsLocalEngine) {
        const auto ix=SendMessageW(e->settingsLocalEngine,CB_GETCURSEL,0,0);
        const auto code=ix==CB_ERR ? CB_ERR : SendMessageW(e->settingsLocalEngine,CB_GETITEMDATA,ix,0);
        if (ix!=e->unavailableEngineRow && code>=0 &&
            (code<(e->localTransducerRuntime ? 3 : 1) || (code==3 && e->localEngineAvailable[3])))
            json += "\"localSpeechEngine\":\"" + std::string(kLocalEngineIDs[code]) + "\",";
    }
    if (includeMicrophone && e->micEdited)
        json += "\"microphoneEndpointID\":\"" + jsonEscape(e->micDraftID) + "\",";
    if (e->settingsSapiChanged && e->settingsSapiVoice) {
        const auto choice=SendMessageW(e->settingsSapiVoice,CB_GETCURSEL,0,0);
        if(choice>=0 && static_cast<size_t>(choice)<e->settingsSapiChoices.size() && e->settingsSapiChoices[choice].local)
            json += "\"sapiPortugalVoiceID\":\"" + jsonEscape(e->settingsSapiChoices[choice].id) + "\",";
    }
    json += "\"providerType\":\"" + jsonEscape(providerLabelUtf8(e->selectedProvider)) + "\",";
    json += "\"baseURL\":\"" + jsonEscape(editTextUtf8(e->settingsBaseURL)) + "\",";
    json += "\"model\":\"" + jsonEscape(editTextUtf8(e->settingsModel)) + "\",";
    json += "\"apiKey\":\"" + jsonEscape(editTextUtf8(e->settingsApiKey)) + "\",";
    bool localModel = isLocalPreset(e->selectedProvider);
    json += "\"shareForDecision\":" + std::string(!localModel && checkedOf(e->settingsShareDecision) ? "true" : "false") + ",";
    const bool imageConsent=visionEligible(e) && checkedOf(e->settingsVision);
    json += "\"supportsVision\":" + std::string(localModel && imageConsent ? "true" : "false") + ",";
    json += "\"allowRemoteVision\":" + std::string(remoteVisionEligible(e) && imageConsent ? "true" : "false") + ",";
    json += "\"sttEnabled\":" + std::string(checkedOf(e->settingsSttEnabled) ? "true" : "false") + ",";
    json += "\"sttModel\":\"" + jsonEscape(editTextUtf8(e->settingsSttModel)) + "\",";
    json += "\"personalWords\":\"" + jsonEscape(editTextUtf8(e->settingsPersonalWords)) + "\",";
    json += "\"azureSpeechEnabled\":" + std::string(!e->localOnly && checkedOf(e->settingsAzureEnabled) ? "true" : "false") + ",";
    json += "\"azureSpeechRegion\":\"" + jsonEscape(editTextUtf8(e->settingsAzureRegion)) + "\",";
    json += "\"azureSpeechKey\":\"" + jsonEscape(editTextUtf8(e->settingsAzureKey)) + "\",";
    LRESULT azureIdx = e->settingsAzureVoice ? SendMessageW(e->settingsAzureVoice, CB_GETCURSEL, 0, 0) : 0;
    if (azureIdx < 0 || azureIdx >= kAzureVoiceOptionCount) azureIdx = 0;
    json += "\"azureSpeechVoice\":\"" + std::string(kAzureVoiceOptions[azureIdx].id) + "\",";
    json += "\"azureSpeechSttEnabled\":" + std::string(!e->localOnly && checkedOf(e->settingsAzureSttEnabled) ? "true" : "false") + ",";
    // Whisper profile/folder are unsupported preferences in this build and
    // are deliberately omitted so saving preserves any stored values.
    // Reply output is an immediate, dedicated gesture, not a full-Save setting.
    json += "\"useBrowserHistory\":" + std::string(checkedOf(e->settingsBrowserHistory) ? "true" : "false") + ",";
    json += "\"lowersSound\":" + std::string(checkedOf(e->settingsLowersSound) ? "true" : "false");
    json += "}";
    return json;
}

void populateSettingsForm(UiEngine* e, const std::string& json) {
    closeMicrophoneWindow(e);
    e->micDraftID.clear(); e->micEdited=false;
    auto micMember=topJsonMember(json,"microphoneEndpointID");
    if (micMember!=std::string::npos && !readVoiceJsonString(json,micMember,e->micDraftID,2048))
        e->micDraftID.clear();
    e->openCodeDrafts = {};
    invalidateGoModels(e);
    setEditTextUtf8(e->settingsBaseURL, jsonGetString(json, "baseURL", ""));
    setEditTextUtf8(e->settingsModel, jsonGetString(json, "model", ""));
    setEditTextUtf8(e->settingsSttModel, jsonGetString(json, "sttModel", ""));
    setEditTextUtf8(e->settingsPersonalWords, jsonGetString(json, "personalWords", ""));
    setEditTextUtf8(e->settingsAzureRegion, jsonGetString(json, "azureSpeechRegion", "francecentral"));
    setEditTextUtf8(e->settingsAzureKey, "");
    if (e->settingsAzureKey) {
        bool hasAzureKey = jsonGetBool(json, "azureSpeechHasKey", false);
        const wchar_t* cue = hasAzureKey ? uiText("d70509198aa03eac") : uiText("62273029700ba6ef");
        SendMessageW(e->settingsAzureKey, EM_SETCUEBANNER, FALSE, reinterpret_cast<LPARAM>(cue));
    }
    if (e->settingsAzureVoice) {
        int vIdx = azureVoiceIndexForId(jsonGetString(json, "azureSpeechVoice", "pt-PT-RaquelNeural"));
        SendMessageW(e->settingsAzureVoice, CB_SETCURSEL, vIdx, 0);
    }
    e->localEngineAvailable[0] = jsonGetBool(json,"localWhisperAvailable",false);
    e->localEngineAvailable[1] = jsonGetBool(json,"localParakeetAvailable",false);
    e->localEngineAvailable[2] = jsonGetBool(json,"localFluidAvailable",false);
    populateLocalEngine(e,json);
    setEditTextUtf8(e->settingsWhisperDir, jsonGetString(json, "whisperModelDirectory", ""));
    if (e->settingsWhisperModel) {
        int wIdx = whisperModelIndexForId(jsonGetString(json, "whisperModelProfile", "ggml-base.bin"));
        SendMessageW(e->settingsWhisperModel, CB_SETCURSEL, wIdx, 0);
    }
    if (e->settingsUpdateStatus) {
        const auto status = jsonGetString(json, "updateChannelStatus", "");
        const auto kind = jsonGetString(json, "updateChannelStatusKind", "");
        // Only the producer can identify its semantic state. Future or legacy
        // text without this known identity stays opaque across a locale change.
        e->settingsUpdateStatusTextID = kind == "signedChannelNotConfigured" ? "150b04aa14a4ee29"
            : status.empty() ? "cb373ec2d16012c4" : nullptr;
        SetWindowTextW(e->settingsUpdateStatus, e->settingsUpdateStatusTextID
            ? uiText(e->settingsUpdateStatusTextID) : wideFromUtf8(status).c_str());
    }
    e->settingsHardwareText = jsonGetString(json, "hardwareSummary", "");
    const auto permissionSnapshot=jsonGetString(json, "permissionsSummary", "");
    const bool permissionLayoutChanged=e->settingsPermissionsText!=permissionSnapshot;
    e->settingsPermissionsText=permissionSnapshot;
    // API key: the field is always cleared on open; a cue banner tells the
    // user an existing key is preserved when the field is left empty.
    bool hasKey = jsonGetBool(json, "hasApiKey", false);
    setEditTextUtf8(e->settingsApiKey, "");
    e->savedKeyProvider = -1;
    e->savedKeyURL.clear();
    e->localOnly = jsonGetString(json, "sessionProviderPolicy", "localOnly") != "configured";
    if (e->settingsPolicyCombo) SendMessageW(e->settingsPolicyCombo, CB_SETCURSEL, e->localOnly ? 0 : 1, 0);
    int idx = providerIndexForLabel(jsonGetString(json, "providerType", "none"));
    e->selectedProvider = (idx >= 0 && idx < visibleProviderCount(e)) ? idx : 0;
    if (hasKey && idx == e->selectedProvider && idx > 0) {
        e->savedKeyProvider = idx;
        e->savedKeyURL = editTextUtf8(e->settingsBaseURL);
    }
    syncSelectTriggerText(e);
    if (e->settingsSpeechLanguage) {
        int language = speechChoiceIndex(jsonGetString(json, "speechLanguage", "portuguesePortugal"));
        SendMessageW(e->settingsSpeechLanguage, CB_SETCURSEL, language, 0);
    }
    // Snapshots still contain interfaceLanguage, but a snapshot never
    // writes confirmed state and never overrides a pending request or a
    // later ACK. Bootstrap (ID 0) / ACK is the only confirmed-language
    // source; absence or an invalid snapshot value preserves confirmed.
    syncInterfaceCombo(e);
    populateSapiChoice(e,json);
    auto setSwitch = [&](HWND hwnd, bool on) {
        if (hwnd && e) {
            e->controls[hwnd].on = on;
            invalidateControl(e, hwnd);
        }
    };
    setSwitch(e->settingsShareDecision, jsonGetBool(json,"shareForDecision",false));
    setSwitch(e->settingsVision, jsonGetBool(json,isLocalPreset(e->selectedProvider) ? "supportsVision" : "allowRemoteVision",false));
    setSwitch(e->settingsSttEnabled, jsonGetBool(json, "sttEnabled", false));
    setSwitch(e->settingsAzureEnabled, jsonGetBool(json, "azureSpeechEnabled", false));
    setSwitch(e->settingsAzureSttEnabled, jsonGetBool(json, "azureSpeechSttEnabled", false));
    setSwitch(e->settingsSilent, e->replyModeRevision ? e->replyTextOnly : jsonGetBool(json, "silentMode", false));
    refreshReplyModeControl(e);
    setSwitch(e->settingsBrowserHistory, jsonGetBool(json, "useBrowserHistory", false));
    setSwitch(e->settingsLowersSound, jsonGetBool(json, "lowersSound", true));
    // Rebuild on every presentation: never show an old "saved" result for an
    // unreadable file or infer corruption from a sharing violation.
    if (jsonGetString(json, "configurationReadState", "") == "unavailable") {
        const bool currentPermitsRemote = jsonGetString(json, "currentSessionProviderPolicy", "") == "configured";
        e->settingsStatusCaption=LumiereSettingsCaption::native(currentPermitsRemote
            ? "config-unreadable-local-next" : "config-unreadable-new-local");
        relabelSettingsStatus(e);
        e->settingsStatusOk = 0;
    } else {
        e->settingsStatusCaption={};
        e->settingsStatusText.clear();
        e->settingsStatusOk = -1;
    }
    updateProviderFields(e);
    if (e->settingsHwnd) {
        if (permissionLayoutChanged) relayoutSettings(e);
        InvalidateRect(e->settingsHwnd, nullptr, FALSE);
    }
}

// ---------------------------------------------------------------------------
// Settings layout + painting
// ---------------------------------------------------------------------------

void freeSettingsFonts(UiEngine* e) {
    for (HFONT* f : {&e->setFontTitle, &e->setFontHeading, &e->setFontLabel,
                     &e->setFontBody, &e->setFontSmall, &e->setFontMono, &e->setFontEdit}) {
        if (*f) { DeleteObject(*f); *f = nullptr; }
    }
}

void computeSettingsLayout(UiEngine* e, HWND hwnd) {
    UiEngine::SettingsLayout& L = e->settingsLayout;
    const RECT work = monitorWorkArea(activeMonitor(hwnd));
    DWORD style = static_cast<DWORD>(GetWindowLongPtrW(hwnd, GWL_STYLE));
    DWORD exStyle = static_cast<DWORD>(GetWindowLongPtrW(hwnd, GWL_EXSTYLE));
    RECT chrome{0, 0, 0, 0};
    AdjustWindowRectEx(&chrome, style, FALSE, exStyle);
    const int chromeW = chrome.right - chrome.left;
    const int availW = static_cast<int>(work.right - work.left) - chromeW;
    const int minW = min(S(hwnd, 320), max(240, availW));
    int W = min(S(hwnd, 580), max(minW, availW));
    int padX = S(hwnd, 20);
    int contentW = W - padX * 2;
    L.clientW = W;

    auto px = [&](int v) { return S(hwnd, v); };

    // Compact header: 14px top pad + ~42px title/subtitle block + 8px gap.
    int y = px(14) + px(42) + px(8);

    // Frame metrics.
    int framePad = px(4);
    int headerH = px(26);
    int panelPadX = px(14);
    int panelPadY = px(10);
    int labelH = px(15);
    int fieldGap = px(4);
    int ctrlH = px(32);
    int rowGap = px(8);
    int colGap = px(12);
    int innerW = contentW - framePad * 2 - panelPadX * 2;
    int contentRight = padX + contentW;
    int frameGap = px(6);

    // ---- Frame 1: Provedor de IA (2x2 grid + shared-key decision toggle) ----
    int panelTop1 = y + headerH + framePad;
    L.frame1.left = padX; L.frame1.top = y; L.frame1.right = contentRight;
    L.panel1.left = padX + framePad; L.panel1.top = panelTop1; L.panel1.right = contentRight - framePad;
    int fieldBlock = labelH + fieldGap + ctrlH; // 51
    int shareRowH = px(48); // consent title + two-line detail, switch 42x26
    int statusSlotH = px(24);
    int panel1ContentH = fieldBlock * 2 + rowGap * 3 + shareRowH + statusSlotH;
    int panel1H = panelPadY * 2 + panel1ContentH;
    L.panel1.bottom = panelTop1 + panel1H;
    L.frame1.bottom = L.panel1.bottom + framePad;

    int cy = panelTop1 + panelPadY;
    int fx = L.panel1.left + panelPadX;
    int colW1 = (innerW - colGap) * 44 / 100;
    int colW2 = innerW - colGap - colW1;
    int colX2 = fx + colW1 + colGap;
    auto placeField = [&](RECT& lbl, RECT& ctrl, int lx, int ly, int cw) {
        lbl = {lx, ly, lx + cw, ly + labelH};
        ctrl = {lx, ly + labelH + fieldGap, lx + cw, ly + labelH + fieldGap + ctrlH};
    };
    // Row 1: Provedor (select) | Base URL.
    placeField(L.lblProvider, L.selProvider, fx, cy, colW1);
    placeField(L.lblBaseURL, L.boxBaseURL, colX2, cy, colW2);
    cy += fieldBlock + rowGap;
    // Row 2: Modelo | API Key.
    placeField(L.lblModel, L.boxModel, fx, cy, colW1);
    placeField(L.lblApiKey, L.boxApiKey, colX2, cy, colW2);
    cy += fieldBlock + rowGap;
    // Row 3: Shared-key decision toggle (QuebraGalho / OpenCode).
    // Distinct visual and accessible controls. The vision choice has the wider
    // column; a shared key only supplies credentials for model decisions.
    const int right=L.panel1.right-panelPadX;
    const int shareEnd=fx+px(182);
    const int ySwitch=cy+(shareRowH-px(26))/2;
    L.rowShareDecision={fx,cy,shareEnd,cy+shareRowH};
    L.swShareDecision={shareEnd-px(42),ySwitch,shareEnd,ySwitch+px(26)};
    L.rowVision={shareEnd+px(14),cy,right,cy+shareRowH};
    L.swVision={right-px(42),ySwitch,right,ySwitch+px(26)};
    cy += shareRowH + rowGap;
    // Inline status alert slot at the bottom of the panel.
    L.statusSlot = {fx, cy, L.panel1.right - panelPadX, cy + statusSlotH};

    y = L.frame1.bottom + frameGap;

    // ---- Frame 2: Voz e comportamento ----
    int rowH1 = px(38);
    int rowH2 = px(36);
    int sepH = px(8);
    int panel2ContentH = rowH1 + px(6) + rowH2 + px(6) + rowH1 + px(6) + rowH2 + px(6) + rowH1 + sepH + rowH2 + px(6) + rowH2 + px(6) + rowH2;
    int panel2H = panelPadY * 2 + panel2ContentH;
    int panelTop2 = y + headerH + framePad;
    L.frame2.left = padX; L.frame2.top = y; L.frame2.right = contentRight;
    L.frame2.bottom = y + headerH + panel2H + framePad * 2;
    L.panel2.left = padX + framePad; L.panel2.top = panelTop2; L.panel2.right = contentRight - framePad;
    L.panel2.bottom = panelTop2 + panel2H;
    const int sapiLabelX=L.frame2.left+px(170), sapiListX=L.frame2.left+px(334);
    L.sapiVoiceLabel={sapiLabelX,L.frame2.top+px(5),sapiListX,L.frame2.top+headerH};
    L.sapiVoiceList={sapiListX,L.frame2.top+px(2),L.frame2.right-px(9),L.frame2.top+px(180)};

    int p2x = L.panel2.left + panelPadX;
    int p2w = L.panel2.right - L.panel2.left - panelPadX * 2;
    cy = panelTop2 + panelPadY;
    L.rowStt = {p2x, cy, p2x + p2w, cy + rowH1};
    // Right cluster in row 1: [Modelo STT input 150x28] + 12px gap + [switch].
    L.swStt = {L.panel2.right - panelPadX - px(38), cy + (rowH1 - px(22)) / 2,
               L.panel2.right - panelPadX, cy + (rowH1 - px(22)) / 2 + px(22)};
    int sttInputW = px(150), sttInputH = px(28);
    int sttInputRight = L.swStt.left - px(12);
    L.boxSttModel = {sttInputRight - sttInputW, cy + (rowH1 - sttInputH) / 2,
                     sttInputRight, cy + (rowH1 - sttInputH) / 2 + sttInputH};
    L.lblSttModel = {};
    cy += rowH1 + px(6);
    // Row 2: Palavras que você usa (comma-separated input on the right).
    L.rowPersonalWords = {p2x, cy, p2x + p2w, cy + rowH2};
    int wordsInputW = px(230), wordsInputH = px(28);
    L.boxPersonalWords = {L.panel2.right - panelPadX - wordsInputW, cy + (rowH2 - wordsInputH) / 2,
                          L.panel2.right - panelPadX, cy + (rowH2 - wordsInputH) / 2 + wordsInputH};
    cy += rowH2 + px(6);
    // Row 3: Azure AI Speech Neural TTS (opt-in Free F0).
    L.rowAzure = {p2x, cy, p2x + p2w, cy + rowH1};
    L.swAzure = {L.panel2.right - panelPadX - px(38), cy + (rowH1 - px(22)) / 2,
                 L.panel2.right - panelPadX, cy + (rowH1 - px(22)) / 2 + px(22)};
    int azInputH = px(28);
    int azInputTop = cy + (rowH1 - azInputH) / 2;
    int azVoiceW = px(132), azKeyW = px(124), azRegW = px(94), azGap = px(6);
    int azVoiceRight = L.swAzure.left - px(8);
    L.listAzureVoice = {azVoiceRight - azVoiceW, azInputTop, azVoiceRight, azInputTop + px(180)};
    int azKeyRight = L.listAzureVoice.left - azGap;
    L.boxAzureKey = {azKeyRight - azKeyW, azInputTop, azKeyRight, azInputTop + azInputH};
    int azRegRight = L.boxAzureKey.left - azGap;
    L.boxAzureRegion = {azRegRight - azRegW, azInputTop, azRegRight, azInputTop + azInputH};
    cy += rowH1 + px(6);
    // Row 4: Azure AI Speech STT (opt-in, reuses Azure region + F0 key).
    L.rowAzureStt = {p2x, cy, p2x + p2w, cy + rowH2};
    L.swAzureStt = {L.panel2.right - panelPadX - px(38), cy + (rowH2 - px(22)) / 2,
                    L.panel2.right - panelPadX, cy + (rowH2 - px(22)) / 2 + px(22)};
    cy += rowH2 + px(6);
    // Row 5: Whisper Local (Offline) model profile + local folder path.
    L.rowWhisperLocal = {p2x, cy, p2x + p2w, cy + rowH1};
    int whInputH = px(28);
    int whInputTop = cy + (rowH1 - whInputH) / 2;
    int whDirW = px(156), whModelW = px(152), whGap = px(6);
    int whDirRight = L.panel2.right - panelPadX;
    L.boxWhisperDir = {whDirRight - whDirW, whInputTop, whDirRight, whInputTop + whInputH};
    int whModelRight = L.boxWhisperDir.left - whGap;
    L.listWhisperModel = {whModelRight - whModelW, whInputTop, whModelRight, whInputTop + px(140)};
    cy += rowH1 + sepH;
    // Two half-width rows side by side, then a full one: with one row each the window would not fit 1080p at 150%.
    auto placeSwitch = [&](RECT& row, RECT& sw, int left, int right) {
        row = {left, cy, right, cy + rowH2};
        sw = {right - px(38), cy + (rowH2 - px(22)) / 2, right, cy + (rowH2 - px(22)) / 2 + px(22)};
    };
    int half = (p2w - px(24)) / 2;
    placeSwitch(L.rowSilent, L.swSilent, p2x, p2x + half);
    placeSwitch(L.rowLowersSound, L.swLowersSound, p2x + p2w - half, p2x + p2w);
    cy += rowH2 + px(6);
    placeSwitch(L.rowBrowserHistory, L.swBrowserHistory, p2x, p2x + half);
    const int speechLeft = p2x + p2w - half;
    const int speechLabelW = min(half - px(120),
        measureUiTextWidth(hwnd, uiText("d6b277540813915f"), 13, FW_NORMAL) + px(10));
    const int listLeft = speechLeft + max(px(56), speechLabelW);
    L.speechLanguageLabel = {speechLeft, cy + px(6), listLeft, cy + rowH2};
    // COMBOBOX height includes its open list; the closed field keeps its native height.
    L.speechLanguageList = {listLeft, cy + px(2), p2x + p2w, cy + px(150)};
    cy += rowH2 + px(6);
    L.replySizeLabel={p2x,cy+px(6),p2x+p2w-px(180),cy+rowH2};
    L.replySizeList={p2x+p2w-px(170),cy+px(2),p2x+p2w,cy+px(180)};

    y = L.frame2.bottom + frameGap;

    // ---- Frame 3: Sistema (compact FramePanel, painted) ----
    // Permission statuses use their full localized caption and the existing
    // badge style. Measure against the real panel width, not a fixed px box.
    // Cache the resulting rectangles so paint and selector positions agree.
    L.permissionBadges.clear();
    const auto permissions=lumiere_permissions_ui::parseSummary(e->settingsPermissionsText);
    for (std::size_t i=0;i<permissions.size();++i) if (permissions[i].present) {
        std::wstring label(uiText(lumiere_permissions_ui::kNameIds[i]));
        label+=L" \u2014 ";
        label+=lumiere_permissions_ui::statusLabel(permissions[i].status,
            lumiere_interface::languageIndex());
        L.permissionBadges.push_back({std::move(label),permissions[i].status,{}});
    }
    const int badgeWidth=max(1,contentRight-padX-px(32));
    std::array<lumiere_permissions_ui::Size,lumiere_permissions_ui::kKeys.size()> sizes{};
    // A conservative wrapped measurement on failure; normally use the exact
    // same GDI+ font and wrapping flags as in drawBadge.
    for (std::size_t i=0;i<L.permissionBadges.size();++i) sizes[i]={badgeWidth,px(64)};
    HDC badgeDC=GetDC(hwnd);
    if (badgeDC) {
        {
            Graphics badgeGraphics(badgeDC);
            auto badgeFont=fontFromHfont(e->setFontSmall);
            if (badgeFont) for (std::size_t i=0;i<L.permissionBadges.size();++i) {
                const auto& label=L.permissionBadges[i].label;
                const SizeF full=measureText(badgeGraphics,label,*badgeFont,10000.0f);
                const int width=min(badgeWidth,max(px(26),static_cast<int>(std::ceil(full.Width))+px(26)));
                const SizeF wrapped=measureText(badgeGraphics,label,*badgeFont,
                    static_cast<REAL>(max(1,width-px(26))));
                sizes[i]={width,max(px(22),static_cast<int>(std::ceil(wrapped.Height))+px(8))};
            }
        }
        ReleaseDC(hwnd,badgeDC);
    }
    const auto badgeFlow=lumiere_permissions_ui::layout(sizes,L.permissionBadges.size(),
        badgeWidth,px(8),px(6));
    for (std::size_t i=0;i<L.permissionBadges.size();++i) {
        const auto box=badgeFlow.boxes[i];
        const int bx=padX+px(16)+box.x,by=y+px(38)+box.y;
        L.permissionBadges[i].frame={bx,by,bx+box.w,by+box.h};
    }
    const int panel3H=max(px(222),px(130)+px(38)+badgeFlow.height+px(8));
    L.frame3.left = padX; L.frame3.top = y; L.frame3.right = contentRight; L.frame3.bottom = y + panel3H;
    L.panel3 = L.frame3;
    L.themeLabel = {L.panel3.left + px(16), L.panel3.bottom - px(130),
                    L.panel3.right - px(252), L.panel3.bottom - px(102)};
    L.themeList = {L.panel3.right - px(236), L.panel3.bottom - px(132),
                   L.panel3.right - px(16), L.panel3.bottom - px(132) + px(220)};
    L.interfaceLanguageLabel = {L.panel3.left + px(16), L.panel3.bottom - px(94),
                                L.panel3.right - px(252), L.panel3.bottom - px(66)};
    L.interfaceLanguageList = {L.panel3.right - px(236), L.panel3.bottom - px(96),
                               L.panel3.right - px(16), L.panel3.bottom - px(96) + px(190)};
    L.interfaceLanguagePending = {L.panel3.left + px(16), L.panel3.bottom - px(62),
                                  L.panel3.right - px(16), L.panel3.bottom - px(40)};

    y = L.frame3.bottom + frameGap;

    // ---- Footer ----
    L.footerTop = y;
    int footerH = px(8) + px(34) + px(8);
    L.clientH = L.footerTop + footerH;
    int btnY = L.footerTop + px(8);
    int btnH = px(34);
    int btnGap = px(8);
    // Footer buttons measured with the drawing face; never truncated.
    auto measured = [&](const char* id, int minimum) {
        return max(px(minimum),
                   measureUiTextWidth(hwnd, uiText(id), 13, FW_NORMAL) + px(28));
    };
    const int saveW = measured("13e51a210f45ed1b", 88);
    const int closeW = measured("0f2bd88ef0acbda9", 76);
    const int testW = measured("ed4ad93f9e21bfef", 132);
    const int goW = max(measured("603db5ed5c71e007", 124),
                        measured("464433a5be8133c3", 124));
    L.btnSave = {W - padX - saveW, btnY, W - padX, btnY + btnH};
    L.btnClose = {L.btnSave.left - btnGap - closeW, btnY, L.btnSave.left - btnGap, btnY + btnH};
    L.btnTest = {padX, btnY, padX + testW, btnY + btnH};
    L.btnGo = {L.btnTest.right + btnGap, btnY, L.btnTest.right + btnGap + goW, btnY + btnH};
}

void relayoutSettings(UiEngine* e) {
    if (!e->settingsHwnd) return;
    HWND hwnd = e->settingsHwnd;
    freeSettingsFonts(e);
    e->setFontTitle = makeFont(hwnd, 20, FW_SEMIBOLD);
    e->setFontHeading = makeFont(hwnd, 13, FW_SEMIBOLD);
    e->setFontLabel = makeFont(hwnd, 13, FW_MEDIUM);
    e->setFontBody = makeFont(hwnd, 13, FW_NORMAL);
    e->setFontSmall = makeFont(hwnd, 11, FW_NORMAL);
    e->setFontMono = makeFont(hwnd, 11, FW_NORMAL, L"Cascadia Mono");
    e->setFontEdit = makeFont(hwnd, 13, FW_NORMAL);

    // Re-apply fonts: children keep the HFONT handle, so it must stay valid
    // across DPI changes (old handles were just deleted above).
    HWND fontChildren[] = {
        e->settingsProvider, e->settingsBaseURL, e->settingsModel, e->settingsApiKey,
        e->settingsShareDecision,e->settingsVision, e->settingsSttModel, e->settingsPersonalWords,
        e->settingsAzureEnabled, e->settingsAzureRegion, e->settingsAzureKey, e->settingsAzureVoice,
        e->settingsAzureSttEnabled, e->settingsWhisperModel, e->settingsWhisperDir,
        e->settingsLocalEngineLabel, e->settingsLocalEngine,
        e->settingsPolicyLabel, e->settingsPolicyCombo, e->settingsSpeechLabel, e->settingsSpeechLanguage,
        e->settingsInterfaceLabel, e->settingsInterfaceLanguage, e->settingsInterfacePending,
        e->settingsThemeLabel, e->settingsTheme, e->settingsReplySizeLabel, e->settingsReplySize,
        e->settingsSapiVoiceLabel,e->settingsSapiVoice,e->settingsSttEnabled, e->settingsSilent,
        e->settingsBrowserHistory, e->settingsLowersSound, e->settingsUpdateStatus,
        e->settingsGoModelsButton, GetDlgItem(hwnd, ID_SET_TEST), GetDlgItem(hwnd, ID_SET_CLOSE), GetDlgItem(hwnd, ID_SET_SAVE),
    };
    for (HWND c : fontChildren) {
        if (c) SendMessageW(c, WM_SETFONT, reinterpret_cast<WPARAM>(e->setFontEdit), TRUE);
    }

    computeSettingsLayout(e, hwnd);
    UiEngine::SettingsLayout& L = e->settingsLayout;

    // Clamp the viewport to the work area and scroll the content; the
    // footer stays fixed. At 150/200% the 580-DIP-wide content is taller
    // than many work areas, so shrinking text is never the answer.
    DWORD style = static_cast<DWORD>(GetWindowLongPtrW(hwnd, GWL_STYLE));
    DWORD exStyle = static_cast<DWORD>(GetWindowLongPtrW(hwnd, GWL_EXSTYLE));
    RECT frame{0, 0, L.clientW, L.clientH};
    AdjustWindowRectEx(&frame, style, FALSE, exStyle);
    const int chromeW = (frame.right - frame.left) - L.clientW;
    const int chromeH = (frame.bottom - frame.top) - L.clientH;
    const RECT work = monitorWorkArea(activeMonitor(hwnd));
    const int viewportW = min(L.clientW, max(S(hwnd, 320),
        static_cast<int>(work.right - work.left) - chromeW));
    const int viewportH = min(L.clientH, max(S(hwnd, 320),
        static_cast<int>(work.bottom - work.top) - chromeH));
    e->settingsViewportH = viewportH;
    const int footerH = L.clientH - L.footerTop;
    const int maxScroll = max(0, L.footerTop - (viewportH - footerH));
    e->settingsScrollY = min(max(0, e->settingsScrollY), maxScroll);
    SetWindowPos(hwnd, nullptr, 0, 0, viewportW + chromeW, viewportH + chromeH,
                 SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
    SCROLLINFO scroll{};
    scroll.cbSize = sizeof(scroll);
    scroll.fMask = SIF_RANGE | SIF_PAGE | SIF_POS;
    scroll.nMin = 0;
    scroll.nMax = maxScroll + (viewportH - footerH);
    scroll.nPage = static_cast<UINT>(max(1, viewportH - footerH));
    scroll.nPos = e->settingsScrollY;
    SetScrollInfo(hwnd, SB_VERT, &scroll, TRUE);
    ShowScrollBar(hwnd, SB_VERT, maxScroll > 0);

    // Position child controls in viewport coordinates (content - scroll).
    auto move = [&](HWND c, const RECT& rc) {
        if (c) SetWindowPos(c, nullptr, rc.left, rc.top - e->settingsScrollY,
                            rc.right - rc.left, rc.bottom - rc.top,
                            SWP_NOZORDER | SWP_NOACTIVATE);
    };
    move(e->settingsProvider, L.selProvider);
    move(e->settingsPolicyLabel, RECT{L.clientW - S(hwnd, 273), S(hwnd, 21), L.clientW - S(hwnd, 219), S(hwnd, 43)});
    move(e->settingsPolicyCombo, RECT{L.clientW - S(hwnd, 214), S(hwnd, 17), L.clientW - S(hwnd, 23), S(hwnd, 123)});
    move(e->micOpen,RECT{L.panel3.right-S(hwnd,123),L.panel3.top+S(hwnd,7),
        L.panel3.right-S(hwnd,10),L.panel3.top+S(hwnd,31)});
    move(e->settingsUpdateStatus, RECT{L.panel3.left+S(hwnd,16), L.panel3.bottom-S(hwnd,28),
        L.panel3.right-S(hwnd,16), L.panel3.bottom-S(hwnd,6)});
    move(e->settingsSpeechLabel, L.speechLanguageLabel);
    move(e->settingsSpeechLanguage, L.speechLanguageList);
    move(e->settingsThemeLabel, L.themeLabel);
    move(e->settingsTheme, L.themeList);
    move(e->settingsReplySizeLabel,L.replySizeLabel);
    move(e->settingsReplySize,L.replySizeList);
    move(e->settingsInterfaceLabel, L.interfaceLanguageLabel);
    move(e->settingsInterfaceLanguage, L.interfaceLanguageList);
    move(e->settingsInterfacePending, L.interfaceLanguagePending);
    move(e->settingsSapiVoiceLabel,L.sapiVoiceLabel);
    move(e->settingsSapiVoice,L.sapiVoiceList);
    if(e->settingsSapiVoice) SendMessageW(e->settingsSapiVoice,CB_SETDROPPEDWIDTH,S(hwnd,360),0);
    move(e->settingsAzureVoice, L.listAzureVoice);
    if (e->settingsAzureVoice) SendMessageW(e->settingsAzureVoice, CB_SETDROPPEDWIDTH, S(hwnd, 220), 0);
    // Preserve a readable label while allowing the longer paired model name.
    const int localEngineLeft=min(L.boxSttModel.left,
        max(L.rowStt.left+S(hwnd,180),L.swStt.right-S(hwnd,330)));
    move(e->settingsLocalEngineLabel,{L.rowStt.left,L.rowStt.top+S(hwnd,2),localEngineLeft-S(hwnd,4),L.rowStt.bottom});
    move(e->settingsLocalEngine,{localEngineLeft,L.boxSttModel.top,L.swStt.right,L.boxSttModel.top+S(hwnd,130)});
    if (e->settingsLocalEngine) SendMessageW(e->settingsLocalEngine,CB_SETDROPPEDWIDTH,S(hwnd,400),0);
    move(e->settingsWhisperModel, L.listWhisperModel);
    if (e->settingsWhisperModel) SendMessageW(e->settingsWhisperModel, CB_SETDROPPEDWIDTH, S(hwnd, 240), 0);
    for (auto& box : e->inputBoxes) {
        if (box.parent == hwnd) {
            box.box = (box.edit == e->settingsBaseURL) ? L.boxBaseURL
                     : (box.edit == e->settingsModel) ? L.boxModel
                     : (box.edit == e->settingsApiKey) ? L.boxApiKey
                     : (box.edit == e->settingsSttModel) ? L.boxSttModel
                     : (box.edit == e->settingsPersonalWords) ? L.boxPersonalWords
                     : (box.edit == e->settingsAzureRegion) ? L.boxAzureRegion
                     : (box.edit == e->settingsAzureKey) ? L.boxAzureKey
                     : (box.edit == e->settingsWhisperDir) ? L.boxWhisperDir : box.box;
            positionInputEdit(e, box);
        }
    }
    move(e->settingsShareDecision, L.swShareDecision);
    move(e->settingsVision,L.swVision);
    move(e->settingsSttEnabled, L.swStt);
    move(e->settingsAzureEnabled, L.swAzure);
    move(e->settingsAzureSttEnabled, L.swAzureStt);
    move(e->settingsSilent, L.swSilent);
    move(e->settingsBrowserHistory, L.swBrowserHistory);
    move(e->settingsLowersSound, L.swLowersSound);
    // Fixed footer: always visible at the viewport bottom.
    const int footerShift = (viewportH - footerH) - L.footerTop;
    auto moveFixed = [&](HWND c, const RECT& rc) {
        if (c) SetWindowPos(c, nullptr, rc.left, rc.top + footerShift,
                            rc.right - rc.left, rc.bottom - rc.top,
                            SWP_NOZORDER | SWP_NOACTIVATE);
    };
    moveFixed(GetDlgItem(hwnd, ID_SET_TEST), L.btnTest);
    moveFixed(e->settingsGoModelsButton, L.btnGo);
    moveFixed(GetDlgItem(hwnd, ID_SET_CLOSE), L.btnClose);
    moveFixed(GetDlgItem(hwnd, ID_SET_SAVE), L.btnSave);
    InvalidateRect(hwnd, nullptr, TRUE);
}

void setSettingsScroll(UiEngine* e, int scrollY) {
    if (!e || !e->settingsHwnd) return;
    const int footerH = e->settingsLayout.clientH - e->settingsLayout.footerTop;
    const int maxScroll = max(0, e->settingsLayout.footerTop -
        (e->settingsViewportH - footerH));
    const int clamped = min(max(0, scrollY), maxScroll);
    if (clamped == e->settingsScrollY) return;
    e->settingsScrollY = clamped;
    relayoutSettings(e);
}
void ensureSettingsFocusVisible(UiEngine* e) {
    if (!e || !e->settingsHwnd || !IsWindowVisible(e->settingsHwnd)) return;
    HWND focus = GetFocus();
    if (!focus || (focus != e->settingsHwnd && !IsChild(e->settingsHwnd, focus))) return;
    RECT child{}, parent{};
    if (!GetWindowRect(focus, &child) || !GetWindowRect(e->settingsHwnd, &parent)) return;
    const int footerH = e->settingsLayout.clientH - e->settingsLayout.footerTop;
    const int viewTop = parent.top;
    const int viewBottom = parent.top + e->settingsViewportH - footerH;
    if (child.top < viewTop)
        setSettingsScroll(e, e->settingsScrollY - (viewTop - child.top) - S(e->settingsHwnd, 8));
    else if (child.bottom > viewBottom && child.bottom - child.top < viewBottom - viewTop)
        setSettingsScroll(e, e->settingsScrollY + (child.bottom - viewBottom) + S(e->settingsHwnd, 8));
}

// Draws a frame + inner panel chrome; returns nothing (rects precomputed).
void drawSettingsChrome(UiEngine* e, HWND hwnd, Graphics& g) {
    UiEngine::SettingsLayout& L = e->settingsLayout;
    auto px = [&](float v) { return v * static_cast<float>(dpiForWindow(hwnd)) / 96.0f; };

    // GDI+ fonts derived from the HFONTs.
    std::unique_ptr<Font> fTitle = fontFromHfont(e->setFontTitle);
    std::unique_ptr<Font> fHeading = fontFromHfont(e->setFontHeading);
    std::unique_ptr<Font> fLabel = fontFromHfont(e->setFontLabel);
    std::unique_ptr<Font> fBody = fontFromHfont(e->setFontBody);
    std::unique_ptr<Font> fSmall = fontFromHfont(e->setFontSmall);

    const auto& theme = activeTheme(e);
    auto themeBrush=[&](lumiere_themes::Rgb c,int systemColor=COLOR_WINDOWTEXT) {
        const COLORREF rgb=e->contrastPill ? GetSysColor(systemColor) : static_cast<COLORREF>(c.colorRef());
        return SolidBrush(colorFromRgb(rgb));
    };
    SolidBrush bgBrush = themeBrush(theme.background,COLOR_WINDOW);
    g.FillRectangle(&bgBrush, 0, 0, L.clientW, e->settingsViewportH);
    // Content is painted in content coordinates, scrolled into the
    // viewport; the footer band is painted afterwards, untranslated.
    g.TranslateTransform(0.0f, -static_cast<REAL>(e->settingsScrollY));
    if (e->allowGlass) {
        const RectF header(0.0f,0.0f,static_cast<REAL>(L.clientW),px(60));
        const BYTE sheen=e->glassDensity==GlassDensity::dense ? 14 : 28;
        LinearGradientBrush reflection(header, Color(sheen,255,255,255),Color(0,255,255,255),LinearGradientModeForwardDiagonal);
        g.FillRectangle(&reflection,header);
    }
    if (!fTitle || !fHeading || !fLabel || !fBody || !fSmall) return;

    SolidBrush fgBrush = themeBrush(theme.foreground);
    SolidBrush secondaryBrush = themeBrush(theme.secondary);
    SolidBrush mutedBrush = themeBrush(theme.secondary);
    SolidBrush subtleBrush = themeBrush(theme.secondary);

    StringFormat leftFmt;
    leftFmt.SetLineAlignment(StringAlignmentCenter);

    // ---- Header ----
    const wchar_t* titleText = e->settingsOnboarding ? uiText("f638ae7a303adf5a") : uiText("ec9211f98c5f4388");
    const wchar_t* subText = e->localOnly
        ? uiText("e38021416fcc3439")
        : uiText("b9d67232f6391a96");
    drawLumiereStar(g, px(35), px(31), px(12), e->contrastPill);
    StringFormat clipFmt;
    clipFmt.SetLineAlignment(StringAlignmentCenter);
    clipFmt.SetFormatFlags(StringFormatFlagsNoWrap);
    clipFmt.SetTrimming(StringTrimmingEllipsisCharacter);
    g.DrawString(titleText, -1, fTitle.get(),
                 RectF(px(57), px(12), px(215), px(30)), &clipFmt, &fgBrush);
    g.DrawString(subText, -1, fBody.get(),
                 RectF(px(24), px(42), static_cast<REAL>(L.clientW) - px(48), px(20)),
                 &clipFmt, &mutedBrush);

    auto drawFrame = [&](const RECT& frame, const RECT& panel, const wchar_t* heading, const wchar_t* hint) {
        REAL fr = px(14);
        RectF frRc(static_cast<REAL>(frame.left), static_cast<REAL>(frame.top),
                   static_cast<REAL>(frame.right - frame.left), static_cast<REAL>(frame.bottom - frame.top));
        GraphicsPath fp;
        roundRectPath(fp, frRc, fr);
        SolidBrush fb = themeBrush(theme.background,COLOR_WINDOW);
        g.FillPath(&fb, &fp);
        Pen fpen(coss::kFrameBorder, 1.0f);
        g.DrawPath(&fpen, &fp);
        // Inner panel.
        RectF pn(static_cast<REAL>(panel.left), static_cast<REAL>(panel.top),
                 static_cast<REAL>(panel.right - panel.left), static_cast<REAL>(panel.bottom - panel.top));
        GraphicsPath pp;
        roundRectPath(pp, pn, px(11));
        SolidBrush pb = themeBrush(theme.surface,COLOR_WINDOW);
        g.FillPath(&pb, &pp);
        Pen ppen(coss::kPanelBorder, 1.0f);
        g.DrawPath(&ppen, &pp);
        REAL headingRight = static_cast<REAL>(frame.left + px(16));
        if (heading) {
            SolidBrush hb = themeBrush(theme.secondary);
            const SizeF hs = measureText(g, heading, *fHeading, px(320));
            headingRight += hs.Width + px(12);
            g.DrawString(heading, -1, fHeading.get(),
                         RectF(static_cast<REAL>(frame.left + px(16)),
                               static_cast<REAL>(frame.top + px(4)), px(320), px(26)),
                         &clipFmt, &hb);
        }
        if (hint && *hint) {
            StringFormat rf;
            rf.SetAlignment(StringAlignmentFar);
            rf.SetLineAlignment(StringAlignmentCenter);
            rf.SetFormatFlags(StringFormatFlagsNoWrap);
            rf.SetTrimming(StringTrimmingEllipsisCharacter);
            SolidBrush hb2 = themeBrush(theme.secondary);
            RectF hr(headingRight, static_cast<REAL>(frame.top + px(4)),
                     static_cast<REAL>(frame.right - px(16)) - headingRight, px(26));
            if (hr.Width > px(40)) g.DrawString(hint, -1, fSmall.get(), hr, &rf, &hb2);
        }
    };

    drawFrame(L.frame1, L.panel1, uiText("a0c63ce30179f933"), uiText("e560a5b18025fbad"));
    drawFrame(L.frame2, L.panel2, uiText("a01e085d5ec85b1b"), nullptr);

    // ---- Frame 3: Sistema (compact panel) ----
    {
        RectF pn(static_cast<REAL>(L.panel3.left), static_cast<REAL>(L.panel3.top),
                 static_cast<REAL>(L.panel3.right - L.panel3.left), static_cast<REAL>(L.panel3.bottom - L.panel3.top));
        GraphicsPath pp;
        roundRectPath(pp, pn, px(11));
        SolidBrush pb = themeBrush(theme.surface,COLOR_WINDOW);
        g.FillPath(&pb, &pp);
        Pen ppen(coss::kPanelBorder, 1.0f);
        g.DrawPath(&ppen, &pp);

        int ix = L.panel3.left + px(16);
        int iy = L.panel3.top + px(12);
        // Hardware line: measured label, value starts after it.
        const SizeF hwLabel = measureText(g, uiText("7975300f01bc46f8"), *fSmall, px(220));
        g.DrawString(uiText("7975300f01bc46f8"), -1, fSmall.get(),
                     RectF(static_cast<REAL>(ix), static_cast<REAL>(iy - px(2)),
                           hwLabel.Width + px(4), px(20)), &clipFmt, &subtleBrush);
        std::wstring hw = wideFromUtf8(e->settingsHardwareText);
        REAL hwX = static_cast<REAL>(ix) + hwLabel.Width + px(10);
        REAL availW = static_cast<REAL>(L.panel3.right - px(130)) - hwX;
        StringFormat hwFmt;
        hwFmt.SetTrimming(StringTrimmingEllipsisCharacter);
        hwFmt.SetLineAlignment(StringAlignmentCenter);
        g.DrawString(hw.c_str(), -1, fBody.get(),
                     RectF(hwX, static_cast<REAL>(iy - px(1)), availW, px(18)), &hwFmt,
                     &secondaryBrush);

        // A permission state must be readable without discriminating dots.
        // No permission is read, granted or inferred by this presentation.
        for (const auto& badge : L.permissionBadges) {
            const auto colors=lumiere_permissions_ui::colors(theme,badge.status);
            COLORREF dot=static_cast<COLORREF>(colors.dot.colorRef());
            Color fill=colorFromRgb(static_cast<COLORREF>(colors.fill.colorRef()));
            Color border=colorFromRgb(static_cast<COLORREF>(colors.border.colorRef()));
            Color txt=colorFromRgb(static_cast<COLORREF>(colors.text.colorRef()));
            if (e->contrastPill) {
                dot=GetSysColor(COLOR_WINDOWTEXT);
                fill=colorFromRgb(GetSysColor(COLOR_WINDOW));
                border=txt=colorFromRgb(dot);
            }
            const auto& r=badge.frame;
            drawBadge(g,RectF(static_cast<REAL>(r.left),static_cast<REAL>(r.top),
                static_cast<REAL>(r.right-r.left),static_cast<REAL>(r.bottom-r.top)),
                badge.label,*fSmall,dot,fill,border,txt,px(22));
        }
    }

    // ---- Field labels (inside panels) ----
    auto drawFieldLabel = [&](const RECT& rc, const wchar_t* text) {
        StringFormat lf;
        lf.SetLineAlignment(StringAlignmentCenter);
        lf.SetFormatFlags(StringFormatFlagsNoWrap);
        lf.SetTrimming(StringTrimmingEllipsisCharacter);
        SolidBrush lb = themeBrush(theme.secondary);
        g.DrawString(text, -1, fLabel.get(),
                     RectF(static_cast<REAL>(rc.left), static_cast<REAL>(rc.top),
                           static_cast<REAL>(rc.right - rc.left), static_cast<REAL>(rc.bottom - rc.top)), &lf, &lb);
    };
    drawFieldLabel(L.lblProvider, uiText("c1fd02f3909e4c60"));
    drawFieldLabel(L.lblBaseURL, uiText("df09995be50c34ea"));
    drawFieldLabel(L.lblModel, uiText("a5ab3212dad17406"));
    drawFieldLabel(L.lblApiKey, hasKeyForSelectedProvider(e) ? uiText("c3dc27d3e7609a11") : uiText("4c7af7a36a523645"));
    const bool visionLocal=isLocalPreset(e->selectedProvider);
    const bool shareAvailable=e->settingsShareDecision && IsWindowVisible(e->settingsShareDecision);
    auto labelConsent=[&](const RECT& row,const RECT& toggle,const wchar_t* title,const wchar_t* detail) {
        // Consent priority: title one line, detail wraps to two lines
        // instead of ellipsizing; the 42x26 switch never shrinks.
        StringFormat titleFmt; titleFmt.SetFormatFlags(StringFormatFlagsNoWrap);
        titleFmt.SetTrimming(StringTrimmingEllipsisCharacter);
        StringFormat detailFmt; detailFmt.SetTrimming(StringTrimmingEllipsisCharacter);
        const REAL width=static_cast<REAL>(toggle.left-row.left)-px(6);
        RectF titleRect(static_cast<REAL>(row.left),static_cast<REAL>(row.top),width,px(18));
        RectF detailRect(titleRect.X,titleRect.Y+px(17),width,px(30));
        g.DrawString(title,-1,fLabel.get(),titleRect,&titleFmt,&fgBrush);
        g.DrawString(detail,-1,fSmall.get(),detailRect,&detailFmt,&secondaryBrush);
    };
    if (shareAvailable) {
        labelConsent(L.rowShareDecision,L.swShareDecision,uiText("ff819bf9b5abae8f"),uiText("447e2d6d9e4e8587"));
    }
    RECT visionRow=L.rowVision;
    if (!shareAvailable) visionRow.left=L.rowShareDecision.left;
    labelConsent(visionRow,L.swVision,
        visionLocal ? uiText("3a190e67f68e3ceb") : uiText("32df84b1f34ba518"),
        visionLocal ? uiText("778589603be20c53") :
            remoteVisionEligible(e) ? uiText("fc01e0b2bf47988d") : uiText("4239e069fc47d397"));

    // Frame 2 rows: title + description left, switch right (switch is a child).
    auto drawRowLabel = [&](const RECT& row, const wchar_t* title, const wchar_t* desc,
                            int maxWidthDip = 0) {
        // Bounded rects: ellipsis instead of overlap with switches/inputs.
        const REAL width = maxWidthDip > 0 ? px(static_cast<float>(maxWidthDip))
            : static_cast<REAL>(row.right - row.left) - px(48);
        g.DrawString(title, -1, fLabel.get(),
                     RectF(static_cast<REAL>(row.left), static_cast<REAL>(row.top + px(1)),
                           width, px(18)), &clipFmt, &fgBrush);
        g.DrawString(desc, -1, fSmall.get(),
                     RectF(static_cast<REAL>(row.left), static_cast<REAL>(row.top + px(18)),
                           width, px(16)), &clipFmt, &mutedBrush);
    };
    auto switchOn = [&](HWND control) {
        auto it = e->controls.find(control);
        return control && it != e->controls.end() && it->second.on;
    };
    const bool azureTtsOn = !e->localOnly && switchOn(e->settingsAzureEnabled);
    const bool azureSttOn = !e->localOnly && switchOn(e->settingsAzureSttEnabled);
    const LRESULT dictationEngine = selectedLocalEngine(e);
    const bool dictationAvailable = dictationEngine >= 0 && dictationEngine < 4 &&
                                    e->localEngineAvailable[dictationEngine];
    const wchar_t* dictationHint = e->localOnly
        ? (dictationEngine < 0
               ? uiText("2a1451c143e29b40")
               : dictationEngine == 3
                     ? uiText(dictationAvailable ? "r13.local-engine.regional-dual.description" : "r13.local-engine.regional-dual.description-unavailable")
               : !dictationAvailable
                     ? uiText("b8bb23f6fc1cb325")
                     : dictationEngine == 0
                           ? uiText("abc14b518ace7a70")
                           : uiText("6d20430a36b1a415"))
        : azureSttOn ? uiText("43ea476b3254fb38")
        : isLocalPreset(e->selectedProvider) ? uiText("5eb75b58398af5d4")
        : e->settingsSttEnabled && IsWindowEnabled(e->settingsSttEnabled) ? uiText("90e79c78e5e8650f")
        : uiText("8df3745fe6965f85");
    if (!e->localOnly) drawRowLabel(L.rowStt,uiText("b193f943d4243eff"),dictationHint,330);
    drawRowLabel(L.rowPersonalWords, uiText("0fe0847ecc1f26c0"), uiText("53cc3fe2e1e70da0"),330);
    drawRowLabel(L.rowAzure, uiText("f0ee50c5b2c7d70c"),
                 e->localOnly ? uiText("1332724b38cf9750")
                 : azureTtsOn ? uiText("ce2d54f3e547ce0c")
                              : uiText("2aefd6e77fbaf212"),330);
    drawRowLabel(L.rowAzureStt, uiText("9ae9f702e21ba55a"),
                 e->localOnly ? uiText("1332724b38cf9750")
                 : azureSttOn ? uiText("f8ca0c5439a334c9")
                              : uiText("361f8fac4a172ccb"),330);
    const auto localEngine=selectedLocalEngine(e);
    const bool localEngineAvailable = localEngine>=0 && localEngine<4 &&
                                      e->localEngineAvailable[localEngine];
    const wchar_t* localEngineHint =
        !e->localOnly ? uiText("a25ce54385fabf05") :
        localEngine<0 ? uiText("2a1451c143e29b40") :
        localEngine==3 ? uiText(localEngineAvailable ? "r13.local-engine.regional-dual.description" : "r13.local-engine.regional-dual.description-unavailable") :
        !localEngineAvailable ? uiText("b8bb23f6fc1cb325") :
        localEngine==0 ? uiText("abc14b518ace7a70") :
                         uiText("6d20430a36b1a415");
    drawRowLabel(L.rowWhisperLocal,uiText("2fd8a2eccff01b32"),localEngineHint,localEngine==3 ? 0 : 330);
    drawRowLabel(L.rowSilent, uiText("r11.reply.text"), uiText("r11.reply.switchhelp"));
    drawRowLabel(L.rowLowersSound, uiText("68e10ebfe296695a"), uiText("458298844d28acf9"));
    drawRowLabel(L.rowBrowserHistory, uiText("61337d31f02e25bd"),
                 uiText("96e388b8a2f15ca3"));

    // Separators inside frame 2 panel.
    {
        Pen sepPen(Color(255, GetRValue(coss::kSeparator), GetGValue(coss::kSeparator), GetBValue(coss::kSeparator)), 1.0f);
        int sep1Y = (L.rowWhisperLocal.bottom + L.rowSilent.top) / 2;
        g.DrawLine(&sepPen, static_cast<REAL>(L.panel2.left + px(16)), static_cast<REAL>(sep1Y) + 0.5f,
                   static_cast<REAL>(L.panel2.right - px(16)), static_cast<REAL>(sep1Y) + 0.5f);
    }

    // ---- coss::Input containers ----
    paintInputBoxes(e, hwnd, g);

    // ---- Status alert inside frame 1 ----
    if (!e->settingsStatusText.empty() && e->settingsStatusOk >= 0) {
        const bool ok=e->settingsStatusOk==1, pending=e->settingsStatusOk==2;
        RectF ar(static_cast<REAL>(L.statusSlot.left), static_cast<REAL>(L.statusSlot.top),
                 static_cast<REAL>(L.statusSlot.right - L.statusSlot.left),
                 static_cast<REAL>(L.statusSlot.bottom - L.statusSlot.top));
        GraphicsPath ap;
        roundRectPath(ap, ar, px(8));
        Color fill = pending ? Color(24,181,181,192) : ok ? Color(30,16,185,129) : Color(30,239,68,68);
        Color bord = pending ? Color(62,181,181,192) : ok ? Color(72,16,185,129) : Color(78,239,68,68);
        SolidBrush fb(fill);
        g.FillPath(&fb, &ap);
        Pen bp(bord, 1.0f);
        g.DrawPath(&bp, &ap);
        COLORREF dot = pending ? coss::kMutedFg : ok ? coss::kSuccessDot : coss::kDestructiveDot;
        COLORREF txt = e->contrastPill ? GetSysColor(COLOR_WINDOWTEXT) : static_cast<COLORREF>(theme.foreground.colorRef());
        REAL d = px(8);
        SolidBrush db(Color(255, GetRValue(dot), GetGValue(dot), GetBValue(dot)));
        g.FillEllipse(&db, ar.X + px(12), ar.Y + (ar.Height - d) / 2, d, d);
        SolidBrush tb(Color(255, GetRValue(txt), GetGValue(txt), GetBValue(txt)));
        StringFormat af;
        af.SetLineAlignment(StringAlignmentCenter);
        af.SetTrimming(StringTrimmingEllipsisCharacter);
        RectF tr(ar.X + px(28), ar.Y, ar.Width - px(36), ar.Height);
        g.DrawString(wideFromUtf8(e->settingsStatusText).c_str(), -1, fSmall.get(), tr, &af, &tb);
    }

    // ---- Fixed footer band ----
    g.ResetTransform();
    const int footerH = L.clientH - L.footerTop;
    const int footerY = e->settingsViewportH - footerH;
    g.FillRectangle(&bgBrush, 0, footerY, L.clientW, footerH);
    Pen footPen(Color(255, GetRValue(coss::kSeparator), GetGValue(coss::kSeparator), GetBValue(coss::kSeparator)), 1.0f);
    g.DrawLine(&footPen, 0.0f, static_cast<REAL>(footerY) + 0.5f,
               static_cast<REAL>(L.clientW), static_cast<REAL>(footerY) + 0.5f);
}

bool parseGoModelIDs(const std::string& json,std::vector<std::string>& result) {
    if (json.size()>128*1024) return false;
    size_t i=0;
    if (!takeJsonChar(json,i,'[')) return false;
    skipJsonSpace(json,i);
    std::vector<std::string> parsed;
    if (i<json.size() && json[i]!=']') {
        for (;;) {
            std::string id;
            if (parsed.size()>=256 || !readVoiceJsonString(json,i,id,256) || id.empty()) return false;
            for (const unsigned char c:id)
                if (!((c>='a'&&c<='z')||(c>='A'&&c<='Z')||(c>='0'&&c<='9')||
                      c=='-'||c=='_'||c=='.'||c==':'||c=='/')) return false;
            bool duplicate=false; for (const auto& seen:parsed) if (seen==id) { duplicate=true; break; }
            if (!duplicate) parsed.push_back(std::move(id));
            skipJsonSpace(json,i);
            if (i>=json.size() || json[i]!=',') break;
            ++i;
        }
    }
    if (!takeJsonChar(json,i,']')) return false;
    skipJsonSpace(json,i);
    if (i!=json.size()) return false;
    result=std::move(parsed); return true;
}

void goModelAction(UiEngine* e) {
    if (!e || !e->settingsHwnd || !e->settingsGoModelsButton || !IsWindowVisible(e->settingsHwnd) ||
        e->localOnly || providerLabelUtf8(e->selectedProvider)!="OpenCode (Plano Go)" ||
        !e->goModelsPending.empty()) return;
    if (!e->goModels.empty()) {
        // Use the system menu for keyboard and assistive-technology navigation.
        // Never pop it up asynchronously while the user is typing elsewhere.
        const auto snapshot=e->goModels;
        const auto cycle=e->goModelsCycle;
        HMENU list=CreatePopupMenu();
        if (!list) return;
        bool ok=true;
        const std::string current=editTextUtf8(e->settingsModel);
        for (size_t i=0;ok && i<snapshot.size();++i) {
            const std::wstring name=wideFromUtf8(snapshot[i]);
            ok=AppendMenuW(list,MF_STRING|(current==snapshot[i]?MF_CHECKED:0),i+1,name.c_str())!=FALSE;
        }
        constexpr UINT refreshID=1000;
        ok=ok && AppendMenuW(list,MF_SEPARATOR,0,nullptr) && AppendMenuW(list,MF_STRING,refreshID,uiText("b3af2e2f2f3c9fa7"));
        RECT anchor{};
        const UINT choice=ok && GetWindowRect(e->settingsGoModelsButton,&anchor) ?
            TrackPopupMenuEx(list,TPM_LEFTALIGN|TPM_BOTTOMALIGN|TPM_NONOTIFY|TPM_RETURNCMD,
                             anchor.left,anchor.top,e->settingsHwnd,nullptr) : 0;
        DestroyMenu(list);
        if (!choice || cycle!=e->goModelsCycle || e->goModels!=snapshot || !IsWindowVisible(e->settingsHwnd)) return;
        if (choice<=snapshot.size()) {
            setEditTextUtf8(e->settingsModel,snapshot[choice-1]);
            SetFocus(e->settingsModel);
            return;
        }
        if (choice!=refreshID) return;
        invalidateGoModels(e);
    }
    if (++e->goModelsCycle==0) ++e->goModelsCycle;
    e->goModelsPending=std::to_string(e->goModelsCycle);
    std::string request="{\"catalogRequestID\":\""+e->goModelsPending+
        "\",\"sessionProviderPolicy\":\"configured\",\"providerType\":\"OpenCode (Plano Go)\",\"baseURL\":\""+
        jsonEscape(editTextUtf8(e->settingsBaseURL))+"\",\"apiKey\":\""+jsonEscape(editTextUtf8(e->settingsApiKey))+"\"}";
    SetWindowTextW(e->settingsGoModelsButton,uiText("bd6c5064e0e18fa9"));
    EnableWindow(e->settingsGoModelsButton,FALSE);
    e->settingsStatusCaption=LumiereSettingsCaption::native("3b0a96266ffca1b3");
    relabelSettingsStatus(e);
    e->settingsStatusOk=2;
    InvalidateRect(e->settingsHwnd,&e->settingsLayout.statusSlot,FALSE);
    fireAction(e,14,request.c_str());
}

void destroySelectPopupIfOpen(UiEngine* e) {
    closeSelectPopup(e);
}

// Start a new full-Save presentation without leaving the preceding green result
// visible as its result. Called only for a valid current Settings HWND.
void clearSaveStatus(UiEngine* e) {
    e->settingsStatusCaption={};
    e->settingsStatusText.clear();
    e->settingsStatusOk=-1;
    InvalidateRect(e->settingsHwnd,&e->settingsLayout.statusSlot,FALSE);
}

// Shared by button/keyboard/title close and native session revocation.
void cancelSettingsPresentation(UiEngine* e) {
    e->saveReceipt.cancel();
    e->connectionReceipt.cancel();
    e->settingsPresentation.cancel();
    e->settingsRequestOrigin = nullptr;
    e->settingsRequestThread = e->settingsRequestProcess = 0;
}

LRESULT CALLBACK settingsProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    UiEngine* e = reinterpret_cast<UiEngine*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (msg == WM_COMMAND && e) {
        int id = LOWORD(wParam);
        // Any actual draft edit/new control gesture supersedes an outstanding
        // connection-test receipt. Does not change the test's transport authority.
        if (id!=ID_SET_TEST && (HIWORD(wParam)==EN_CHANGE || HIWORD(wParam)==CBN_SELCHANGE ||
                                HIWORD(wParam)==BN_CLICKED))
            e->connectionReceipt.cancel();
        // A later draft/control owns the shared status slot. Locale ACK refreshes
        // text without emitting a new save or granting a data write.
        if (id!=ID_SET_SAVE && (HIWORD(wParam)==EN_CHANGE || HIWORD(wParam)==CBN_SELCHANGE ||
                                HIWORD(wParam)==BN_CLICKED))
            e->saveReceipt.cancel();
        if ((id == ID_SET_APIKEY || id == ID_SET_BASEURL) && HIWORD(wParam) == EN_CHANGE) {
            invalidateGoModels(e);
            resetVisionConsent(e);
            if (id == ID_SET_BASEURL) updateKeyHint(e);
        }
        if (id==ID_SET_MIC_OPEN && HIWORD(wParam)==BN_CLICKED && reinterpret_cast<HWND>(lParam)==e->micOpen) {
            openMicrophoneWindow(e); return 0;
        }
        if (id==ID_SET_MODEL && HIWORD(wParam)==EN_CHANGE) resetVisionConsent(e);
        if (id==ID_SET_VISION && HIWORD(wParam)==BN_CLICKED &&
            reinterpret_cast<HWND>(lParam)==e->settingsVision && IsWindowEnabled(e->settingsVision) && visionEligible(e)) {
            e->controls[e->settingsVision].on=!e->controls[e->settingsVision].on;
            refreshVisionControl(e);
            return 0;
        }
        if (id==ID_SET_LOCAL_ENGINE && HIWORD(wParam)==CBN_SELCHANGE && e->localOnly &&
            reinterpret_cast<HWND>(lParam)==e->settingsLocalEngine && IsWindowEnabled(e->settingsLocalEngine)) {
            // A standard combo cannot disable an individual item. The
            // unavailable pair is informative only; restore the last accepted
            // row without authorizing any selection or saving a fallback.
            if (selectedLocalEngine(e)==3 && !e->localEngineAvailable[3]) {
                SendMessageW(e->settingsLocalEngine,CB_SETCURSEL,e->localEngineAcceptedRow,0);
                return 0;
            }
            e->localEngineAcceptedRow=SendMessageW(e->settingsLocalEngine,CB_GETCURSEL,0,0);
            e->localEngineEdited=true;
            refreshWhisperControls(e);
            InvalidateRect(hwnd,nullptr,TRUE);
            return 0;
        }
        if (id == ID_SET_SILENT && HIWORD(wParam)==BN_CLICKED && hwnd==e->settingsHwnd &&
            e->sessionAvailable && e->replyModeRevision && IsWindowVisible(hwnd) &&
            reinterpret_cast<HWND>(lParam)==e->settingsSilent && IsWindowEnabled(e->settingsSilent) &&
            GetParent(e->settingsSilent)==hwnd) {
            fireAction(e,44,e->replyTextOnly ? "voice" : "text"); // output only; no form Save
            return 0;
        }
        if (id == ID_SET_SAPI_VOICE && HIWORD(wParam) == CBN_SELCHANGE &&
            reinterpret_cast<HWND>(lParam) == e->settingsSapiVoice) {
            e->settingsSapiChanged=true;
            return 0;
        }
        if(id==ID_SET_REPLY_SIZE&&HIWORD(wParam)==CBN_SELCHANGE&&hwnd==e->settingsHwnd&&
           reinterpret_cast<HWND>(lParam)==e->settingsReplySize&&IsWindowEnabled(e->settingsReplySize)&&GetParent(e->settingsReplySize)==hwnd){
            auto row=SendMessageW(e->settingsReplySize,CB_GETCURSEL,0,0);
            if(!IsWindowVisible(hwnd)||IsIconic(hwnd)||!IsWindowVisible(e->settingsReplySize)||!e->sessionAvailable||
               e->stopRequested.load()||e->queuedConfirmations.load()||e->reviewHwnd||e->pillState==4||row<0||row>=5||
               !setPreferredReplySize(e,lumiere_reply_reading::sizeFromRow(static_cast<int>(row))))
                SendMessageW(e->settingsReplySize,CB_SETCURSEL,lumiere_reply_reading::rowFromSize(e->preferredAnswerTextSize),0);
            return 0;
        }
        if (id == ID_SET_UI_THEME && HIWORD(wParam) == CBN_SELCHANGE &&
            hwnd == e->settingsHwnd && reinterpret_cast<HWND>(lParam) == e->settingsTheme &&
            IsWindowEnabled(e->settingsTheme) && GetParent(e->settingsTheme) == hwnd) {
            const LRESULT sel = SendMessageW(e->settingsTheme, CB_GETCURSEL, 0, 0);
            // Reject stale/invalid notifications before any write, just like tray appearance changes.
            if (!IsWindowVisible(hwnd) || IsIconic(hwnd) || !IsWindowVisible(e->settingsTheme) ||
                e->stopRequested.load() || e->pillState!=0 || e->queuedConfirmations.load() || e->reviewHwnd ||
                sel==CB_ERR || sel<0 || sel>=lumiere_themes::kThemeCount) {
                SendMessageW(e->settingsTheme,CB_SETCURSEL,static_cast<WPARAM>(e->uiTheme),0);
                return 0;
            }
            const auto chosen = lumiere_themes::themeFromIndex(static_cast<long long>(sel));
            if (writeUiTheme(chosen)) {
                if (e->barTheme!=BarTheme::interfaceTheme && writeBarTheme(BarTheme::interfaceTheme))
                    e->barTheme=BarTheme::interfaceTheme;
                e->uiTheme = chosen;  // applies without restart
                applySettingsOpacity(e);
                RedrawWindow(hwnd,nullptr,nullptr,RDW_INVALIDATE|RDW_ERASE|RDW_ALLCHILDREN);
                if (e->pillHwnd && e->pillVisible.load()) renderPill(e);
                if (e->answerVisible) renderAnswer(e);
                if (e->invocationHwnd) applyInvocationAppearance(e);
            } else {
                SendMessageW(e->settingsTheme, CB_SETCURSEL, static_cast<WPARAM>(e->uiTheme), 0);
            }
            return 0;
        }
        if (id == ID_SET_INTERFACE_LANGUAGE && HIWORD(wParam) == CBN_SELCHANGE &&
            hwnd == e->settingsHwnd && IsWindowVisible(hwnd) &&
            reinterpret_cast<HWND>(lParam) == e->settingsInterfaceLanguage &&
            IsWindowEnabled(e->settingsInterfaceLanguage) &&
            GetParent(e->settingsInterfaceLanguage) == hwnd) {
            const LRESULT selected = SendMessageW(e->settingsInterfaceLanguage,
                                                  CB_GETCURSEL, 0, 0);
            // Immediately return the visual selection to the confirmed
            // language. The combo stays enabled while pending; arrow-key
            // navigation may therefore emit successive selections, each
            // minting a fresh ID, and only the latest can be ACKed.
            syncInterfaceCombo(e);
            if (selected >= 0 && selected < lumiere_interface::kLanguageCount &&
                e->settingsOpenForLanguage && e->sessionAvailable &&
                !e->micMeter && !e->pttJob &&
                (e->pillState == 0 || e->pillState == 6 || e->pillState == 7) &&
                !e->stopRequested.load() && e->callback) {
                unsigned long long requestId = 0;
                const auto minted = e->interfaceState.mint(
                    static_cast<int>(selected), e->settingsGeneration, requestId);
                if (minted == lumiere_interface_language::State::Mint::issued) {
                    e->pendingSettingsHwnd = hwnd;
                    e->pendingInterfaceCombo = e->settingsInterfaceLanguage;
                    syncInterfaceCombo(e); // pending label, confirmed visual
                    // Dedicated gesture only: exactly two fields, ID as a
                    // canonical positive decimal string. Pending is set
                    // before fireAction; nothing is applied before ACK.
                    const std::string json =
                        "{\"interfaceLanguage\":\"" +
                        std::string(lumiere_interface::kLanguageWires[selected]) +
                        "\",\"interfaceLanguageRequestID\":\"" +
                        std::to_string(requestId) + "\"}";
                        // Only this scoped handler may emit the sealed, two-field
                        // locale payload without the full-Save cancellation fence.
                        // A real Save still takes fireAction(10) unchanged. Swift's
                        // source/admission and persistence guards are still authoritative.
                        e->callback(10, json.c_str(), e->callbackContext);
                }
                // noOp (reselected confirmed, nothing pending), invalid and
                // overflow all fail closed with no action emitted.
            }
            return 0;
        }
        if (HIWORD(wParam) == CBN_CLOSEUP && e->comboRelabelDeferred &&
            (id == ID_SET_SPEECH_LANGUAGE || id == ID_SET_POLICY || id == ID_SET_SAPI_VOICE ||
             id == ID_SET_LOCAL_ENGINE || id == ID_SET_INTERFACE_LANGUAGE)) {
            e->comboRelabelDeferred = false;
            refreshInterfaceLanguageControls(e);
            return 0;
        }
        if (id == ID_SET_POLICY && HIWORD(wParam) == CBN_SELCHANGE) {
            invalidateGoModels(e);
            resetVisionConsent(e);
            e->localOnly = SendMessageW(e->settingsPolicyCombo, CB_GETCURSEL, 0, 0) != 1;
            closeSelectPopup(e);
            if (e->selectedProvider >= visibleProviderCount(e)) applyProviderSelection(e, 0);
            else updateProviderFields(e);
            InvalidateRect(hwnd, nullptr, TRUE);
            return 0;
        }
        if (id == ID_SET_PROVIDER && HIWORD(wParam) == BN_CLICKED) {
            openSelectPopup(e);
            return 0;
        }
        if (id == ID_SET_GO_MODELS && HIWORD(wParam)==BN_CLICKED) {
            goModelAction(e); return 0;
        }
        if (id == ID_SET_TEST) {
            if (HIWORD(wParam)!=BN_CLICKED || hwnd!=e->settingsHwnd || !e->sessionAvailable ||
                !IsWindowVisible(hwnd) || IsIconic(hwnd) || reinterpret_cast<HWND>(lParam)!=e->settingsTestButton ||
                !IsWindowEnabled(e->settingsTestButton) || GetParent(e->settingsTestButton)!=hwnd) return 0;
            e->connectionReceipt.cancel();
            if (e->selectedProvider <= 0 || e->selectedProvider >= visibleProviderCount(e)) return 0;
            if (e->selectedProvider < kLocalProviderCount &&
                editTextUtf8(e->settingsModel).find_first_not_of(" \t\r\n") == std::string::npos) {
                e->settingsStatusCaption=LumiereSettingsCaption::native("a92dac84c0628cd0");
                relabelSettingsStatus(e);
                e->settingsStatusOk = 0;
                InvalidateRect(hwnd, nullptr, TRUE);
                return 0;
            }
            // The newer explicit connection test owns this shared status slot;
            // a still-pending older catalogue response may not repaint it.
            if (!e->goModelsPending.empty()) invalidateGoModels(e);
            const auto request=e->connectionReceipt.issue(reinterpret_cast<std::uintptr_t>(hwnd),e->settingsGeneration,e->sessionAvailable);
            if (!request) return 0;
            std::string json = std::to_string(request)+":"+settingsFormJSON(e);
            fireAction(e, 11, json.c_str());
            return 0;
        }
        if (id == ID_SET_SAVE) {
            // Reserve click order before reading native controls. A nested Save
            // during a Win32 call must win even if this older handler returns last.
            const auto clickGeneration=e->settingsGeneration;
            const HWND button=GetDlgItem(hwnd,ID_SET_SAVE);
            const bool available=hwnd==e->settingsHwnd && e->sessionAvailable && !e->stopRequested.load() &&
                IsWindowVisible(hwnd) && !IsIconic(hwnd) && button && IsWindowEnabled(button) &&
                GetParent(button)==hwnd && HIWORD(wParam)==BN_CLICKED && reinterpret_cast<HWND>(lParam)==button;
            const auto receipt=e->saveReceipt.issue(reinterpret_cast<std::uintptr_t>(hwnd),clickGeneration,
                available && e->settingsGeneration==clickGeneration);
            if (receipt) clearSaveStatus(e);
            std::string json = settingsFormJSON(e,true);
            invalidateGoModels(e);
            if (receipt) {
                // Add only a canonical, generation-bound paint ID to the existing full form.
                // No ID still means the identical Save request; only its UI result is withheld.
                json.insert(1,"\"settingsSavePresentationID\":\""+std::to_string(receipt)+"\",");
            }
            fireAction(e, 10, json.c_str());
            return 0;
        }
        if (id == ID_SET_CLOSE || id == IDCANCEL) {
            invalidateInterfacePending(e); // ACK after close is ignored
            cancelSettingsPresentation(e); // Closing wins over a pending form.
            invalidateGoModels(e);
            closeSelectPopup(e);
            ShowWindow(hwnd, SW_HIDE);
            return 0;
        }
    }
    if (msg == WM_DRAWITEM && e) {
        const DRAWITEMSTRUCT* dis = reinterpret_cast<const DRAWITEMSTRUCT*>(lParam);
        if (drawOwnerDrawItem(e, hwnd, dis)) return TRUE;
    }
    if (msg == WM_MOUSEMOVE && e) {
        // Hover tracking for input boxes' padding area.
        int x = GET_X_LPARAM(lParam), y = GET_Y_LPARAM(lParam);
        for (auto& box : e->inputBoxes) {
            if (box.parent != hwnd) continue;
            bool inside = x >= box.box.left && x < box.box.right && y >= box.box.top && y < box.box.bottom;
            if (inside != box.hovered) {
                box.hovered = inside;
                RECT rc = inflateRectPx(box.box, S(hwnd, 4));
                InvalidateRect(hwnd, &rc, FALSE);
            }
        }
        return 0;
    }
    if (msg == WM_PAINT && e) {
        PAINTSTRUCT ps;
        HDC hdc = BeginPaint(hwnd, &ps);
        RECT rc{};
        GetClientRect(hwnd, &rc);
        int w = rc.right - rc.left, h = rc.bottom - rc.top;
        {
            PaintBuffer buffer(hdc, w, h);
            Graphics g(buffer.dc());
            g.SetSmoothingMode(SmoothingModeAntiAlias);
            g.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
            g.SetCompositingQuality(CompositingQualityHighQuality);
            drawSettingsChrome(e, hwnd, g);
            g.Flush(FlushIntentionSync);
        }
        EndPaint(hwnd, &ps);
        return 0;
    }
    if (msg == WM_ERASEBKGND) {
        return 1;
    }
    if (msg == WM_CTLCOLORSTATIC && e && ((e->settingsUpdateStatus &&
        reinterpret_cast<HWND>(lParam)==e->settingsUpdateStatus) || (e->settingsThemeLabel &&
        reinterpret_cast<HWND>(lParam)==e->settingsThemeLabel) || (e->settingsReplySizeLabel &&
        reinterpret_cast<HWND>(lParam)==e->settingsReplySizeLabel) || (e->settingsInterfaceLabel &&
        reinterpret_cast<HWND>(lParam)==e->settingsInterfaceLabel))) {
        HDC hdc = reinterpret_cast<HDC>(wParam);
        const COLORREF bg=e->contrastPill ? GetSysColor(COLOR_WINDOW) : static_cast<COLORREF>(activeTheme(e).surface.colorRef());
        SetTextColor(hdc,e->contrastPill ? GetSysColor(COLOR_WINDOWTEXT) : static_cast<COLORREF>(activeTheme(e).secondary.colorRef()));
        SetBkColor(hdc,bg); SetDCBrushColor(hdc,bg);
        return reinterpret_cast<LRESULT>(e->contrastPill ? GetSysColorBrush(COLOR_WINDOW) : GetStockObject(DC_BRUSH));
    }
    if (msg == WM_CTLCOLOREDIT || msg == WM_CTLCOLORSTATIC) { // STATIC: a disabled edit
        HDC hdc = reinterpret_cast<HDC>(wParam);
        SetTextColor(hdc, coss::kFg);
        SetBkColor(hdc, coss::kInputBg);
        static HBRUSH inputBrush = CreateSolidBrush(coss::kInputBg);
        return reinterpret_cast<LRESULT>(inputBrush);
    }
    if (e && ((msg==WM_SHOWWINDOW && !wParam) || (msg==WM_SIZE && wParam==SIZE_MINIMIZED) || msg==WM_DESTROY)) {
        e->connectionReceipt.cancel();
        e->saveReceipt.cancel();
    }
    if (e && msg==WM_SHOWWINDOW && !wParam) invalidateInterfacePending(e);
    if (e && ((msg==WM_SHOWWINDOW && !wParam) || (msg==WM_SIZE && wParam==SIZE_MINIMIZED) ||
              msg==WM_DESTROY)) closeMicrophoneWindow(e);
    if (msg==WM_SHOWWINDOW && !wParam && e) invalidateGoModels(e);
    if (msg == WM_CLOSE && e) {
        invalidateInterfacePending(e);
        cancelSettingsPresentation(e);
        invalidateGoModels(e);
        closeSelectPopup(e);
        ShowWindow(hwnd, SW_HIDE);
        return 0;
    }
    if (msg == WM_VSCROLL && e) {
        const int page = max(S(hwnd, 60),
            e->settingsViewportH - (e->settingsLayout.clientH - e->settingsLayout.footerTop));
        switch (LOWORD(wParam)) {
        case SB_LINEUP: setSettingsScroll(e, e->settingsScrollY - S(hwnd, 36)); break;
        case SB_LINEDOWN: setSettingsScroll(e, e->settingsScrollY + S(hwnd, 36)); break;
        case SB_PAGEUP: setSettingsScroll(e, e->settingsScrollY - page); break;
        case SB_PAGEDOWN: setSettingsScroll(e, e->settingsScrollY + page); break;
        case SB_THUMBTRACK: case SB_THUMBPOSITION:
            setSettingsScroll(e, HIWORD(wParam)); break;
        case SB_TOP: setSettingsScroll(e, 0); break;
        case SB_BOTTOM: setSettingsScroll(e, INT_MAX / 2); break;
        default: break;
        }
        return 0;
    }
    if (msg == WM_MOUSEWHEEL && e) {
        const int delta = GET_WHEEL_DELTA_WPARAM(wParam);
        setSettingsScroll(e, e->settingsScrollY - delta * S(hwnd, 36) / WHEEL_DELTA);
        return 0;
    }
    if (msg == WM_COMMAND && e &&
        (HIWORD(wParam) == EN_SETFOCUS || HIWORD(wParam) == CBN_SETFOCUS ||
         HIWORD(wParam) == BN_SETFOCUS)) {
        ensureSettingsFocusVisible(e);
        // fall through to the normal command handling below
    }
    if (msg == WM_DPICHANGED && e) {
        RECT* suggested = reinterpret_cast<RECT*>(lParam);
        // relayoutSettings recomputes the client size for the new DPI and
        // resizes the window itself; keep the suggested position only.
        relayoutSettings(e);
        if (suggested) {
            SetWindowPos(hwnd, nullptr, suggested->left, suggested->top, 0, 0,
                         SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
        }
        ensureSettingsFocusVisible(e);
        return 0;
    }
    if (msg == WM_DESTROY) {
        if (e) {
            e->settingsUpdateStatus = nullptr;
            e->micOpen=nullptr;
            e->settingsHwnd = nullptr;
            e->settingsPolicyLabel = e->settingsPolicyCombo = nullptr;
            e->settingsSpeechLabel = nullptr;
            e->settingsSpeechLanguage = nullptr;
            invalidateInterfacePending(e);
            e->settingsInterfaceLabel = nullptr;
            e->settingsInterfaceLanguage = nullptr;
            e->settingsInterfacePending = nullptr;
            e->settingsThemeLabel = e->settingsTheme = nullptr;
            e->settingsReplySizeLabel=e->settingsReplySize=nullptr;
            e->settingsLocalEngineLabel=e->settingsLocalEngine=nullptr;
            e->settingsSapiVoiceLabel=e->settingsSapiVoice=nullptr;
            e->settingsSapiChoices.clear(); e->settingsSapiChanged=false;
            e->settingsTestButton = e->settingsGoModelsButton = nullptr;
            e->goModels.clear(); e->goModelsPending.clear(); e->goModelsLoadedID.clear();
            e->settingsProvider = nullptr;
            e->settingsBaseURL = nullptr;
            e->settingsModel = nullptr;
            e->settingsApiKey = nullptr;
            e->settingsShareDecision = e->settingsVision = nullptr;
            e->settingsSttEnabled = nullptr;
            e->settingsSttModel = nullptr;
            e->settingsPersonalWords = nullptr;
            e->settingsAzureEnabled = nullptr;
            e->settingsAzureRegion = nullptr;
            e->settingsAzureKey = nullptr;
            e->settingsAzureVoice = nullptr;
            e->settingsAzureSttEnabled = nullptr;
            e->settingsWhisperModel = nullptr;
            e->settingsWhisperDir = nullptr;
            e->settingsSilent = nullptr;
            e->settingsBrowserHistory = nullptr;
            e->settingsLowersSound = nullptr;
            e->settingsHardwareText.clear();
            e->settingsPermissionsText.clear();
            e->inputBoxes.clear();
            freeSettingsFonts(e);
        }
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

HICON createTrayIcon();

void createSettingsWindow(UiEngine* e) {
    // Reuse the tray squircle icon for the titlebar; create it if the tray
    // hasn't been initialized yet.
    if (!e->trayIconHandle) {
        e->trayIconHandle = createTrayIcon();
    }
    HICON captionIcon = e->trayIconHandle;

    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.lpfnWndProc = settingsProc;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = L"LumiereSettings";
    wc.hbrBackground = CreateSolidBrush(coss::kBg);
    wc.hCursor = LoadCursorW(nullptr, reinterpret_cast<LPCWSTR>(IDC_ARROW));
    // The private HICON belongs to the engine, not the registered window class.
    // Set it on this HWND only; a subsequent engine cannot inherit a freed icon.
    RegisterClassExW(&wc);

    // Initial size; relayoutSettings resizes to the exact client height.
    e->settingsHwnd = CreateWindowExW(
        WS_EX_APPWINDOW,
        L"LumiereSettings", uiText("6729b9d0fa76cc22"),
        WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX | WS_VSCROLL,
        CW_USEDEFAULT, CW_USEDEFAULT, S(nullptr, 640), S(nullptr, 780),
        nullptr, nullptr, wc.hInstance, nullptr
    );
    if (!e->settingsHwnd) return;
    SetWindowLongPtrW(e->settingsHwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(e));
    if (captionIcon) {
        SendMessageW(e->settingsHwnd, WM_SETICON, ICON_SMALL, reinterpret_cast<LPARAM>(captionIcon));
        SendMessageW(e->settingsHwnd, WM_SETICON, ICON_BIG, reinterpret_cast<LPARAM>(captionIcon));
    }
    applyCossWindowChrome(e->settingsHwnd, true);
    applySettingsOpacity(e);

    relayoutSettings(e);
    UiEngine::SettingsLayout& L = e->settingsLayout;
    HWND hwnd = e->settingsHwnd;
    HINSTANCE inst = wc.hInstance;

    e->micOpen=createCossButton(hwnd,uiText("27a021200339b4a8"),ID_SET_MIC_OPEN,0,0,1,1,kBtnSelect,e->setFontEdit,inst);

    e->settingsUpdateStatus = CreateWindowExW(0, L"STATIC", L"", WS_CHILD | WS_VISIBLE | SS_NOPREFIX,
        0, 0, 0, 0, hwnd, nullptr, inst, nullptr);
    // Native controls expose their text to assistive technology; the local choice comes first.
    e->settingsPolicyLabel = CreateWindowExW(0, L"STATIC", uiText("b382dda16e86e1ef"),
        WS_CHILD | WS_VISIBLE, 0, 0, 0, 0, hwnd, nullptr, inst, nullptr);
    e->settingsPolicyCombo = CreateWindowExW(0, L"COMBOBOX", L"",
        WS_CHILD | WS_VISIBLE | WS_TABSTOP | WS_VSCROLL | CBS_DROPDOWNLIST | CBS_HASSTRINGS,
        0, 0, 0, 0, hwnd, reinterpret_cast<HMENU>(ID_SET_POLICY), inst, nullptr);
    if (e->settingsPolicyCombo) {
        SendMessageW(e->settingsPolicyCombo, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(uiText("73222fa0544bb701")));
        SendMessageW(e->settingsPolicyCombo, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(uiText("aba503c0830c9032")));
        SendMessageW(e->settingsPolicyCombo, CB_SETCURSEL, 0, 0);
    }
    // Select trigger (owner-drawn button showing the current provider).
    e->settingsProvider = createCossButton(hwnd, L"", ID_SET_PROVIDER,
                                           L.selProvider.left, L.selProvider.top,
                                           L.selProvider.right - L.selProvider.left,
                                           L.selProvider.bottom - L.selProvider.top,
                                           kBtnSelect, e->setFontEdit, inst);
    // The trigger paints its own label — subclass handles state; text comes
    // from selectedProvider via WM_DRAWITEM's GetWindowText. Keep the window
    // text synced in applyProviderSelection/populate instead.

    // Inputs.
    e->settingsBaseURL = createCossInput(hwnd, ID_SET_BASEURL, L.boxBaseURL, false,
                                         e->setFontEdit, inst, L"https://api.exemplo.com/v1");
    e->settingsModel = createCossInput(hwnd, ID_SET_MODEL, L.boxModel, false,
                                       e->setFontEdit, inst, uiText("19b358e2c66ff449"));
    e->settingsApiKey = createCossInput(hwnd, ID_SET_APIKEY, L.boxApiKey, true,
                                        e->setFontEdit, inst, uiText("4c7af7a36a523645"));
    e->settingsShareDecision = createCossButton(hwnd, uiText("b2b0b6c7d777be3b"), ID_SET_SHARE_DECISION,
                                                L.swShareDecision.left, L.swShareDecision.top,
                                                L.swShareDecision.right - L.swShareDecision.left,
                                                L.swShareDecision.bottom - L.swShareDecision.top,
                                                kBtnSwitch, e->setFontEdit, inst);
    e->settingsVision=createCossButton(hwnd,uiText("ad67dc2b44774b0e"),ID_SET_VISION,
        L.swVision.left,L.swVision.top,L.swVision.right-L.swVision.left,L.swVision.bottom-L.swVision.top,
        kBtnSwitch,e->setFontEdit,inst);
    e->settingsSttModel = createCossInput(hwnd, ID_SET_STT_MODEL, L.boxSttModel, false,
                                          e->setFontEdit, inst, L"whisper-1");
    e->settingsPersonalWords = createCossInput(hwnd, ID_SET_PERSONAL_WORDS, L.boxPersonalWords, false,
                                               e->setFontEdit, inst, L"GitHub, Lumi\u00e8re");
    e->settingsAzureRegion = createCossInput(hwnd, ID_SET_AZURE_REGION, L.boxAzureRegion, false,
                                             e->setFontEdit, inst, L"francecentral");
    e->settingsAzureKey = createCossInput(hwnd, ID_SET_AZURE_KEY, L.boxAzureKey, true,
                                          e->setFontEdit, inst, uiText("62273029700ba6ef"));
    e->settingsAzureVoice = CreateWindowExW(
        0, L"COMBOBOX", L"",
        WS_CHILD | WS_VISIBLE | WS_TABSTOP | WS_VSCROLL | CBS_DROPDOWNLIST | CBS_HASSTRINGS,
        0, 0, 0, 0, hwnd, reinterpret_cast<HMENU>(ID_SET_AZURE_VOICE), inst, nullptr);
    if (e->settingsAzureVoice) {
        for (const auto& opt : kAzureVoiceOptions)
            SendMessageW(e->settingsAzureVoice, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(opt.label));
        SendMessageW(e->settingsAzureVoice, CB_SETCURSEL, 0, 0);
    }
    e->settingsLocalEngineLabel=CreateWindowExW(0,L"STATIC",uiText("bc89c5bb76ba0ce0"),
        WS_CHILD | SS_CENTERIMAGE,0,0,0,0,hwnd,nullptr,inst,nullptr);
    e->settingsLocalEngine=CreateWindowExW(0,L"COMBOBOX",L"",
        WS_CHILD | WS_TABSTOP | WS_VSCROLL | CBS_DROPDOWNLIST | CBS_HASSTRINGS,
        0,0,0,0,hwnd,reinterpret_cast<HMENU>(ID_SET_LOCAL_ENGINE),inst,nullptr);
    e->settingsWhisperModel = CreateWindowExW(
        0, L"COMBOBOX", L"",
        WS_CHILD | WS_VISIBLE | WS_TABSTOP | WS_VSCROLL | CBS_DROPDOWNLIST | CBS_HASSTRINGS,
        0, 0, 0, 0, hwnd, reinterpret_cast<HMENU>(ID_SET_WHISPER_MODEL), inst, nullptr);
    if (e->settingsWhisperModel) {
        for (const auto& opt : kWhisperModelOptions)
            SendMessageW(e->settingsWhisperModel, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(opt.label));
        SendMessageW(e->settingsWhisperModel, CB_SETCURSEL, 0, 0);
    }
    e->settingsWhisperDir = createCossInput(hwnd, ID_SET_WHISPER_DIR, L.boxWhisperDir, false,
                                            e->setFontEdit, inst, uiText("316e5870a0ab6e00"));

    // Switches.
    e->settingsSttEnabled = createCossButton(hwnd, uiText("b193f943d4243eff"), ID_SET_STT_ENABLED,
                                             L.swStt.left, L.swStt.top,
                                             L.swStt.right - L.swStt.left,
                                             L.swStt.bottom - L.swStt.top,
                                             kBtnSwitch, e->setFontEdit, inst);
    e->settingsAzureEnabled = createCossButton(hwnd, uiText("f0ee50c5b2c7d70c"), ID_SET_AZURE_ENABLED,
                                               L.swAzure.left, L.swAzure.top,
                                               L.swAzure.right - L.swAzure.left,
                                               L.swAzure.bottom - L.swAzure.top,
                                               kBtnSwitch, e->setFontEdit, inst);
    e->settingsAzureSttEnabled = createCossButton(hwnd, uiText("9ae9f702e21ba55a"), ID_SET_AZURE_STT_ENABLED,
                                                  L.swAzureStt.left, L.swAzureStt.top,
                                                  L.swAzureStt.right - L.swAzureStt.left,
                                                  L.swAzureStt.bottom - L.swAzureStt.top,
                                                  kBtnSwitch, e->setFontEdit, inst);
    e->settingsSilent = createCossButton(hwnd, replyModeControlName(e), ID_SET_SILENT,
                                         L.swSilent.left, L.swSilent.top,
                                         L.swSilent.right - L.swSilent.left,
                                         L.swSilent.bottom - L.swSilent.top,
                                         kBtnSwitch, e->setFontEdit, inst);
    refreshReplyModeControl(e);
    e->settingsBrowserHistory = createCossButton(hwnd, uiText("61337d31f02e25bd"), ID_SET_BROWSER_HISTORY,
                                                 L.swBrowserHistory.left, L.swBrowserHistory.top,
                                                 L.swBrowserHistory.right - L.swBrowserHistory.left,
                                                 L.swBrowserHistory.bottom - L.swBrowserHistory.top,
                                                 kBtnSwitch, e->setFontEdit, inst);
    e->settingsLowersSound = createCossButton(hwnd, uiText("68e10ebfe296695a"), ID_SET_LOWERS_SOUND,
                                              L.swLowersSound.left, L.swLowersSound.top,
                                              L.swLowersSound.right - L.swLowersSound.left,
                                              L.swLowersSound.bottom - L.swLowersSound.top,
                                              kBtnSwitch, e->setFontEdit, inst);

    // Native label/combo pair: keyboard navigation and a readable labelled value for assistive tools.
    e->settingsSpeechLabel = CreateWindowExW(0, L"STATIC", uiText("d6b277540813915f"),
        WS_CHILD | WS_VISIBLE, 0, 0, 0, 0, hwnd, nullptr, inst, nullptr);
    e->settingsSpeechLanguage = CreateWindowExW(0, L"COMBOBOX", L"",
        WS_CHILD | WS_VISIBLE | WS_TABSTOP | WS_VSCROLL | CBS_DROPDOWNLIST | CBS_HASSTRINGS,
        0, 0, 0, 0, hwnd, reinterpret_cast<HMENU>(ID_SET_SPEECH_LANGUAGE), inst, nullptr);
    if (e->settingsSpeechLanguage) {
        for (const auto& language : kSpeechChoices)
            SendMessageW(e->settingsSpeechLanguage, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(language.nativeIndex >= 0 ? lumiere_interface::kLanguageNames[language.nativeIndex] : uiText(language.displayID)));
        SendMessageW(e->settingsSpeechLanguage, CB_SETCURSEL, 0, 0);
    }

    // Interface language only: changing it never changes speechLanguage,
    // STT/TTS engines, voices, shortcuts or provider/session policy.
    e->settingsInterfaceLabel = CreateWindowExW(0, L"STATIC",
        uiText("interface-language-label"),
        WS_CHILD | WS_VISIBLE, 0, 0, 0, 0, hwnd, nullptr, inst, nullptr);
    e->settingsInterfaceLanguage = CreateWindowExW(0, L"COMBOBOX", L"",
        WS_CHILD | WS_VISIBLE | WS_TABSTOP | WS_VSCROLL | CBS_DROPDOWNLIST | CBS_HASSTRINGS,
        0, 0, 0, 0, hwnd, reinterpret_cast<HMENU>(ID_SET_INTERFACE_LANGUAGE), inst, nullptr);
    if (e->settingsInterfaceLanguage) {
        for (const wchar_t* name : lumiere_interface::kLanguageNames)
            SendMessageW(e->settingsInterfaceLanguage, CB_ADDSTRING, 0,
                         reinterpret_cast<LPARAM>(name));
        SendMessageW(e->settingsInterfaceLanguage, CB_SETCURSEL,
                     e->interfaceState.confirmed, 0);
    }
    e->settingsInterfacePending = CreateWindowExW(0, L"STATIC", L"",
        WS_CHILD | SS_LEFT | SS_NOPREFIX, 0, 0, 0, 0, hwnd, nullptr, inst, nullptr);
    // Theme selector (Interface): nine themes C-K, applied immediately and
    // persisted in HKCU Appearance\UiTheme; invalid values fall back safely.
    e->settingsThemeLabel = CreateWindowExW(0, L"STATIC",
        lumiere_themes::themeSelectorLabel(lumiere_interface::languageIndex()),
        WS_CHILD | WS_VISIBLE, 0, 0, 0, 0, hwnd, nullptr, inst, nullptr);
    e->settingsTheme = CreateWindowExW(0, L"COMBOBOX", L"",
        WS_CHILD | WS_VISIBLE | WS_TABSTOP | WS_VSCROLL | CBS_DROPDOWNLIST | CBS_HASSTRINGS,
        0, 0, 0, 0, hwnd, reinterpret_cast<HMENU>(ID_SET_UI_THEME), inst, nullptr);
    if (e->settingsTheme) {
        for (const auto& t : lumiere_themes::kThemes)
            SendMessageW(e->settingsTheme, CB_ADDSTRING, 0,
                reinterpret_cast<LPARAM>(lumiere_themes::themeName(t.id, lumiere_interface::languageIndex())));
        SendMessageW(e->settingsTheme, CB_SETCURSEL, static_cast<WPARAM>(e->uiTheme), 0);
    }

    e->settingsReplySizeLabel=CreateWindowExW(0,L"STATIC",uiText("r11.reply.size"),
        WS_CHILD|WS_VISIBLE|SS_LEFT|SS_NOPREFIX,0,0,0,0,hwnd,nullptr,inst,nullptr);
    e->settingsReplySize=CreateWindowExW(0,L"COMBOBOX",L"",
        WS_CHILD|WS_VISIBLE|WS_TABSTOP|WS_VSCROLL|CBS_DROPDOWNLIST|CBS_HASSTRINGS,
        0,0,0,0,hwnd,reinterpret_cast<HMENU>(ID_SET_REPLY_SIZE),inst,nullptr);
    if(e->settingsReplySize){
        for(int i=0;i<5;i++)SendMessageW(e->settingsReplySize,CB_ADDSTRING,0,reinterpret_cast<LPARAM>(replyFontChoiceLabel(lumiere_reply_reading::sizeFromRow(i))));
        SendMessageW(e->settingsReplySize,CB_SETCURSEL,lumiere_reply_reading::rowFromSize(e->preferredAnswerTextSize),0);
    }
    // SAPI is output only and this choice only applies to European Portuguese.
    // The native label and combo remain separate from the recognition switch.
    e->settingsSapiVoiceLabel=CreateWindowExW(0,L"STATIC",uiText("c3121a466523852f"),
        WS_CHILD | WS_VISIBLE,0,0,0,0,hwnd,nullptr,inst,nullptr);
    e->settingsSapiVoice=CreateWindowExW(0,L"COMBOBOX",L"",
        WS_CHILD | WS_VISIBLE | WS_TABSTOP | WS_VSCROLL | CBS_DROPDOWNLIST | CBS_HASSTRINGS,
        0,0,0,0,hwnd,reinterpret_cast<HMENU>(ID_SET_SAPI_VOICE),inst,nullptr);
    if(e->settingsSapiVoice) {
        SendMessageW(e->settingsSapiVoice,CB_ADDSTRING,0,reinterpret_cast<LPARAM>(uiText("d1cca873f1aae596")));
        SendMessageW(e->settingsSapiVoice,CB_SETCURSEL,0,0);
        EnableWindow(e->settingsSapiVoice,FALSE);
    }

    // Footer buttons.
    e->settingsTestButton = createCossButton(hwnd, uiText("ed4ad93f9e21bfef"), ID_SET_TEST,
                     L.btnTest.left, L.btnTest.top,
                     L.btnTest.right - L.btnTest.left, L.btnTest.bottom - L.btnTest.top,
                     kBtnOutline, e->setFontEdit, inst);
    e->settingsGoModelsButton = createCossButton(hwnd,uiText("603db5ed5c71e007"),ID_SET_GO_MODELS,
        L.btnTest.right+S(hwnd,8),L.btnTest.top,S(hwnd,124),L.btnTest.bottom-L.btnTest.top,
        kBtnOutline,e->setFontEdit,inst);
    createCossButton(hwnd, uiText("0f2bd88ef0acbda9"), ID_SET_CLOSE,
                     L.btnClose.left, L.btnClose.top,
                     L.btnClose.right - L.btnClose.left, L.btnClose.bottom - L.btnClose.top,
                     kBtnGhost, e->setFontEdit, inst);
    createCossButton(hwnd, uiText("13e51a210f45ed1b"), ID_SET_SAVE,
                     L.btnSave.left, L.btnSave.top,
                     L.btnSave.right - L.btnSave.left, L.btnSave.bottom - L.btnSave.top,
                     kBtnPrimary, e->setFontEdit, inst);

    // Position children once more (relayout ran before children existed).
    relayoutSettings(e);
    refreshInterfaceLanguageControls(e);
    e->settingsOnboarding = false;
}

// ---------------------------------------------------------------------------
// Tray icon + menu
// ---------------------------------------------------------------------------

HICON createTrayIcon() {
    constexpr int size = 32;
    auto fallback = []() { return CopyIcon(LoadIconW(nullptr, reinterpret_cast<LPCWSTR>(IDI_APPLICATION))); };
    LayeredSurface surface;
    if (!surface.create(size, size)) return fallback();
    {
        Bitmap pixels(size, size, size * 4, PixelFormat32bppPARGB, static_cast<BYTE*>(surface.bits));
        if (pixels.GetLastStatus() != Ok) return fallback();
        Graphics g(&pixels);
        if (g.GetLastStatus() != Ok) return fallback();
        g.SetSmoothingMode(SmoothingModeAntiAlias);
        GraphicsPath tile;
        roundRectPath(tile, RectF(1,1,size-2,size-2), 8);
        SolidBrush glass(Color(255,22,22,26));
        g.FillPath(&glass,&tile);
        drawLumiereStar(g,size/2.0f,size/2.0f,13.5f,false);
        g.Flush(FlushIntentionSync);
        if (g.GetLastStatus() != Ok) return fallback();
    }
    // AND mask also documents fully transparent pixels for legacy icon drawing.
    // 32 monochrome pixels occupy four bytes per scanline (word aligned).
    BYTE maskBits[size * size / 8]{};
    const BYTE* color = static_cast<const BYTE*>(surface.bits);
    for (int y=0; y<size; ++y) for (int x=0; x<size; ++x) {
        if (color[(y*size+x)*4+3] == 0) maskBits[y*(size/8)+x/8] |= static_cast<BYTE>(0x80 >> (x%8));
    }
    HBITMAP mask = CreateBitmap(size, size, 1, 1, maskBits);
    if (!mask) return fallback();
    // CreateIconIndirect copies the bitmaps; neither must be selected into a DC.
    SelectObject(surface.memDC, surface.originalBitmap);
    surface.originalBitmap = nullptr;
    ICONINFO ii{}; ii.fIcon = TRUE; ii.hbmColor = surface.dib; ii.hbmMask = mask;
    HICON icon = CreateIconIndirect(&ii);
    DeleteObject(mask);
    return icon ? icon : fallback();
}

constexpr UINT WM_APP_TRAY = WM_APP + 2;
constexpr UINT ID_TRAY_ABRIR = 1001;
constexpr UINT ID_TRAY_FALAR = 1002;
constexpr UINT ID_TRAY_PTT_DRAFT=1183;
constexpr UINT ID_TRAY_CONFIG = 1003;
constexpr UINT ID_TRAY_ONBOARDING = 1004;
constexpr UINT ID_TRAY_PARAR = 1005;
constexpr UINT ID_TRAY_SAIR = 1006;
constexpr UINT ID_TRAY_RECUSAR = 1007;
constexpr UINT ID_TRAY_REVIEW = 1008;
constexpr UINT ID_TRAY_TRAINING_TEXT = 1009;
constexpr UINT ID_TRAY_TRAINING_NAVIGATION = 1010;
constexpr UINT ID_TRAY_TRAINING_SENSITIVE = 1011;
constexpr UINT ID_TRAY_GLASS_ORIGINAL = 1012;
constexpr UINT ID_TRAY_GLASS_DENSE = 1013;
constexpr UINT ID_TRAY_GLASS_OPAQUE = 1014;
constexpr UINT ID_TRAY_HOTKEY_FIRST = 1015;
constexpr UINT ID_TRAY_BAR_DARK = 1020;
constexpr UINT ID_TRAY_BAR_SYSTEM = 1021;
constexpr UINT ID_TRAY_BAR_LIGHT = 1022;
constexpr UINT ID_TRAY_BAR_INTERFACE = 1023;
constexpr UINT ID_TRAY_OBJECTIVE = 1060;
constexpr UINT ID_REPLY_TEXT=1100, ID_REPLY_VOICE=1101, ID_REPLY_HOLD=1102, ID_REPLY_CLOSE=1103,
               ID_REPLY_UP=1104, ID_REPLY_DOWN=1105, ID_REPLY_SIZE_NORMAL=1106,
               ID_REPLY_SIZE_LARGE=1107, ID_REPLY_SIZE_VERY_LARGE=1108;
constexpr UINT ID_REPLY_ADAPTIVE_PANEL=1110, ID_REPLY_BARE_TEXT=1111;
constexpr UINT ID_REPLY_PREF_FIRST=1112, ID_REPLY_PREF_LAST=1116;
constexpr UINT ID_TRAY_VETO_UP = 1090, ID_TRAY_VETO_DOWN = 1091, ID_TRAY_REREAD = 1092;
// Descriptive label localized; chord identity and wire value never change.
struct ShortcutChoice { UINT mods,vk; const char* labelId; const char* wire; };
constexpr ShortcutChoice kShortcutChoices[] = {
    { MOD_CONTROL|MOD_SHIFT,VK_SPACE,"58d4eeb0d2e4653a","6,32" },
    { 0,0,"dd48b98c17506593","0,0" }
};
void refreshTrayTip(UiEngine* e) {
    if (!e || !e->trayAdded || !hostWindow(e)) return;
    NOTIFYICONDATAW nid{};
    nid.cbSize = sizeof(nid); nid.hWnd = hostWindow(e); nid.uID = 1;
    nid.uFlags = NIF_TIP | NIF_SHOWTIP;
    wcscpy_s(nid.szTip, e->trayTipKind == 1 ? uiText("2c905ae1c37269bb")
        : e->trayTipKind == 2 ? uiText("e1341314cc7eccda")
        : e->trayTipKind == 3 ? uiText("26b24897618b2414") : L"Lumi\u00e8re");
    Shell_NotifyIconW(NIM_MODIFY, &nid);
}
constexpr UINT kShortcutCount=sizeof(kShortcutChoices)/sizeof(kShortcutChoices[0]);

void addTrayIcon(UiEngine* e) {
    if (e->trayAdded || !hostWindow(e)) return;
    if (!e->trayIconHandle) e->trayIconHandle = createTrayIcon();
    if (!e->trayIconHandle) return;
    NOTIFYICONDATAW nid{};
    nid.cbSize = sizeof(nid);
    nid.hWnd = hostWindow(e);
    nid.uID = 1;
    nid.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP | NIF_SHOWTIP;
    nid.uCallbackMessage = WM_APP_TRAY;
    nid.hIcon = e->trayIconHandle;
    e->trayTipKind = e->registeredHotkeyVk ? 0 : e->hotkeyDisabled ? 1 : 2;
    wcscpy_s(nid.szTip, e->trayTipKind == 1 ? uiText("2c905ae1c37269bb")
        : e->trayTipKind == 2 ? uiText("e1341314cc7eccda") : L"Lumi\u00e8re");
    // Explorer can rebroadcast TaskbarCreated while this identity still exists.
    if (Shell_NotifyIconW(NIM_ADD, &nid) || Shell_NotifyIconW(NIM_MODIFY, &nid)) {
        e->trayAdded = true;
        // Version 4 also reports keyboard selection and the context-menu gesture.
        nid.uVersion = NOTIFYICON_VERSION_4;
        Shell_NotifyIconW(NIM_SETVERSION, &nid);
    }
}

void restoreTrayIcon(UiEngine* e) {
    if (!e || !e->enableShell || !hostWindow(e) || e->stopRequested.load()) return;
    KillTimer(hostWindow(e), IDT_TRAY_RESTORE);
    addTrayIcon(e);
    // Explorer need not be ready to accept the icon immediately. Avoid
    // permanent polling; its next TaskbarCreated broadcast starts a new round.
    if (!e->trayAdded && ++e->trayRestoreAttempts < 8)
        SetTimer(hostWindow(e), IDT_TRAY_RESTORE, 1000, nullptr);
}

void removeTrayIcon(UiEngine* e) {
    if (!e->trayAdded) return;
    NOTIFYICONDATAW nid{};
    nid.cbSize = sizeof(nid);
    nid.hWnd = hostWindow(e);
    nid.uID = 1;
    Shell_NotifyIconW(NIM_DELETE, &nid);
    e->trayAdded = false;
}

void appearanceNotice(UiEngine* e,const wchar_t* text) {
    if (!e || !e->trayAdded || !hostWindow(e)) return;
    NOTIFYICONDATAW nid{}; nid.cbSize=sizeof(nid); nid.hWnd=hostWindow(e); nid.uID=1;
    nid.uFlags=NIF_INFO; nid.dwInfoFlags=NIIF_INFO | NIIF_NOSOUND;
    wcscpy_s(nid.szInfoTitle,uiText("5253421cc2a9f2d3"));
    wcscpy_s(nid.szInfo,text);
    Shell_NotifyIconW(NIM_MODIFY,&nid);
}

void changeGlassDensity(UiEngine* e,GlassDensity density) {
    // TrackPopupMenu has a nested message loop: recheck after selection, never
    // repaint or move a live decision as a side effect of a style preference.
    if (!e || e->stopRequested.load()) return;
    if (e->pillState!=0 || e->queuedConfirmations.load() || e->reviewHwnd) {
        appearanceNotice(e,uiText("10b32f0dcbd3f6c8")); return;
    }
    if (e->glassDensity==density) return;
    if (!writeGlassDensity(density)) {
        appearanceNotice(e,uiText("911095d9f1453c2e")); return;
    }
    e->glassDensity=density;
    refreshEffectiveGlass(e);
    applySettingsOpacity(e);
    if (e->invocationShown) applyInvocationAppearance(e);
    if (e->settingsHwnd) InvalidateRect(e->settingsHwnd,nullptr,TRUE);
    if (e->pillHwnd && e->pillVisible.load()) renderPill(e);
    if (e->answerVisible) renderAnswer(e);
}

void changeBarTheme(UiEngine* e,BarTheme theme) {
    // The popup has a nested message loop: a new confirmation could have arrived.
    if (!e || e->stopRequested.load()) return;
    if (e->pillState!=0 || e->queuedConfirmations.load() || e->reviewHwnd) {
        appearanceNotice(e,uiText("10b32f0dcbd3f6c8")); return;
    }
    if (theme==e->barTheme) return;
    if (!writeBarTheme(theme)) {
        appearanceNotice(e,uiText("b033f8e9a9495607")); return;
    }
    e->barTheme=theme;
    // Do not modify the Windows theme, density, privacy, capture rights or layout.
    if (e->invocationHwnd) applyInvocationAppearance(e);
    if (e->pillHwnd && e->pillVisible.load()) renderPill(e);
    if (e->answerVisible) renderAnswer(e);
}

void showTrayMenu(UiEngine* e) {
    if (!e || !hostWindow(e) || !e->trayAdded || e->stopRequested.load()) return;
    const HWND owner = hostWindow(e);
    HMENU menu = CreatePopupMenu();
    if (!menu) return;
    // The menu pumps messages. Remember identities only, never copy answer text or prompt.
    const std::string scrollTurn = e->objective.scrolling && !e->objective.sealed ? e->objective.turn : std::string{};
    const auto scrollAdmission = e->objective.admission;
    const auto replyRevision=e->replyModeRevision;
    const auto answerView = e->answerViewVersion;
    const auto answerMenuSelection=currentReplyMenuSelection(e);
    ReplyMenuAnchor answerMenuAnchor{};
    captureReplyMenuAnchor(e,answerMenuSelection,answerMenuAnchor); // before tray takes foreground
    const auto answerUntil = e->answerVisible && e->answerComplete ? e->answerReadUntil : 0;
    const std::string pending = (e->pillVisible.load() && e->pillState == 4) ? e->confirmId : std::string{};
    if (!pending.empty()) {
        AppendMenuW(menu, MF_STRING, ID_TRAY_REVIEW, uiText("b2f15697ac87bfd9"));
        AppendMenuW(menu, MF_STRING, ID_TRAY_RECUSAR, uiText("e349737b1505a3f0"));
    }
    if (!e->registeredHotkeyVk)
        AppendMenuW(menu, MF_STRING | MF_GRAYED, 0, e->hotkeyDisabled ?
            uiText("2ff03281f65f2049") : uiText("c40da0cdb0e1c10f"));
    AppendMenuW(menu, MF_STRING, ID_TRAY_ABRIR, uiText("9e417286963d577b"));
    if (!scrollTurn.empty() && e->sessionAvailable) {
        AppendMenuW(menu,MF_STRING,ID_TRAY_VETO_UP,uiText("3eda50cec8d24053"));
        AppendMenuW(menu,MF_STRING,ID_TRAY_VETO_DOWN,uiText("abc1b3742a1371e9"));
    }
    if (answerView != UINT64_MAX && answerUntil && GetTickCount64()<answerUntil && e->sessionAvailable && pending.empty() && !e->queuedConfirmations.load()) {
        // Only a bound response's actual assembly policy, never a draft or presumed transmission.
        if (e->answerTurnGeneration && e->answerPolicy)
            AppendMenuW(menu, MF_STRING|MF_GRAYED,0,
                e->answerPolicy==1 ? uiText("r11.reply.scope-local") : uiText("r11.reply.scope-configured"));
        const bool readingAvailable=replyMenuAnchorIsCurrent(e,answerMenuAnchor);
        const UINT readingFlags=MF_STRING | (readingAvailable ? 0 : MF_GRAYED);
        AppendMenuW(menu,readingFlags,ID_TRAY_REREAD,uiText("r11.reply.beginning"));
        AppendMenuW(menu,readingFlags,ID_REPLY_UP,uiText("r11.reply.pageup"));
        AppendMenuW(menu,readingFlags,ID_REPLY_DOWN,uiText("r11.reply.pagedown"));
        if (readingAvailable) {
            if (HMENU sizes=CreatePopupMenu()) {
                const auto choice=lumiere_reply_reading::validTextSize(e->answerTextSize) ? e->answerTextSize : 0;
                const bool ready=AppendMenuW(sizes,MF_STRING,ID_REPLY_SIZE_NORMAL,uiText("r11.reply.size-normal")) &&
                    AppendMenuW(sizes,MF_STRING,ID_REPLY_SIZE_LARGE,uiText("r11.reply.size-large")) &&
                    AppendMenuW(sizes,MF_STRING,ID_REPLY_SIZE_VERY_LARGE,uiText("r11.reply.size-very-large")) &&
                    CheckMenuRadioItem(sizes,ID_REPLY_SIZE_NORMAL,ID_REPLY_SIZE_VERY_LARGE,ID_REPLY_SIZE_NORMAL+choice,MF_BYCOMMAND);
                if (!ready || !AppendMenuW(menu,MF_POPUP|MF_STRING,reinterpret_cast<UINT_PTR>(sizes),uiText("r11.reply.size")))
                    DestroyMenu(sizes);
            }
        }
        AppendMenuW(menu,readingFlags,ID_REPLY_HOLD,uiText("r11.reply.hold"));
        AppendMenuW(menu,MF_STRING,ID_REPLY_CLOSE,uiText("r11.reply.close"));
    }
    if (HMENU replies=CreatePopupMenu()) {
        AppendMenuW(replies,MF_STRING,ID_REPLY_TEXT,uiText("r11.reply.text"));
        AppendMenuW(replies,MF_STRING,ID_REPLY_VOICE,uiText("r11.reply.voice"));
        if (replyRevision) CheckMenuRadioItem(replies,ID_REPLY_TEXT,ID_REPLY_VOICE,
            e->replyTextOnly ? ID_REPLY_TEXT : ID_REPLY_VOICE,MF_BYCOMMAND);
        if (!AppendMenuW(menu,MF_POPUP|MF_STRING|(e->sessionAvailable && replyRevision ? 0 : MF_GRAYED),
                reinterpret_cast<UINT_PTR>(replies),uiText("r11.reply.mode"))) DestroyMenu(replies);
    }
    if(HMENU fontChoices=CreatePopupMenu()){
        for(int i=0;i<5;i++)AppendMenuW(fontChoices,MF_STRING,ID_REPLY_PREF_FIRST+i,replyFontChoiceLabel(lumiere_reply_reading::sizeFromRow(i)));
        CheckMenuRadioItem(fontChoices,ID_REPLY_PREF_FIRST,ID_REPLY_PREF_LAST,ID_REPLY_PREF_FIRST+lumiere_reply_reading::rowFromSize(e->preferredAnswerTextSize),MF_BYCOMMAND);
        if(!AppendMenuW(menu,MF_POPUP|MF_STRING|(e->sessionAvailable&&!e->queuedConfirmations.load()&&!e->reviewHwnd&&e->pillState!=4?0:MF_GRAYED),
            reinterpret_cast<UINT_PTR>(fontChoices),uiText("r11.reply.size")))DestroyMenu(fontChoices);
    }
    if (HMENU backgroundChoices=CreatePopupMenu()) {
        const int language=lumiere_interface::languageIndex();
        AppendMenuW(backgroundChoices,MF_STRING,ID_REPLY_ADAPTIVE_PANEL,lumiere_reply_contrast::menuLabel(language,1));
        AppendMenuW(backgroundChoices,MF_STRING,ID_REPLY_BARE_TEXT,lumiere_reply_contrast::menuLabel(language,2));
        CheckMenuRadioItem(backgroundChoices,ID_REPLY_ADAPTIVE_PANEL,ID_REPLY_BARE_TEXT,
            e->replyPresentation==lumiere_reply_contrast::Presentation::bare ? ID_REPLY_BARE_TEXT : ID_REPLY_ADAPTIVE_PANEL,MF_BYCOMMAND);
        if (!AppendMenuW(menu,MF_POPUP|MF_STRING|(e->sessionAvailable && !e->queuedConfirmations.load() && !e->reviewHwnd && e->pillState!=4 ? 0 : MF_GRAYED),
                reinterpret_cast<UINT_PTR>(backgroundChoices),lumiere_reply_contrast::menuLabel(language,0))) DestroyMenu(backgroundChoices);
    }
    AppendMenuW(menu, MF_STRING, ID_TRAY_FALAR, uiText("10d7c10f71d9d413"));
    AppendMenuW(menu, MF_STRING, ID_TRAY_PTT_DRAFT, uiText("d7da037a725e634d"));
    AppendMenuW(menu, MF_STRING | (e->showObjective ? MF_CHECKED : 0), ID_TRAY_OBJECTIVE,
                uiText("3d49b93e3fce82f3"));
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, ID_TRAY_CONFIG, uiText("4cee47a077256842"));
    AppendMenuW(menu, MF_STRING, ID_TRAY_ONBOARDING, uiText("cdd3e547dc060b5c"));
    const bool appearanceBusy=e->pillState!=0 || e->queuedConfirmations.load() || e->reviewHwnd;
    if (HMENU keys=CreatePopupMenu()) {
        for (UINT i=0;i<kShortcutCount;++i) {
            const auto& choice=kShortcutChoices[i];
            const bool active=choice.vk==e->registeredHotkeyVk && choice.mods==e->registeredHotkeyMods &&
                (choice.vk!=0 || e->hotkeyDisabled);
            AppendMenuW(keys,MF_STRING|(active ? MF_CHECKED : 0),ID_TRAY_HOTKEY_FIRST+i,uiText(choice.labelId));
        }
        if (e->hotkeyChangeFailed) {
            AppendMenuW(keys,MF_SEPARATOR,0,nullptr);
            AppendMenuW(keys,MF_STRING|MF_GRAYED,0,e->hotkeyRetired ? uiText("r9.invoke.retired") : uiText("24b6344056459196"));
        }
        if (!AppendMenuW(menu,MF_POPUP|MF_STRING|(appearanceBusy ? MF_GRAYED : 0),
                reinterpret_cast<UINT_PTR>(keys),uiText("53d7cfafd435340b"))) DestroyMenu(keys);
    }
    if (HMENU appearance=CreatePopupMenu()) {
        AppendMenuW(appearance,MF_STRING|MF_GRAYED,0,uiText("13b9d31b531cdfd4"));
        AppendMenuW(appearance,MF_STRING,ID_TRAY_BAR_DARK,uiText("4f363dc8b6050d48"));
        AppendMenuW(appearance,MF_STRING,ID_TRAY_BAR_SYSTEM,uiText("5dcd932472733dd0"));
        AppendMenuW(appearance,MF_STRING,ID_TRAY_BAR_LIGHT,uiText("51205415924a5673"));
        AppendMenuW(appearance,MF_STRING,ID_TRAY_BAR_INTERFACE,lumiere_themes::themeSelectorLabel(lumiere_interface::languageIndex()));
        CheckMenuRadioItem(appearance,ID_TRAY_BAR_DARK,ID_TRAY_BAR_INTERFACE,
            ID_TRAY_BAR_DARK+static_cast<UINT>(e->barTheme),MF_BYCOMMAND);
        AppendMenuW(appearance,MF_SEPARATOR,0,nullptr);
        AppendMenuW(appearance,MF_STRING|MF_GRAYED,0,uiText("e046bcea49b55eac"));
        AppendMenuW(appearance,MF_STRING,ID_TRAY_GLASS_ORIGINAL,uiText("8ef5d2d7169fe5a5"));
        AppendMenuW(appearance,MF_STRING,ID_TRAY_GLASS_DENSE,uiText("26a0eacb5d8fb43f"));
        AppendMenuW(appearance,MF_STRING,ID_TRAY_GLASS_OPAQUE,uiText("16d64499029cc1c7"));
        CheckMenuRadioItem(appearance,ID_TRAY_GLASS_ORIGINAL,ID_TRAY_GLASS_OPAQUE,
            ID_TRAY_GLASS_ORIGINAL+static_cast<UINT>(e->glassDensity),MF_BYCOMMAND);
        if (e->contrastPill) {
            AppendMenuW(appearance,MF_SEPARATOR,0,nullptr);
            AppendMenuW(appearance,MF_STRING|MF_GRAYED,0,uiText("434f8fe437bf2b33"));
        }
        if (!e->systemAllowsGlass) {
            AppendMenuW(appearance,MF_SEPARATOR,0,nullptr);
            AppendMenuW(appearance,MF_STRING | MF_GRAYED,0,uiText("d76d7b6006ac070e"));
        }
        if (!AppendMenuW(menu,MF_POPUP | MF_STRING | (appearanceBusy ? MF_GRAYED : 0),
            reinterpret_cast<UINT_PTR>(appearance),appearanceBusy ? uiText("b10ad6133e4b013e") : uiText("ebed3c643142bcc1")))
            DestroyMenu(appearance);
    }
    const bool realBusy = e->pillState != 0 || e->queuedConfirmations.load() || e->trainingRequested;
    if (realBusy) {
        AppendMenuW(menu,MF_STRING | MF_GRAYED,ID_TRAY_TRAINING_TEXT,
            e->trainingRequested ? uiText("2b48c235be46e3d3") : uiText("d201a2123286ea8c"));
    } else if (HMENU training=CreatePopupMenu()) {
        AppendMenuW(training,MF_STRING,ID_TRAY_TRAINING_TEXT,uiText("025d99bada9926b8"));
        AppendMenuW(training,MF_STRING,ID_TRAY_TRAINING_NAVIGATION,uiText("b56fc877f5b5e466"));
        AppendMenuW(training,MF_STRING,ID_TRAY_TRAINING_SENSITIVE,uiText("e1c455cd9d07de5f"));
        if (!AppendMenuW(menu,MF_POPUP | MF_STRING,reinterpret_cast<UINT_PTR>(training),uiText("81903f105ac28af0")))
            DestroyMenu(training);
    }
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, ID_TRAY_PARAR, uiText("b01d0d78a5b3160d"));
    AppendMenuW(menu, MF_STRING, ID_TRAY_SAIR, uiText("2d023dea2a9d9379"));

    // Win+B / Shift+F10 can invoke the menu with the pointer on another
    // display. Anchor to this notification icon, not the mouse; keep the
    // old pointer fallback only when Explorer cannot provide its bounds.
    NOTIFYICONIDENTIFIER icon{};
    icon.cbSize = sizeof(icon);
    icon.hWnd = owner;
    icon.uID = 1;
    TPMPARAMS popup{};
    popup.cbSize = sizeof(popup);
    const bool haveIcon = Shell_NotifyIconGetRect(&icon, &popup.rcExclude) == S_OK
        && !IsRectEmpty(&popup.rcExclude);
    POINT pt{};
    if (haveIcon) {
        pt.x = popup.rcExclude.left;
        pt.y = popup.rcExclude.bottom;
    } else if (!GetCursorPos(&pt)) {
        DestroyMenu(menu);
        return;
    }
    const auto menuGeneration = e->settingsPresentation.generation();
    const HWND menuOrigin = GetForegroundWindow();
    SetForegroundWindow(owner);
    int cmd = TrackPopupMenuEx(menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON,
        pt.x, pt.y, owner, haveIcon ? &popup : nullptr);
    DestroyMenu(menu);
    if (e->stopRequested.load() || hostWindow(e) != owner || !IsWindow(owner)) return;
    // Complete the menu loop before another invocation (TrackPopupMenu remarks).
    PostMessageW(owner, WM_NULL, 0, 0);
    if (!cmd) {
        // Escape should return control to the tray, but never take focus back
        // from a different application, a new review window or a pending decision.
        if (e->trayAdded && !e->reviewHwnd && !e->queuedConfirmations.load()
            && e->pillState != 4 && GetForegroundWindow() == owner) {
            NOTIFYICONDATAW nid{};
            nid.cbSize = sizeof(nid);
            nid.hWnd = owner;
            nid.uID = icon.uID;
            Shell_NotifyIconW(NIM_SETFOCUS, &nid);
        }
        return;
    }

    if (cmd>=static_cast<int>(ID_TRAY_HOTKEY_FIRST) && cmd<static_cast<int>(ID_TRAY_HOTKEY_FIRST+kShortcutCount)) {
        // Recheck after the menu's nested message loop. Changing a shortcut may
        // never act as approval or disturb a decision already on screen.
        if (e->pillState==0 && !e->queuedConfirmations.load() && !e->reviewHwnd)
            fireAction(e,15,kShortcutChoices[cmd-ID_TRAY_HOTKEY_FIRST].wire);
        return;
    }
    switch (cmd) {
    case ID_TRAY_REVIEW:
        if (!pending.empty() && e->pillState == 4 && e->confirmId == pending) showConfirmationReview(e);
        break;
    case ID_TRAY_RECUSAR:
        // The native menu has its own message loop. Never resolve a newer request.
        if (!pending.empty() && e->pillVisible.load() && e->pillState == 4 && e->confirmId == pending) {
            hidePill(e);
            fireAction(e, 3, pending.c_str());
        }
        break;
    case ID_TRAY_ABRIR: showInvocationBar(e, 0); break;
    case ID_TRAY_FALAR: showInvocationBar(e, 1); break;
    case ID_TRAY_PTT_DRAFT: openPttWindow(e); break;
    case ID_TRAY_VETO_UP: case ID_TRAY_VETO_DOWN:
        if (e->sessionAvailable && !scrollTurn.empty() && e->objective.scrolling && !e->objective.sealed &&
            scrollAdmission && scrollAdmission==e->objective.admission && scrollTurn==e->objective.turn) {
            const auto payload=std::to_string(scrollAdmission)+":"+scrollTurn+":"+(cmd==ID_TRAY_VETO_UP?"up":"down");
            fireAction(e,43,payload.c_str()); // deny only; cannot create or execute an action
        }
        break;
    case ID_REPLY_SIZE_NORMAL: case ID_REPLY_SIZE_LARGE: case ID_REPLY_SIZE_VERY_LARGE:
        changeReplyTextSize(e,answerMenuAnchor,cmd-static_cast<int>(ID_REPLY_SIZE_NORMAL));
        break;
    case ID_REPLY_PREF_FIRST:case ID_REPLY_PREF_FIRST+1:case ID_REPLY_PREF_FIRST+2:case ID_REPLY_PREF_FIRST+3:case ID_REPLY_PREF_LAST:
        if(e->sessionAvailable&&menuGeneration==e->settingsPresentation.generation()&&!e->queuedConfirmations.load()&&!e->reviewHwnd&&e->pillState!=4)
            setPreferredReplySize(e,lumiere_reply_reading::sizeFromRow(cmd-ID_REPLY_PREF_FIRST));
        break;
    case ID_REPLY_ADAPTIVE_PANEL: case ID_REPLY_BARE_TEXT:
        if (e->sessionAvailable && menuGeneration==e->settingsPresentation.generation() &&
            !e->queuedConfirmations.load() && !e->reviewHwnd && e->pillState!=4) {
            const auto mode=cmd==ID_REPLY_BARE_TEXT ? lumiere_reply_contrast::Presentation::bare :
                lumiere_reply_contrast::Presentation::panel;
            if (writeReplyPresentation(mode)) {
                e->replyPresentation=mode;
                if (e->answerVisible && replyMenuAnchorIsCurrent(e,answerMenuAnchor))
                    renderAnswer(e,{},&answerMenuAnchor);
            }
        }
        break;
    case ID_REPLY_TEXT: case ID_REPLY_VOICE:
        if (replyRevision && replyRevision==e->replyModeRevision && e->sessionAvailable &&
            menuGeneration==e->settingsPresentation.generation())
            fireAction(e,44,cmd==ID_REPLY_TEXT ? "text" : "voice");
        break;
    case ID_REPLY_UP: case ID_REPLY_DOWN: case ID_REPLY_CLOSE: case ID_REPLY_HOLD: case ID_TRAY_REREAD:
        if (replyMenuSelectionIsCurrent(e,answerMenuSelection)) {
            if (cmd==ID_REPLY_CLOSE) { e->suppressedAnswerEpoch=e->answerEpoch.load(); hideAnswer(e); break; }
            if (!replyMenuAnchorIsCurrent(e,answerMenuAnchor)) break;
            auto anchor=answerMenuAnchor;
            e->answerAutoScroll=false;
            if (cmd==ID_REPLY_UP || cmd==ID_REPLY_DOWN) {
                const int page=max(1,e->answerViewportHeight-S(e->answerHwnd,16));
                const int limit=max(0,e->answerContentHeight-e->answerViewportHeight);
                e->answerScroll = cmd==ID_REPLY_UP ? max(0,e->answerScroll-page) :
                    static_cast<int>((std::min<long long>)(limit,static_cast<long long>(e->answerScroll)+page));
            } else if (cmd==ID_TRAY_REREAD) { e->answerScroll=0; }
            const auto deadline=cmd==ID_REPLY_HOLD ? e->answerHardUntil :
                (std::max<ULONGLONG>)(answerUntil,lumiere_reply_reading::readingEnd(GetTickCount64(),e->answerHardUntil,wideFromUtf8(e->answerText).size()));
            if (!armReplyTimer(e,deadline)) break;
            // Only the existing reading gesture changes this one field. Keep
            // the original HWND/epoch/admission/generation/view/hard deadline.
            anchor.selection.readUntil=deadline;
            if (!replyMenuSelectionIsCurrent(e,anchor.selection)) break;
            if (cmd==ID_REPLY_HOLD) e->answerHeld=true; // only the current explicit gesture
            renderAnswer(e,{},&anchor); // visual only; no TTS, clipboard, persistence or hidden history
        }
        break;
    case ID_TRAY_OBJECTIVE: e->showObjective = !e->showObjective; refreshObjective(e); break;
    case ID_TRAY_CONFIG:
    case ID_TRAY_ONBOARDING: {
        const HWND fg = GetForegroundWindow();
        // The menu has its own nested loop. A lock, close or newer request
        // while it was open must not become a fresh Settings activation.
        if (!e->sessionAvailable || menuGeneration != e->settingsPresentation.generation() ||
            !fg || (fg != owner && fg != menuOrigin)) break;
        // Explorer need not give a hidden tray owner foreground ownership.
        const HWND origin = menuOrigin ? menuOrigin : owner;
        DWORD pid = 0;
        const DWORD tid = GetWindowThreadProcessId(origin, &pid);
        const auto request = e->settingsPresentation.issue(e->sessionAvailable && tid && pid);
        if (request) {
            e->settingsRequestOrigin = origin;
            e->settingsRequestThread = tid;
            e->settingsRequestProcess = pid;
            const std::string ticket = std::to_string(request);
            fireAction(e, cmd == ID_TRAY_CONFIG ? 7 : 8, ticket.c_str());
        } else {
            cancelSettingsPresentation(e);
        }
        break;
    }
    case ID_TRAY_TRAINING_TEXT: requestTrainingPreview(e,"text"); break;
    case ID_TRAY_TRAINING_NAVIGATION: requestTrainingPreview(e,"navigation"); break;
    case ID_TRAY_TRAINING_SENSITIVE: requestTrainingPreview(e,"sensitive"); break;
    case ID_TRAY_BAR_DARK: changeBarTheme(e,BarTheme::dark); break;
    case ID_TRAY_BAR_SYSTEM: changeBarTheme(e,BarTheme::system); break;
    case ID_TRAY_BAR_LIGHT: changeBarTheme(e,BarTheme::light); break;
    case ID_TRAY_BAR_INTERFACE: changeBarTheme(e,BarTheme::interfaceTheme); break;
    case ID_TRAY_GLASS_ORIGINAL: changeGlassDensity(e,GlassDensity::original); break;
    case ID_TRAY_GLASS_DENSE: changeGlassDensity(e,GlassDensity::dense); break;
    case ID_TRAY_GLASS_OPAQUE: changeGlassDensity(e,GlassDensity::opaque); break;
    case ID_TRAY_PARAR: closeTrainingPreview(e); fireAction(e, 1, ""); break;
    case ID_TRAY_SAIR: fireAction(e, 9, ""); break;
    default: break;
    }
}

// ---------------------------------------------------------------------------
// Window procedures
// ---------------------------------------------------------------------------

// Only approve from an identifiable pointer or keyboard message classified by
// Windows as hardware. IMO_HARDWARE can also include trusted UIAccess software; this is
// defence in depth against our SendInput path, not proof of a human identity.
// Unknown, system and ordinary injected messages cannot approve. Do not gate
// refusal or Stop behind the source check.
bool approvalMessageSourceAllowed(bool pointer, int* physicalDevice) {
    INPUT_MESSAGE_SOURCE source{};
    if (!GetCurrentInputMessageSource(&source) || source.originId != IMO_HARDWARE) return false;
    // Match the WindowsInputDriver default marker even if the source is
    // misclassified (the driver uses UInt(truncatingIfNeeded: ...) on 32 bit).
    constexpr ULONG_PTR agentInputMarker = static_cast<ULONG_PTR>(0x4C554D4945524501ULL);
    if (static_cast<ULONG_PTR>(GetMessageExtraInfo()) == agentInputMarker) return false;
    if (physicalDevice) *physicalDevice=static_cast<int>(source.deviceType);
    if (!pointer) return source.deviceType == IMDT_KEYBOARD;
    return source.deviceType == IMDT_MOUSE || source.deviceType == IMDT_TOUCH ||
           source.deviceType == IMDT_PEN || source.deviceType == IMDT_TOUCHPAD;
}

constexpr int ID_REVIEW_READ = 6001, ID_REVIEW_REJECT = 6002, ID_REVIEW_STOP = 6003, ID_REVIEW_APPROVE = 6004;

bool reviewMatches(UiEngine* e) {
    return e && e->reviewHwnd && e->pillVisible.load() && e->pillState == 4 &&
           !e->reviewId.empty() && e->confirmId == e->reviewId;
}

void publishReviewRect(UiEngine* e) {
    RECT rect{};
    const bool shown = e && e->reviewHwnd && IsWindowVisible(e->reviewHwnd) && GetWindowRect(e->reviewHwnd, &rect);
    if (!e) return;
    std::lock_guard<std::mutex> lock(e->reviewRectMutex);
    e->reviewScreenRect = shown ? rect : RECT{};
    e->reviewShown.store(shown);
}

void closeConfirmationReview(UiEngine* e) {
    if (!e) return;
    e->reviewShown.store(false);
    { std::lock_guard<std::mutex> lock(e->reviewRectMutex); e->reviewScreenRect = {}; }
    HWND hwnd = e->reviewHwnd;
    HFONT font = e->reviewFont;
    e->reviewHwnd = e->reviewLabel = e->reviewText = nullptr;
    e->reviewReject = e->reviewStop = e->reviewApprove = nullptr;
    e->reviewFont = nullptr;
    e->reviewId.clear(); e->reviewPressId.clear(); e->reviewContent.clear();
    if (hwnd) DestroyWindow(hwnd);
    // Children have released the font before its last reference is discarded.
    if (font) DeleteObject(font);
}

void updateConfirmationReview(UiEngine* e) {
    if (!reviewMatches(e) || !e->reviewText) return;
    const std::string& risk = e->confirmRisk;
    // Live decision language is frozen at presentation (confirmLanguage);
    // an ACK during the decision applies to the next one, so consent
    // wording never moves under the pointer/keyboard.
    const int lang = e->confirmLanguage;
    const wchar_t* riskText = risk == "blocked" ? uiTextFor("d552e8fe73224192",lang) : risk == "high" ? uiTextFor("85e2adef7edee9e0",lang) :
        risk == "medium" ? uiTextFor("151c296c50988948",lang) : risk == "low" ? uiTextFor("2914b0d82363c15e",lang) :
        risk == "none" ? uiTextFor("496a53a0f11e2a18",lang) : uiTextFor("9c2542a2015f0380",lang);
    std::wstring content;
    content.append(uiTextFor("3568bef5d7c6a020",lang)); // carries trailing breaks
    content.append(wideFromUtf8(e->confirmSummary));
    content.append(uiTextFor("5dde919c97fe4651",lang)); // carries leading breaks
    content.append(riskText);
    const auto hint = wideFromUtf8(e->confirmHint.empty() ? e->confirmInvitation : e->confirmHint);
    if (!hint.empty()) { content.append(L"\r\n\r\n"); content.append(hint); }
    content.append(uiTextFor("31125db584d668eb",lang)); // carries leading breaks
    content.append(uiTextFor("fab08f9d64c8c19c",lang));
    content.append(uiTextFor("2ed6bd708fa55fe8",lang));
    // Normalise line endings for the standard multiline EDIT control.
    std::wstring normalized;
    normalized.reserve(content.size());
    for (size_t i=0;i<content.size();++i) {
        if (content[i] == L'\r' || content[i] == L'\n') {
            if (content[i] == L'\r' && i+1<content.size() && content[i+1] == L'\n') ++i;
            normalized += L"\r\n";
        } else normalized += content[i];
    }
    if (normalized == e->reviewContent) return;
    e->reviewPressId.clear(); // The user must see the current wording before a new gesture.
    // A blank or truncated private review must not be a second approval route.
    if (normalized.size() > 100000 || !SetWindowTextW(e->reviewText, normalized.c_str())) {
        closeConfirmationReview(e); return;
    }
    std::wstring displayed(normalized.size()+1,L'\0');
    const int copied = GetWindowTextW(e->reviewText,displayed.data(),static_cast<int>(displayed.size()));
    if (copied < 0 || static_cast<size_t>(copied) != normalized.size() ||
        displayed.compare(0,static_cast<size_t>(copied),normalized) != 0) {
        closeConfirmationReview(e); return;
    }
    // Do not reset the screen reader's reading position on every countdown tick.
    e->reviewContent = std::move(normalized);
    SendMessageW(e->reviewText, EM_SETSEL, 0, 0);
    SendMessageW(e->reviewText, EM_SCROLLCARET, 0, 0);
    NotifyWinEvent(EVENT_OBJECT_VALUECHANGE,e->reviewText,OBJID_CLIENT,CHILDID_SELF);
}

void relayoutConfirmationReview(UiEngine* e, bool fontChanged) {
    HWND hwnd = e->reviewHwnd;
    if (!hwnd) return;
    e->reviewPressId.clear(); // A press on a different geometry cannot approve the resized view.
    RECT rc{}; GetClientRect(hwnd,&rc);
    const int pad = S(hwnd,16), gap = S(hwnd,8), bh = S(hwnd,34), labelH = S(hwnd,26);
    const int w = max(1,rc.right-rc.left), h = max(1,rc.bottom-rc.top);
    const int buttonY = max(pad+labelH+gap,h-pad-bh);
    if (fontChanged) {
        HFONT next = makeFont(hwnd,15,FW_NORMAL);
        if (next) {
            for (HWND child : {e->reviewLabel,e->reviewText,e->reviewReject,e->reviewStop,e->reviewApprove})
                if (child) SendMessageW(child,WM_SETFONT,reinterpret_cast<WPARAM>(next),TRUE);
            if (e->reviewFont) DeleteObject(e->reviewFont);
            e->reviewFont = next;
        }
    }
    // Measured ideal widths (BCM_GETIDEALSIZE); extra space distributed,
    // order/tab/focus preserved. Approve fails closed if its ideal width
    // cannot fit.
    auto ideal = [&](HWND button) {
        SIZE size{};
        if (button && SendMessageW(button,BCM_GETIDEALSIZE,0,
                                   reinterpret_cast<LPARAM>(&size)) && size.cx > 0)
            return static_cast<int>(size.cx) + S(hwnd,8);
        return S(hwnd,96);
    };
    const int avail = max(1,w-2*pad-2*gap);
    int widths[3] = {ideal(e->reviewReject),ideal(e->reviewStop),ideal(e->reviewApprove)};
    const int idealSum = widths[0]+widths[1]+widths[2];
    if (idealSum < avail) {
        const int extra = (avail-idealSum)/3;
        widths[0]+=extra; widths[1]+=extra; widths[2]=avail-widths[0]-widths[1];
    } else if (idealSum > avail) {
        widths[0]=max(1,widths[0]*avail/idealSum);
        widths[1]=max(1,widths[1]*avail/idealSum);
        widths[2]=max(1,avail-widths[0]-widths[1]);
    }
    if (e->reviewLabel) MoveWindow(e->reviewLabel,pad,pad,max(1,w-2*pad),labelH,TRUE);
    const bool textPlaced = e->reviewText && MoveWindow(e->reviewText,pad,pad+labelH,max(1,w-2*pad),
        max(1,buttonY-pad-labelH-gap),TRUE);
    if (e->reviewReject) MoveWindow(e->reviewReject,pad,buttonY,widths[0],bh,TRUE);
    if (e->reviewStop) MoveWindow(e->reviewStop,pad+widths[0]+gap,buttonY,widths[1],bh,TRUE);
    if (e->reviewApprove) {
        const bool buttonPlaced = MoveWindow(e->reviewApprove,pad+widths[0]+gap+widths[1]+gap,buttonY,widths[2],bh,TRUE);
        EnableWindow(e->reviewApprove, textPlaced && buttonPlaced && e->confirmRisk != "blocked" &&
            buttonY-pad-labelH-gap >= S(hwnd,48) && widths[2] >= ideal(e->reviewApprove) &&
            widths[2] >= S(hwnd,72));
    }
    publishReviewRect(e);
}

bool reviewContentIntact(UiEngine* e) {
    if (!reviewMatches(e) || !e->reviewText || !IsWindowVisible(e->reviewText) ||
        e->reviewContent.empty() || e->reviewContent.size() > 100000 || e->confirmRisk == "blocked") return false;
    std::wstring displayed(e->reviewContent.size()+2,L'\0');
    const int count = GetWindowTextW(e->reviewText,displayed.data(),static_cast<int>(displayed.size()));
    return count >= 0 && static_cast<size_t>(count) == e->reviewContent.size() &&
        displayed.compare(0,static_cast<size_t>(count),e->reviewContent) == 0;
}

LRESULT CALLBACK reviewApproveProc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp,UINT_PTR subclass,DWORD_PTR ref) {
    UiEngine* e = reinterpret_cast<UiEngine*>(ref);
    if (msg == WM_NCDESTROY) {
        RemoveWindowSubclass(hwnd,reviewApproveProc,subclass);
        return DefSubclassProc(hwnd,msg,wp,lp);
    }
    if (!reviewMatches(e) || hwnd != e->reviewApprove) return DefSubclassProc(hwnd,msg,wp,lp);
    if (!IsWindowEnabled(hwnd) || !IsWindowVisible(e->reviewHwnd) || e->reviewContent.empty()) {
        if (msg == BM_CLICK || msg == WM_LBUTTONDOWN || msg == WM_LBUTTONUP ||
            msg == WM_LBUTTONDBLCLK || msg == WM_KEYDOWN || msg == WM_KEYUP) return 0;
    }
    switch (msg) {
    case BM_CLICK: return 0;
    case WM_KEYDOWN:
        if (wp == VK_RETURN || wp == VK_SPACE) {
            if (!(static_cast<ULONG_PTR>(lp) & (1ULL<<30)) && GetFocus() == hwnd &&
                GetForegroundWindow() == e->reviewHwnd && approvalMessageSourceAllowed(false) &&
                !(GetKeyState(VK_CONTROL)&0x8000) && !(GetKeyState(VK_MENU)&0x8000) && reviewContentIntact(e)) {
                finishPillDecision(e,2);
            }
            return 0;
        }
        break;
    case WM_KEYUP:
    case WM_CHAR:
        if (wp == VK_RETURN || wp == VK_SPACE) return 0;
        break;
    case WM_LBUTTONDOWN:
    case WM_LBUTTONDBLCLK:
        e->reviewPressId.clear();
        if (!approvalMessageSourceAllowed(true)) return 0;
        e->reviewPressId = e->reviewId;
        break;
    case WM_LBUTTONUP: {
        RECT client{}; GetClientRect(hwnd,&client);
        POINT pt{GET_X_LPARAM(lp),GET_Y_LPARAM(lp)};
        const bool same = e->reviewPressId == e->reviewId;
        e->reviewPressId.clear();
        if (same && GetForegroundWindow() == e->reviewHwnd && PtInRect(&client,pt) &&
            GetCapture() == hwnd && approvalMessageSourceAllowed(true) && reviewContentIntact(e)) {
            finishPillDecision(e,2);
            return 0;
        }
        break;
    }
    case WM_CANCELMODE:
    case WM_CAPTURECHANGED:
    case WM_KILLFOCUS:
        e->reviewPressId.clear(); break;
    }
    return DefSubclassProc(hwnd,msg,wp,lp);
}

LRESULT CALLBACK confirmationReviewProc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp) {
    UiEngine* e = g_engine;
    if (!e || hwnd != e->reviewHwnd) return DefWindowProcW(hwnd,msg,wp,lp);
    switch (msg) {
    case WM_COMMAND:
        if (!reviewMatches(e)) return 0;
        // The only approving route is the validated button subclass above.
        if (LOWORD(wp) == ID_REVIEW_APPROVE) return 0;
        if (LOWORD(wp) == IDCANCEL || (LOWORD(wp) == ID_REVIEW_REJECT && reinterpret_cast<HWND>(lp) == e->reviewReject))
            finishPillDecision(e,3);
        else if (LOWORD(wp) == ID_REVIEW_STOP && reinterpret_cast<HWND>(lp) == e->reviewStop) {
            finishPillDecision(e,3);
            fireAction(e,1,"");
        }
        return 0;
    case WM_CLOSE:
        if (reviewMatches(e)) finishPillDecision(e,3);
        else closeConfirmationReview(e);
        return 0;
    case WM_MOVE:
    case WM_SHOWWINDOW:
        publishReviewRect(e); break;
    case WM_SIZE:
        relayoutConfirmationReview(e,false); return 0;
    case WM_GETMINMAXINFO: {
        auto* info = reinterpret_cast<MINMAXINFO*>(lp);
        const RECT work = monitorWorkArea(activeMonitor(hwnd));
        if (info) {
            int idealSum = 0;
            for (HWND button : {e->reviewReject,e->reviewStop,e->reviewApprove}) {
                SIZE size{};
                idealSum += button && SendMessageW(button,BCM_GETIDEALSIZE,0,
                    reinterpret_cast<LPARAM>(&size)) && size.cx > 0
                    ? static_cast<int>(size.cx) + S(hwnd,8) : S(hwnd,96);
            }
            info->ptMinTrackSize.x = min(max(S(hwnd,440),idealSum+S(hwnd,48)),
                                         static_cast<int>(work.right-work.left));
            info->ptMinTrackSize.y = min(S(hwnd,300),work.bottom-work.top);
        }
        return 0;
    }
    case WM_DPICHANGED: {
        const RECT* suggested = reinterpret_cast<const RECT*>(lp);
        if (suggested) SetWindowPos(hwnd,nullptr,suggested->left,suggested->top,
            suggested->right-suggested->left,suggested->bottom-suggested->top,SWP_NOACTIVATE | SWP_NOZORDER);
        relayoutConfirmationReview(e,true); return 0;
    }
    }
    return DefWindowProcW(hwnd,msg,wp,lp);
}

bool showConfirmationReview(UiEngine* e) {
    if (!e || e->stopRequested.load() || !e->pillVisible.load() || e->pillState != 4 ||
        e->confirmId.empty() || !e->confirmDeadline || GetTickCount64() >= e->confirmDeadline) return false;
    if (reviewMatches(e)) {
        updateConfirmationReview(e);
        if (!reviewMatches(e)) return false;
        ShowWindow(e->reviewHwnd,SW_RESTORE);
        SetForegroundWindow(e->reviewHwnd);
        SetFocus(e->reviewText);
        return true;
    }
    closeConfirmationReview(e);
    HINSTANCE inst = GetModuleHandleW(nullptr);
    WNDCLASSEXW wc{}; wc.cbSize = sizeof(wc); wc.hInstance = inst;
    wc.lpfnWndProc = confirmationReviewProc; wc.lpszClassName = L"LumiereConfirmationReview";
    wc.hbrBackground = GetSysColorBrush(COLOR_WINDOW); wc.hCursor = LoadCursorW(nullptr,reinterpret_cast<LPCWSTR>(IDC_ARROW));
    RegisterClassExW(&wc);
    const RECT work = monitorWorkArea(e->confirmMonitor);
    e->reviewHwnd = CreateWindowExW(WS_EX_APPWINDOW | WS_EX_CONTROLPARENT | WS_EX_TOPMOST,
        wc.lpszClassName,uiTextFor("bc64d58807078df6",e->confirmLanguage),
        WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_THICKFRAME,
        work.left+16,work.top+16,440,340,nullptr,nullptr,inst,nullptr);
    HWND hwnd = e->reviewHwnd;
    if (!hwnd) return false;
    // Do not mirror private text in a window that cannot be excluded from capture.
    if (!SetWindowDisplayAffinity(hwnd,WDA_EXCLUDEFROMCAPTURE)) { closeConfirmationReview(e); return false; }
    e->reviewId = e->confirmId;
    if (e->trayIconHandle) {
        SendMessageW(hwnd,WM_SETICON,ICON_SMALL,reinterpret_cast<LPARAM>(e->trayIconHandle));
        SendMessageW(hwnd,WM_SETICON,ICON_BIG,reinterpret_cast<LPARAM>(e->trayIconHandle));
    }
    auto child = [&](const wchar_t* cls,const wchar_t* name,DWORD style,DWORD ex,int id) {
        return CreateWindowExW(ex,cls,name,WS_CHILD | WS_VISIBLE | style,0,0,1,1,
            hwnd,reinterpret_cast<HMENU>(static_cast<INT_PTR>(id)),inst,nullptr);
    };
    e->reviewLabel = child(L"STATIC",uiTextFor("6190be8182f83794",e->confirmLanguage),SS_LEFT,0,-1);
    e->reviewText = child(L"EDIT",L"",WS_TABSTOP | WS_VSCROLL | ES_MULTILINE | ES_AUTOVSCROLL | ES_READONLY,
        WS_EX_CLIENTEDGE,ID_REVIEW_READ);
    e->reviewReject = child(L"BUTTON",uiTextFor("5dad15812a032d11",e->confirmLanguage),WS_TABSTOP | BS_PUSHBUTTON,0,ID_REVIEW_REJECT);
    e->reviewStop = child(L"BUTTON",uiTextFor("e0e6c06085d08888",e->confirmLanguage),WS_TABSTOP | BS_PUSHBUTTON,0,ID_REVIEW_STOP);
    e->reviewApprove = child(L"BUTTON",uiTextFor("c764f8c3621fb0ab",e->confirmLanguage),WS_TABSTOP | BS_PUSHBUTTON,0,ID_REVIEW_APPROVE);
    if (!e->reviewLabel || !e->reviewText || !e->reviewReject || !e->reviewStop || !e->reviewApprove ||
        !SetWindowSubclass(e->reviewApprove,reviewApproveProc,4,reinterpret_cast<DWORD_PTR>(e))) {
        closeConfirmationReview(e); return false;
    }
    SendMessageW(e->reviewText,EM_SETLIMITTEXT,100000,0);
    // Size and position in the actual monitor DPI before revealing the private text.
    const int w = min(S(hwnd,560),work.right-work.left), h = min(S(hwnd,390),work.bottom-work.top);
    SetWindowPos(hwnd,HWND_TOPMOST,work.left+(work.right-work.left-w)/2,work.top+(work.bottom-work.top-h)/2,
        w,h,SWP_NOACTIVATE);
    relayoutConfirmationReview(e,true);
    updateConfirmationReview(e);
    if (!reviewMatches(e) || e->reviewHwnd != hwnd) return false;
    ShowWindow(hwnd,SW_SHOW);
    SetForegroundWindow(hwnd);
    SetFocus(e->reviewText); // Never make Approve the default/focused action upon opening.
    publishReviewRect(e);
    return true;
}

// ---------------------------------------------------------------------------
// Isolated native training preview, explicitly launched by the tray menu.
// Do not dispatch any real action from these controls. They only read/close.
// ---------------------------------------------------------------------------
constexpr int ID_TRAINING_READ = 6101, ID_TRAINING_CLOSE = 6102;

bool trainingCanOpen(UiEngine* e) {
    return e && e->enableShell && e->sessionAvailable && !e->stopRequested.load() &&
        e->pillState == 0 && !e->queuedConfirmations.load() && !e->reviewHwnd;
}

void trainingNotice(UiEngine* e, bool busy) {
    if (!e || !e->trayAdded || !hostWindow(e)) return;
    NOTIFYICONDATAW nid{}; nid.cbSize = sizeof(nid); nid.hWnd = hostWindow(e); nid.uID = 1;
    nid.uFlags = NIF_INFO; nid.dwInfoFlags = NIIF_INFO | NIIF_NOSOUND;
    wcscpy_s(nid.szInfoTitle,uiText("a4e9d9670e9bc653"));
    wcscpy_s(nid.szInfo,busy ? uiText("2889f3454a773abe")
                                 : uiText("f5b663edf82208d2"));
    Shell_NotifyIconW(NIM_MODIFY,&nid);
}

void closeTrainingPreview(UiEngine* e) {
    if (!e) return;
    e->trainingRequested = false; // Invalidate a preview still in flight; never revive on a late reply.
    e->trainingDeadline = 0;
    if (hostWindow(e)) KillTimer(hostWindow(e),IDT_TRAINING_WAIT);
    HWND hwnd = e->trainingHwnd;
    HFONT font = e->trainingFont;
    e->trainingHwnd = e->trainingLabel = e->trainingText = e->trainingClose = nullptr;
    e->trainingFont = nullptr;
    if (hwnd) DestroyWindow(hwnd);
    if (font) DeleteObject(font);
}

void requestTrainingPreview(UiEngine* e,const char* scenario) {
    if (!scenario || (std::strcmp(scenario,"text") && std::strcmp(scenario,"navigation") &&
        std::strcmp(scenario,"sensitive"))) return;
    if (!trainingCanOpen(e)) { trainingNotice(e,true); return; }
    if (e->trainingRequested) return;
    // Each selection is a new fixed example; close only the previous training HWND.
    closeTrainingPreview(e);
    if (e->trainingRequestSerial == ~static_cast<ULONGLONG>(0)) { trainingNotice(e,false); return; }
    ++e->trainingRequestSerial;
    e->trainingRequested = true;
    e->trainingDeadline = GetTickCount64() + 10000;
    if (!SetTimer(hostWindow(e),IDT_TRAINING_WAIT,10000,nullptr)) {
        closeTrainingPreview(e); trainingNotice(e,false); return;
    }
    // Only the explicit preview nonce and fixed scenario, never real confirmation IDs, text or commands.
    const std::string request=std::to_string(e->trainingRequestSerial)+":"+scenario;
    fireAction(e,13,request.c_str());
}

void relayoutTrainingPreview(UiEngine* e, bool fontChanged) {
    HWND hwnd = e->trainingHwnd; if (!hwnd) return;
    RECT rc{}; GetClientRect(hwnd,&rc);
    const int pad = S(hwnd,16), labelH = S(hwnd,26), gap = S(hwnd,8), buttonH = S(hwnd,34);
    const int w = max(1,rc.right-rc.left), h = max(1,rc.bottom-rc.top);
    const int y = max(pad+labelH+gap,h-pad-buttonH);
    if (fontChanged) {
        HFONT next = makeFont(hwnd,15,FW_NORMAL);
        if (next) {
            for (HWND child : {e->trainingLabel,e->trainingText,e->trainingClose})
                if (child) SendMessageW(child,WM_SETFONT,reinterpret_cast<WPARAM>(next),TRUE);
            if (e->trainingFont) DeleteObject(e->trainingFont);
            e->trainingFont = next;
        }
    }
    if (e->trainingLabel) MoveWindow(e->trainingLabel,pad,pad,max(1,w-2*pad),labelH,TRUE);
    if (e->trainingText) MoveWindow(e->trainingText,pad,pad+labelH,max(1,w-2*pad),max(1,y-pad-labelH-gap),TRUE);
    if (e->trainingClose) {
        SIZE size{};
        const int closeW = SendMessageW(e->trainingClose,BCM_GETIDEALSIZE,0,
                reinterpret_cast<LPARAM>(&size)) && size.cx > 0
            ? max(S(hwnd,110),static_cast<int>(size.cx)+S(hwnd,8)) : S(hwnd,110);
        MoveWindow(e->trainingClose,max(pad,w-pad-closeW),y,min(closeW,max(1,w-2*pad)),buttonH,TRUE);
    }
}

LRESULT CALLBACK trainingPreviewProc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp) {
    UiEngine* e = g_engine;
    if (!e || e->trainingHwnd != hwnd) return DefWindowProcW(hwnd,msg,wp,lp);
    switch (msg) {
    case WM_COMMAND:
        if (LOWORD(wp) == IDCANCEL || (LOWORD(wp) == ID_TRAINING_CLOSE && reinterpret_cast<HWND>(lp) == e->trainingClose))
            closeTrainingPreview(e);
        return 0;
    case WM_CLOSE: closeTrainingPreview(e); return 0;
    case WM_SIZE: relayoutTrainingPreview(e,false); return 0;
    case WM_DPICHANGED: {
        const RECT* suggested = reinterpret_cast<const RECT*>(lp);
        if (suggested) SetWindowPos(hwnd,nullptr,suggested->left,suggested->top,
            suggested->right-suggested->left,suggested->bottom-suggested->top,SWP_NOACTIVATE | SWP_NOZORDER);
        relayoutTrainingPreview(e,true); return 0;
    }
    case WM_GETMINMAXINFO: {
        auto* info = reinterpret_cast<MINMAXINFO*>(lp);
        const RECT work = monitorWorkArea(activeMonitor(hwnd));
        if (info) {
            info->ptMinTrackSize.x = min(S(hwnd,400),work.right-work.left);
            info->ptMinTrackSize.y = min(S(hwnd,230),work.bottom-work.top);
        }
        return 0;
    }
    }
    return DefWindowProcW(hwnd,msg,wp,lp);
}

void showTrainingPreview(UiEngine* e, const std::string& requestId, const std::string& text, bool isPreview) {
    if (!e || !e->trainingRequested || requestId!=std::to_string(e->trainingRequestSerial)) return;
    if (!e->trainingDeadline || GetTickCount64() >= e->trainingDeadline) {
        closeTrainingPreview(e); trainingNotice(e,false); return;
    }
    // Consume this one explicitly requested delivery. A refused or busy request
    // must not steal focus while a real target/scope is being established.
    if (!isPreview || !trainingCanOpen(e)) { closeTrainingPreview(e); trainingNotice(e,true); return; }
    closeTrainingPreview(e);
    if (text.empty() || text.size() > 32768) return;
    HINSTANCE inst = GetModuleHandleW(nullptr);
    WNDCLASSEXW wc{}; wc.cbSize = sizeof(wc); wc.hInstance = inst;
    wc.lpfnWndProc = trainingPreviewProc; wc.lpszClassName = L"LumiereTrainingPreview";
    wc.hbrBackground = GetSysColorBrush(COLOR_WINDOW); wc.hCursor = LoadCursorW(nullptr,reinterpret_cast<LPCWSTR>(IDC_ARROW));
    RegisterClassExW(&wc);
    const RECT work = monitorWorkArea(activeMonitor());
    e->trainingHwnd = CreateWindowExW(WS_EX_APPWINDOW | WS_EX_CONTROLPARENT,
        wc.lpszClassName,uiText("5152d693ac90538f"),
        WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_THICKFRAME,
        work.left+16,work.top+16,480,350,nullptr,nullptr,inst,nullptr);
    HWND hwnd = e->trainingHwnd;
    if (!hwnd) return;
    if (e->trayIconHandle) {
        SendMessageW(hwnd,WM_SETICON,ICON_SMALL,reinterpret_cast<LPARAM>(e->trayIconHandle));
        SendMessageW(hwnd,WM_SETICON,ICON_BIG,reinterpret_cast<LPARAM>(e->trayIconHandle));
    }
    auto child = [&](const wchar_t* cls,const wchar_t* name,DWORD style,DWORD ex,int id) {
        return CreateWindowExW(ex,cls,name,WS_CHILD | WS_VISIBLE | style,0,0,1,1,
            hwnd,reinterpret_cast<HMENU>(static_cast<INT_PTR>(id)),inst,nullptr);
    };
    e->trainingLabel = child(L"STATIC",uiText("201cd613a6cb88dc"),SS_LEFT,0,-1);
    e->trainingText = child(L"EDIT",L"",WS_TABSTOP | WS_VSCROLL | ES_MULTILINE | ES_AUTOVSCROLL | ES_READONLY,
        WS_EX_CLIENTEDGE,ID_TRAINING_READ);
    e->trainingClose = child(L"BUTTON",uiText("a561c60a444c3afe"),WS_TABSTOP | BS_PUSHBUTTON,0,ID_TRAINING_CLOSE);
    if (!e->trainingLabel || !e->trainingText || !e->trainingClose) { closeTrainingPreview(e); return; }
    const auto decoded = wideFromUtf8(text);
    std::wstring content;
    for (size_t i=0;i<decoded.size();++i) {
        if (decoded[i] == L'\r' || decoded[i] == L'\n') {
            if (decoded[i] == L'\r' && i+1<decoded.size() && decoded[i+1] == L'\n') ++i;
            content += L"\r\n";
        } else content += decoded[i];
    }
    if (content.empty() || !SetWindowTextW(e->trainingText,content.c_str())) { closeTrainingPreview(e); return; }
    const int w = min(S(hwnd,570),work.right-work.left), h = min(S(hwnd,420),work.bottom-work.top);
    SetWindowPos(hwnd,nullptr,work.left+(work.right-work.left-w)/2,work.top+(work.bottom-work.top-h)/2,
        w,h,SWP_NOACTIVATE | SWP_NOZORDER);
    relayoutTrainingPreview(e,true);
    if (!trainingCanOpen(e)) { closeTrainingPreview(e); return; }
    ShowWindow(hwnd,SW_SHOW);
    SetForegroundWindow(hwnd);
    SetFocus(e->trainingText);
    SendMessageW(e->trainingText,EM_SETSEL,0,0);
}

LRESULT CALLBACK pillProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    UiEngine* e = g_engine;
    switch (msg) {
    case WM_MOUSEACTIVATE:
        return MA_NOACTIVATE;
    case WM_MOUSEMOVE: {
        if (!e || !e->pillVisible.load()) break;
        int x = GET_X_LPARAM(lParam), y = GET_Y_LPARAM(lParam);
        e->pillGesture.track(x,y);
        int hit = 0;
        {
            std::lock_guard<std::mutex> lock(e->pillRectMutex);
            auto inside = [&](const RECT& rc) {
                return rc.left > 0 && x >= rc.left && x < rc.right && y >= rc.top && y < rc.bottom;
            };
            if (inside(e->pillApproveRectLocal)) hit = 2;
            else if (inside(e->pillDenyRectLocal)) hit = 3;
            else if (inside(e->pillStopRectLocal)) hit = 1;
        }
        if (hit != e->pillHoverButton) {
            e->pillHoverButton = hit;
            renderPill(e);
        }
        TRACKMOUSEEVENT tme{sizeof(tme), TME_LEAVE, hwnd, 0};
        TrackMouseEvent(&tme);
        return 0;
    }
    case WM_MOUSELEAVE:
        if (e) e->pillGesture.cancel();
        if (e && e->pillVisible.load() && e->pillHoverButton != 0) {
            e->pillHoverButton = 0;
            renderPill(e);
        }
        return 0;
    case WM_SETCURSOR:
        if (e && e->pillHoverButton != 0) {
            SetCursor(LoadCursorW(nullptr, reinterpret_cast<LPCWSTR>(IDC_HAND)));
            return TRUE;
        }
        break;
    case WM_LBUTTONDOWN:
    case WM_LBUTTONUP: {
        if (!e) break;
        const int x=GET_X_LPARAM(lParam), y=GET_Y_LPARAM(lParam);
        const bool down=msg==WM_LBUTTONDOWN;
        if (down && e->pillVisible.load() && e->pillState!=4) {
            // Stop interrupts on press, independently of confirmation/capture/approval.
            if (pillBox(e->pillStopRectLocal).contains(x,y)) fireAction(e,1,"");
            else if (e->pillHolding) hidePill(e);
            return 0;
        }
        RECT actual{}; int device=0;
        const bool live=e->pillVisible.load() && IsWindowVisible(hwnd) && e->sessionAvailable &&
            !e->queuedConfirmations.load() && e->pillState==4 && !e->confirmId.empty() &&
            e->confirmDeadline && GetTickCount64()<e->confirmDeadline && GetWindowRect(hwnd,&actual) &&
            e->pillGesture.matchesBounds(pillBox(actual));
        if (!approvalMessageSourceAllowed(true,&device)) device=0; // the helper gates approval, not refusal
        // Capture routes button-up to us even if another window has covered the button.
        // This layered pill has no child controls; require its actual surfaced HWND for approval.
        POINT screen{x,y};
        const bool surfaceOwned=live && ClientToScreen(hwnd,&screen) && WindowFromPoint(screen)==hwnd;
        const DWORD stamp=static_cast<DWORD>(GetMessageTime());
        if (down) {
            const HWND owner=GetCapture();
            if (live && (!owner || owner==hwnd) && e->pillGesture.begin(e->confirmId,x,y,device,surfaceOwned,stamp)) {
                SetCapture(hwnd);
                if (GetCapture()!=hwnd) e->pillGesture.cancel();
                // Capture notification is synchronous and may have invalidated this generation.
                else if (!e->pillGesture.armed()) ReleaseCapture();
            } else e->pillGesture.cancel();
        } else {
            const bool captured=GetCapture()==hwnd;
            const int action=(live && captured) ? e->pillGesture.finish(e->confirmId,x,y,device,surfaceOwned,stamp) : 0;
            e->pillGesture.cancel();
            // The keyed decision is consumed before any reentrant capture change.
            // hidePill releases the capture only after this call snapshots the ID.
            if (action) finishPillDecision(e,action);
            else if (captured) ReleaseCapture();
        }
        return 0;
    }
    case WM_WINDOWPOSCHANGED:
        if (e && e->pillVisible.load()) {
            RECT actual{};
            if (!GetWindowRect(hwnd,&actual) || !e->pillGesture.matchesBounds(pillBox(actual)))
                invalidatePillPresentation(e);
        }
        break;
    case WM_SHOWWINDOW:
        if (e && !wParam) invalidatePillPresentation(e);
        break;
    case WM_CAPTURECHANGED:
        if (e) e->pillGesture.cancel();
        break;
    case WM_CANCELMODE:
    case WM_KILLFOCUS:
        if (e) invalidatePillPresentation(e);
        break;
    case WM_DPICHANGED:
        if (e) invalidatePillPresentation(e);
        // Recompute after Win32 finishes the monitor transition; never publish
        // a nested bitmap while UpdateLayeredWindow is still moving the HWND.
        if (e) postCommand(e, [e] { if (e->pillVisible.load()) renderPill(e); });
        return 0;
    case WM_TIMER:
        if (wParam == IDT_INPUT_BACK && e) {
            KillTimer(hwnd, IDT_INPUT_BACK);
            setInputThrough(e, false);
            return 0;
        }
        if (wParam == IDT_PILL_READ && e) {
            if (e->pillState != 4 && e->readUntil && GetTickCount64() >= e->readUntil) hidePill(e);
            return 0;
        }
        if (wParam == IDT_PILL_ANIM && e) {
            if (!e->pillVisible.load()) return 0;
            e->pillAnimPhase++;
            if (e->pillState == 4) {
                const ULONGLONG now = GetTickCount64();
                if (now >= e->confirmDeadline) { finishPillDecision(e, 3); return 0; }
                e->confirmRemaining = static_cast<int>((e->confirmDeadline - now + 999) / 1000);
            }
            if (e->animatePill || e->pillState == 4) renderPill(e);
            return 0;
        }
        break;
    case WM_DESTROY:
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

LRESULT CALLBACK answerProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    UiEngine* e = g_engine;
    if (!e) return DefWindowProcW(hwnd, msg, wParam, lParam);
    switch (msg) {
    case WM_DPICHANGED:
        // A layered-window position change can reenter this callback.
        // Recompute after the move; never use its suggested activating resize.
        postCommand(e,[e] { if (e->answerVisible && e->sessionAvailable) renderAnswer(e); });
        return 0;
    case WM_GETTEXTLENGTH:
    case WM_GETTEXT: {
        // On-demand inspection of the currently visible, redacted answer only;
        // never put private text in a stored window title or a history. No focus
        // change, unsolicited speech, clipboard or synthetic key is involved.
        const bool available=replyInspectionIsCurrent(e,hwnd);
        const auto text=available ? wideFromUtf8(e->answerText) : std::wstring{};
        if (msg==WM_GETTEXTLENGTH) return static_cast<LRESULT>(text.size());
        if (!lParam || !wParam) return 0;
        const auto count=lumiere_reply_reading::textCopyLength(text.data(),text.size(),static_cast<size_t>(wParam));
        auto* dest=reinterpret_cast<wchar_t*>(lParam);
        if (count) std::copy_n(text.data(),count,dest);
        dest[count]=L'\0'; return static_cast<LRESULT>(count);
    }
    case WM_MOUSEACTIVATE:
        return MA_NOACTIVATE;
    case WM_LBUTTONDOWN:
    case WM_RBUTTONDOWN:
        // While it is being written the next words would only bring it back.
        if (e->answerComplete) { e->suppressedAnswerEpoch=e->answerEpoch.load(); hideAnswer(e); }
        return 0;
    case WM_MOUSEWHEEL: {
        if (!replyCanRender(e)) return 0;
        e->answerAutoScroll = false;
        int delta = GET_WHEEL_DELTA_WPARAM(wParam);
        int line = max(1, S(hwnd, 24));
        e->answerScroll -= MulDiv(delta, line, WHEEL_DELTA);
        int maxScroll = max(0, e->answerContentHeight - e->answerViewportHeight);
        e->answerScroll = min(max(0, e->answerScroll), maxScroll);
        renderAnswer(e);
        return 0;
    }
    case WM_TIMER:
        if (wParam == IDT_ANSWER_READ) {
            if (e->answerReadUntil && GetTickCount64() >= e->answerReadUntil) {
                e->suppressedAnswerEpoch=e->answerEpoch.load(); hideAnswer(e);
            }
            return 0;
        }
        break;
    case WM_DESTROY:
        if (e->answerHwnd == hwnd) {
            e->answerHwnd = nullptr;
            hideAnswer(e); // do not retain an inaccessible view or stale hit bounds
        }
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

LRESULT CALLBACK overlayProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    UiEngine* e = g_engine;
    switch (msg) {
    case WM_DPICHANGED:
        if (!e || hwnd != e->pointerHwnd) break;
        // UpdateLayeredWindow may be in progress. Never apply the suggested rectangle:
        // the intended physical point, not the previous window bounds, owns the centre.
        if (e->ptrMode && IsWindowVisible(hwnd)) PostMessageW(hwnd, WM_APP_POINTER_DPI, 0, 0);
        return 0;
    case WM_APP_POINTER_DPI:
        if (e && hwnd == e->pointerHwnd && e->ptrMode && IsWindowVisible(hwnd)) renderPointer(e);
        return 0;
    case WM_TIMER:
        if (!e) break;
        if (wParam == IDT_LOCAL_GUIDE && hwnd == e->highlightHwnd) {
            lumiere_guide_scope still{};
            if (e->shownGuide && (GetTickCount64() >= e->guideExpiresAt ||
                !lumiere_win_ui_guide_scope(e, e->shownGuide, &still) || !e->sessionAvailable ||
                e->pillState != 0 || e->queuedConfirmations.load() || e->invocationShown)) hideLocalGuide(e);
            return 0;
        }
        if (wParam == IDT_HIGHLIGHT_PULSE) {
            if (!e->animatePill || !e->hlVisible) return 0;
            e->hlPhase++;
            renderHighlight(e);
            return 0;
        }
        if (wParam == IDT_POINTER_PULSE) {
            if (!e->animatePill || e->ptrMode == 0) return 0;
            e->ptrPhase++;
            renderPointer(e);
            return 0;
        }
        break;
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

// ---------------------------------------------------------------------------
// WTS session availability (action 16: "0" unavailable, "1" available)
// ---------------------------------------------------------------------------

void setSessionAvailable(UiEngine* e, bool available) {
    if (!e) return;
    // Do not let a WTS connect/unlock notification reopen a suspended session.
    available = available && !e->powerSuspended;
    const bool changed = !e->sessionAvailabilityKnown || e->sessionAvailable != available;
    e->sessionAvailabilityKnown = true;
    e->sessionAvailable = available;
    if (!available) { e->replyLatency.reset(); e->guideOrigin = {}; cancelSettingsPresentation(e); }
    // Fence the Swift session first. A pending question must be revoked as
    // cancelled, not interpreted as a person's decline while their session
    // is going away; any later native denial is an obsolete request ID.
    if (changed) fireAction(e, 16, available ? "1" : "0");
    if (!available) {
        fenceObjective(e);
        // Even if no Swift subscriber is alive, don't keep a reply through lock/unlock.
        retireReplyPresentation(e);
        if (e->pillState != 4 && e->pillVisible.load()) hidePill(e);
        if (e->pttWindow) DestroyWindow(e->pttWindow);
        closeMicrophoneWindow(e);
        closeTrainingPreview(e);
        if (e->pillState == 4 && !e->confirmId.empty()) finishPillDecision(e, 3);
    }
}

// WTSActive alone does not distinguish an unlocked from a locked session.
// Admit on startup/connect only when the unlocked state is known.
bool sessionKnownUnlocked(UiEngine* e) {
    if (!e->sessionIdValid) return false;
    LPWSTR buffer = nullptr;
    DWORD bytes = 0;
    if (!WTSQuerySessionInformationW(WTS_CURRENT_SERVER_HANDLE, e->sessionId,
                                     WTSSessionInfoEx, &buffer, &bytes)
        || !buffer || bytes < sizeof(WTSINFOEXW)) {
        if (buffer) WTSFreeMemory(buffer);
        return false;
    }
    const WTSINFOEXW* info = reinterpret_cast<const WTSINFOEXW*>(buffer);
    const bool unlocked = info->Level == 1
        && info->Data.WTSInfoExLevel1.SessionFlags == WTS_SESSIONSTATE_UNLOCK;
    WTSFreeMemory(buffer);
    return unlocked;
}

// Called on the UI thread with the host window existing, before ready is
// signalled. Any failure (no session id, no host, registration refused, or a
// connect state other than active) is fail-closed: action 16 "0".
void registerSessionNotifications(UiEngine* e) {
    DWORD sessionId = 0;
    e->sessionIdValid = ProcessIdToSessionId(GetCurrentProcessId(), &sessionId) != FALSE;
    if (e->sessionIdValid) e->sessionId = sessionId;
    e->wtsRegistered = e->sessionIdValid && hostWindow(e)
        && WTSRegisterSessionNotification(hostWindow(e), NOTIFY_FOR_THIS_SESSION) != FALSE;
    setSessionAvailable(e, e->wtsRegistered
        && lumiere_win_session_connect_state() == 0
        && sessionKnownUnlocked(e));
}

void handleSessionChange(UiEngine* e, WPARAM wParam, LPARAM lParam) {
    if (!e || !e->wtsRegistered || !e->sessionIdValid) return;
    // NOTIFY_FOR_THIS_SESSION should only ever name this session; anything
    // else is not ours to act on.
    if (static_cast<DWORD>(lParam) != e->sessionId) return;
    switch (wParam) {
    case WTS_SESSION_LOCK:
    case WTS_SESSION_LOGOFF:
    case WTS_CONSOLE_DISCONNECT:
    case WTS_REMOTE_DISCONNECT:
    case WTS_SESSION_TERMINATE:
        setSessionAvailable(e, false);
        break;
    case WTS_SESSION_UNLOCK:
        // This explicit notification proves the session unlocked; it must
        // also be active before new work may be admitted.
        setSessionAvailable(e, lumiere_win_session_connect_state() == 0);
        break;
    case WTS_SESSION_LOGON:
    case WTS_CONSOLE_CONNECT:
    case WTS_REMOTE_CONNECT:
        // A connect/logon is not proof of unlock. Unknown remains unavailable.
        setSessionAvailable(e, lumiere_win_session_connect_state() == 0
            && sessionKnownUnlocked(e));
        break;
    default:
        break;
    }
}

// Suspend/hibernate is independent of locking or disconnecting the WTS
// session. Route it through the same existing availability fence; a positive
// callback only re-admits a later explicit request on the Swift side.
bool handlePowerChange(UiEngine* e, WPARAM event) {
    if (!e || e->stopRequested.load()) return false;
    switch (event) {
    case PBT_APMSUSPEND:
        e->powerSuspended = true;
        setSessionAvailable(e,false);
        return true;
    case PBT_APMRESUMEAUTOMATIC:
        // Fence even if the earlier suspend notification was missed. An
        // unattended resume is not proof of presence or renewed consent.
        setSessionAvailable(e,false);
        e->powerSuspended = false;
        setSessionAvailable(e,e->wtsRegistered && lumiere_win_session_connect_state() == 0
            && sessionKnownUnlocked(e));
        return true;
    case PBT_APMRESUMESUSPEND:
        // Windows normally sends this after the automatic resume. Recheck
        // availability without retiring a freshly established generation a
        // second time if the session has already been safely re-admitted.
        e->powerSuspended = false;
        setSessionAvailable(e,e->wtsRegistered && lumiere_win_session_connect_state() == 0
            && sessionKnownUnlocked(e));
        return true;
    default:
        return false;
    }
}

LRESULT CALLBACK hostProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    UiEngine* e = g_engine;
    if (e && e->taskbarCreatedMessage && msg == e->taskbarCreatedMessage) {
        e->trayAdded = false;
        e->trayRestoreAttempts = 0;
        restoreTrayIcon(e);
        return 0;
    }
    switch (msg) {
    case WM_THEMECHANGED:
    case WM_SYSCOLORCHANGE:
    case WM_SETTINGCHANGE:
    case WM_DISPLAYCHANGE:
    case WM_DWMCOMPOSITIONCHANGED:
        if (e) {
            invalidatePillPresentation(e);
            readVisualPreferences(e);
            applySettingsOpacity(e);
            if (e->invocationShown) {
                if (e->invocationHwnd && (msg == WM_DISPLAYCHANGE ||
                    (msg == WM_SETTINGCHANGE && wParam == SPI_SETWORKAREA)))
                    positionInvocationBar(e->invocationHwnd,activeMonitor(e->invocationHwnd));
                applyInvocationAppearance(e);
            }
            // Settings controls are separate owner-drawn child HWNDs; invalidate
            // them too when entering or leaving the system contrast theme.
            if (e->settingsHwnd) RedrawWindow(e->settingsHwnd,nullptr,nullptr,
                RDW_INVALIDATE | RDW_ERASE | RDW_ALLCHILDREN);
            if (e->pillHwnd && e->pillVisible.load()) {
                const int st=e->pillState;
                if (st == 4 || (e->animatePill && (st == 1 || st == 2 || st == 3 || st == 8))) {
                    if (!SetTimer(e->pillHwnd, IDT_PILL_ANIM, 100, nullptr) && st == 4) {
                        finishPillDecision(e, 3); break;
                    }
                } else KillTimer(e->pillHwnd, IDT_PILL_ANIM);
                renderPill(e);
            }
            if (e->answerVisible) renderAnswer(e);
            if (e->highlightHwnd) {
                KillTimer(e->highlightHwnd, IDT_HIGHLIGHT_PULSE);
                if (e->hlVisible) {
                    renderHighlight(e);
                    if (e->animatePill && e->hlStyle == 2) SetTimer(e->highlightHwnd, IDT_HIGHLIGHT_PULSE, 50, nullptr);
                }
            }
            if (e->pointerHwnd) {
                KillTimer(e->pointerHwnd, IDT_POINTER_PULSE);
                // clearMarks may intentionally have hidden the pointer for this turn.
                if (IsWindowVisible(e->pointerHwnd) && e->ptrMode != 0) {
                    renderPointer(e);
                    if (e->animatePill && e->ptrMode != 1) SetTimer(e->pointerHwnd, IDT_POINTER_PULSE, 50, nullptr);
                }
            }
        }
        break;
    case WM_APP_INPUT_THROUGH:
        if (!e || e->dispatchCookie != static_cast<UINT_PTR>(wParam) || e->stopRequested.load() || !e->pillHwnd)
            return 3;
        if (e->queuedConfirmations.load() || e->pillState == 4) return 2;
        closeTrainingPreview(e); // Real input cannot be directed through a training view.
        if (lParam != 0) {
            setInputThrough(e, true);
            // Verify that the style transition and the restore timer worked; never claim permission
            // if a pointer might still hit our own overlay. Timer failure must restore input.
            for (HWND hwnd : {e->pillHwnd, e->answerHwnd}) {
                if (hwnd && !(GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TRANSPARENT)) {
                    setInputThrough(e, false);
                    return 3;
                }
            }
            if (!SetTimer(e->pillHwnd, IDT_INPUT_BACK, 400, nullptr)) {
                setInputThrough(e, false);
                return 3;
            }
        }
        // Check again: a confirmation may have been enqueued from another thread.
        if (e->queuedConfirmations.load() || e->pillState == 4 || e->stopRequested.load()) {
            setInputThrough(e, false);
            return 2;
        }
        return 1;
    case WM_TIMER:
        if (e && wParam == IDT_TRAY_RESTORE) {
            restoreTrayIcon(e);
            return 0;
        }
        if (e && wParam == IDT_TRAINING_WAIT) {
            if (e->trainingRequested && e->trainingDeadline && GetTickCount64() >= e->trainingDeadline) {
                closeTrainingPreview(e); trainingNotice(e,false);
            }
            return 0;
        }
        break;
    case WM_APP_DRAIN:
        if (e) drainCommandQueue(e);
        return 0;
    case WM_APP_TRAY:
        if (e) {
            switch (LOWORD(lParam)) {
            case NIN_SELECT:
            case NIN_KEYSELECT:
            case WM_LBUTTONUP:
                if (e->pillState == 4) showConfirmationReview(e);
                else showInvocationBar(e, 0);
                break;
            case WM_CONTEXTMENU:
            case WM_RBUTTONUP: showTrayMenu(e); break;
            }
        }
        return 0;
    case WM_HOTKEY:
        if (e && e->sessionAvailable && !e->stopRequested.load() && !e->hotkeyDisabled &&
            !(GetAsyncKeyState(VK_RMENU) & 0x8000) &&
            matchesRegisteredHotkey(e->registeredHotkeyMods,e->registeredHotkeyVk,wParam,lParam)) {
            if (e->pillState == 4) showConfirmationReview(e);
            else fireAction(e, 4, "");
        }
        return 0;
    case WM_WTSSESSION_CHANGE:
        handleSessionChange(e, wParam, lParam);
        return 0;
    case WM_POWERBROADCAST:
        // Acknowledge the supported events; leave other broadcasts to Win32.
        if (handlePowerChange(e,wParam)) return TRUE;
        break;
    case WM_DESTROY:
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

// ---------------------------------------------------------------------------
// Window creation helpers
// ---------------------------------------------------------------------------

constexpr DWORD kOverlayExStyle = WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED;

void excludeFromCapture(HWND hwnd) {
    SetWindowDisplayAffinity(hwnd, WDA_EXCLUDEFROMCAPTURE);
}

HWND createOverlayWindow(const wchar_t* className, WNDPROC proc, int width, int height) {
    return CreateWindowExW(
        kOverlayExStyle, className, L"",
        WS_POPUP,
        0, 0, width, height,
        nullptr, nullptr, GetModuleHandleW(nullptr), nullptr
    );
}

void registerOverlayClasses() {
    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.lpfnWndProc = answerProc;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = L"LumiereAnswer";
    RegisterClassExW(&wc);

    wc.lpfnWndProc = pillProc;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = L"LumierePill";
    RegisterClassExW(&wc);

    wc.lpfnWndProc = overlayProc;
    wc.lpszClassName = L"LumiereOverlayFx";
    RegisterClassExW(&wc);
}

// ---------------------------------------------------------------------------
// UI thread
// ---------------------------------------------------------------------------

DWORD WINAPI uiThreadProc(LPVOID param) {
    UiEngine* e = static_cast<UiEngine*>(param);
    g_engine = e;
    lumiere_interface::setLanguageIndex(e->interfaceState.confirmed);
    e->threadId.store(GetCurrentThreadId());
    readVisualPreferences(e);

    GdiplusStartupInput gdiplusInput{};
    gdiplusInput.GdiplusVersion = 1;
    GdiplusStartup(&e->gdiplusToken, &gdiplusInput, nullptr);

    INITCOMMONCONTROLSEX icc{};
    icc.dwSize = sizeof(icc);
    icc.dwICC = ICC_STANDARD_CLASSES | ICC_WIN95_CLASSES;
    InitCommonControlsEx(&icc);

    // Hidden host window: receives the command queue, tray and hotkey msgs.
    WNDCLASSEXW hostClass{};
    hostClass.cbSize = sizeof(hostClass);
    hostClass.lpfnWndProc = hostProc;
    hostClass.hInstance = GetModuleHandleW(nullptr);
    hostClass.lpszClassName = L"LumiereUIHost";
    hostClass.hCursor = LoadCursorW(nullptr, reinterpret_cast<LPCWSTR>(IDC_ARROW));
    RegisterClassExW(&hostClass);
    e->hostHwnd.store(CreateWindowExW(
        WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
        L"LumiereUIHost", L"LumiereUIHost",
        WS_POPUP,
        0, 0, 10, 10,
        nullptr, nullptr, hostClass.hInstance, nullptr
    ));

    // Session notifications on the existing host, before ready: the initial
    // action 16 (fail-closed "0" on any registration failure) precedes it.
    registerSessionNotifications(e);
    // Commands queued before the host existed (incl. a bootstrap ACK that
    // raced startup) drain now, before tray/invocation/settings creation.
    drainCommandQueue(e);

    registerOverlayClasses();

    // Pill (created hidden; shown via UpdateLayeredWindow).
    e->pillHwnd = createOverlayWindow(L"LumierePill", pillProc, 8, 8);
    if (e->pillHwnd) {
        excludeFromCapture(e->pillHwnd);
        ShowWindow(e->pillHwnd, SW_HIDE);
    }

    e->answerHwnd = createOverlayWindow(L"LumiereAnswer", answerProc, 8, 8);
    if (e->answerHwnd) {
        excludeFromCapture(e->answerHwnd);
        ShowWindow(e->answerHwnd, SW_HIDE);
    }

    // Highlight (click-through).
    {
        HWND hwnd = CreateWindowExW(
            kOverlayExStyle | WS_EX_TRANSPARENT,
            L"LumiereOverlayFx", L"",
            WS_POPUP, 0, 0, 8, 8,
            nullptr, nullptr, GetModuleHandleW(nullptr), nullptr
        );
        e->highlightHwnd = hwnd;
        if (hwnd) {
            excludeFromCapture(hwnd);
            ShowWindow(hwnd, SW_HIDE);
        }
    }

    // Pointer guide (click-through).
    {
        HWND hwnd = CreateWindowExW(
            kOverlayExStyle | WS_EX_TRANSPARENT,
            L"LumiereOverlayFx", L"",
            WS_POPUP, 0, 0, 1, 1, // hidden placeholder; first render supplies the actual size
            nullptr, nullptr, GetModuleHandleW(nullptr), nullptr
        );
        e->pointerHwnd = hwnd;
        if (hwnd) {
            excludeFromCapture(hwnd);
            ShowWindow(hwnd, SW_HIDE);
        }
    }

    if (e->enableShell) {
        // A Ctrl+Alt registration consumes AltGr input before WM_HOTKEY. Start with the tray.
        e->hotkeyDisabled=true;
        e->taskbarCreatedMessage = RegisterWindowMessageW(L"TaskbarCreated");
        restoreTrayIcon(e);
        createInvocationBar(e);
        createSettingsWindow(e);
    }

    {
        std::lock_guard<std::mutex> lock(g_inputHostLock);
        if (!e->stopRequested.load() && hostWindow(e)) {
            g_inputHost = {hostWindow(e), e->threadId.load(), e->dispatchCookie};
        }
    }
    SetEvent(e->readyEvent);

    MSG msg{};
    while (!e->stopRequested.load() && GetMessageW(&msg, nullptr, 0, 0) > 0) {
        if (!msg.hwnd && msg.message == WM_APP_DRAIN) { drainCommandQueue(e); continue; }
        if (e->invocationShown && e->invocationHwnd && !e->invocationComposing &&
            (msg.hwnd == e->invocationHwnd || IsChild(e->invocationHwnd,msg.hwnd)) && msg.message == WM_KEYDOWN) {
            if (msg.wParam == VK_ESCAPE) {
                fireAction(e,12,""); hideInvocationBar(e); continue;
            }
            if (msg.wParam == VK_TAB) {
                HWND next=GetNextDlgTabItem(e->invocationHwnd,GetFocus(),GetKeyState(VK_SHIFT)<0);
                if (next) SetFocus(next);
                continue;
            }
            if (msg.wParam == VK_RETURN && (msg.hwnd == e->invocationVoiceBtn ||
                msg.hwnd == GetDlgItem(e->invocationHwnd,ID_INV_SEND))) {
                if (msg.hwnd==e->invocationVoiceBtn) DispatchMessageW(&msg);
                else SendMessageW(msg.hwnd,BM_CLICK,0,0);
                continue;
            }
        }
        if (e->trainingHwnd && (msg.hwnd == e->trainingHwnd || IsChild(e->trainingHwnd,msg.hwnd))) {
            if (msg.message == WM_KEYDOWN && msg.wParam == VK_ESCAPE) { closeTrainingPreview(e); continue; }
            if (IsDialogMessageW(e->trainingHwnd,&msg)) continue;
        }
        if (e->reviewHwnd && (msg.hwnd == e->reviewHwnd || IsChild(e->reviewHwnd,msg.hwnd))) {
            // Dispatch the approving key to its subclass BEFORE IsDialogMessage
            // turns Enter/Space into a synthetic BM_CLICK/WM_COMMAND; no default approval.
            if (msg.hwnd == e->reviewApprove && (msg.message == WM_KEYDOWN || msg.message == WM_KEYUP) &&
                (msg.wParam == VK_RETURN || msg.wParam == VK_SPACE)) { DispatchMessageW(&msg); continue; }
            if (msg.message == WM_KEYDOWN && msg.wParam == VK_ESCAPE) {
                if (reviewMatches(e)) finishPillDecision(e,3);
                continue;
            }
            if (IsDialogMessageW(e->reviewHwnd,&msg)) continue;
        }
        if (e->pttWindow && (msg.hwnd==e->pttWindow || IsChild(e->pttWindow,msg.hwnd))) {
            if (msg.hwnd==e->pttButton && (msg.message==WM_KEYDOWN || msg.message==WM_KEYUP) &&
                msg.wParam==VK_SPACE) { DispatchMessageW(&msg); continue; }
            if (msg.message==WM_KEYDOWN && msg.wParam==VK_ESCAPE) { DestroyWindow(e->pttWindow); continue; }
            if (IsDialogMessageW(e->pttWindow,&msg)) continue;
        }
        if (e->micWindow && (msg.hwnd==e->micWindow || IsChild(e->micWindow,msg.hwnd))) {
            // Keep physical approving keys as input messages. IsDialogMessage
            // can transform them into the denied synthetic BM_CLICK route.
            if (msg.hwnd==e->micTest && (msg.message==WM_KEYDOWN || msg.message==WM_KEYUP) &&
                (msg.wParam==VK_RETURN || msg.wParam==VK_SPACE)) { DispatchMessageW(&msg); continue; }
            if (msg.message==WM_KEYDOWN && msg.wParam==VK_ESCAPE) { closeMicrophoneWindow(e); continue; }
            if (IsDialogMessageW(e->micWindow,&msg)) continue;
        }
        if (e->settingsHwnd && (msg.hwnd == e->settingsHwnd || IsChild(e->settingsHwnd, msg.hwnd))
            && IsDialogMessageW(e->settingsHwnd, &msg)) continue;
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }

    e->stopRequested.store(true);
    drainCommandQueue(e); // discard queued commands, releasing retentions
    {
        std::lock_guard<std::mutex> lock(g_inputHostLock);
        if (g_inputHost.cookie == e->dispatchCookie) g_inputHost = {};
    }

    // Cleanup (timers die with their windows).
    if (e->pttWindow) DestroyWindow(e->pttWindow);
    if (e->registeredHotkeyVk) {
        UnregisterHotKey(hostWindow(e), HOTKEY_ID);
    }
    removeTrayIcon(e);
    closeTrainingPreview(e);
    closeConfirmationReview(e);
    closeSelectPopup(e);
    if (e->invocationEdit) {
        RemoveWindowSubclass(e->invocationEdit, invocationEditSubclassProc, 1);
    }
    if (e->invocationHwnd) DestroyWindow(e->invocationHwnd);
    if (e->settingsHwnd) DestroyWindow(e->settingsHwnd);
    if (e->trayIconHandle) {
        DestroyIcon(e->trayIconHandle);
        e->trayIconHandle = nullptr;
    }
    freeSettingsFonts(e);
    if (e->invocationFont) { DeleteObject(e->invocationFont); e->invocationFont = nullptr; }
    if (e->invocationLabelFont) { DeleteObject(e->invocationLabelFont); e->invocationLabelFont = nullptr; }
    if (e->wtsRegistered && hostWindow(e)) {
        WTSUnRegisterSessionNotification(hostWindow(e));
        e->wtsRegistered = false;
    }
    if (HWND host = e->hostHwnd.exchange(nullptr)) {
        DestroyWindow(host);
    }
    if (e->gdiplusToken) {
        GdiplusShutdown(e->gdiplusToken);
        e->gdiplusToken = 0;
    }
    g_engine = nullptr;
    releaseEngine(e);
    return 0;
}

} // namespace

extern "C" {

void* lumiere_win_ui_start(int enable_shell, lumiere_win_ui_action_callback callback,
                             void* context, lumiere_win_ui_release_context release_context) {
    UiEngine* e = new (std::nothrow) UiEngine();
    if (!e) {
        if (release_context) release_context(context);
        return nullptr;
    }
    e->enableShell = enable_shell != 0;
    e->callback = callback;
    e->callbackContext = context;
    e->releaseContext = release_context;
    e->dispatchCookie = g_nextCookie.fetch_add(1);
    e->readyEvent = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (!e->readyEvent) { releaseEngine(e); return nullptr; }
    {
        std::lock_guard<std::mutex> lock(g_engineRegistryMutex);
        g_engineRegistry.insert(e);
    }
    e->owners.fetch_add(1);
    HANDLE thread = CreateThread(nullptr, 0, uiThreadProc, e, 0, nullptr);
    if (!thread) {
        std::lock_guard<std::mutex> lock(g_engineRegistryMutex);
        g_engineRegistry.erase(e);
        releaseEngine(e); // thread ownership never handed off
        releaseEngine(e);
        return nullptr;
    }
    CloseHandle(thread); // no join under a Swift or Win32 callback
    if (WaitForSingleObject(e->readyEvent, 8000) != WAIT_OBJECT_0 || !hostWindow(e) || e->stopRequested.load()) {
        {
            std::lock_guard<std::mutex> lock(g_engineRegistryMutex);
            g_engineRegistry.erase(e);
        }
        requestStop(e);
        releaseEngine(e); // a slow startup keeps its own reference, event and callback context
        return nullptr;
    }
    return e;
}

void lumiere_win_ui_stop(void* handle) {
    UiEngine* e = static_cast<UiEngine*>(handle);
    if (!e) return;
    e->replyLatency.reset();
    {
        // Revoke first: a concurrent ACK export either retained before this
        // point or observes the engine as gone and no-ops.
        std::lock_guard<std::mutex> lock(g_engineRegistryMutex);
        g_engineRegistry.erase(e);
    }
    requestStop(e);
    e->replyLatency.reset();
    releaseEngine(e); // destruction is possible only when the UI thread has also returned from callbacks
}

static void showOverlayState(UiEngine* e, int state_code, const std::string& title, const std::string& detail,
                             std::uint64_t replyAdmission=0) {
        // A generic status (even success) cannot dismiss a person's pending decision.
        if (state_code < 0 || state_code > 8 || state_code == 4 ||
            (e->pillState == 4 && e->pillVisible.load()) || (state_code == 0 && e->pillHolding)) return;
        if (state_code == 8 && (!e->sessionAvailable || !e->objective.permitsCompletion())) return;
        if (state_code != 0) closeTrainingPreview(e);
        // A completion or idle notice must not cover an answer the person is reading.
        if ((state_code == 0 || state_code == 8) && e->answerComplete && e->answerVisible) return;
        if (state_code == 8 && ((e->pillState == 8 && e->pillVisible.load()) ||
            (e->pillHolding && (e->pillState == 6 || e->pillState == 7)))) return;
        if (e->pillState != state_code || !e->pillVisible.load()) e->pillAnimPhase = 0;
        if (state_code != 3) clearMarks(e);
        if (state_code != 0 && state_code != 8) hideAnswer(e);
        // The session ends right after a failure or a notice: its words stay for as long as on the Mac.
        e->pillHolding = state_code == 8 || (!detail.empty() && (state_code == 6 || state_code == 7));
        e->pillState = state_code;
        e->pillReplyAdmission=replyAdmission;
        e->pillTitle = title;
        e->pillDetail = detail;
        if (e->pillHwnd) {
            // Expose the state name but not private request/response text in the window title.
            const auto* safeCaption = objectiveCaption(e);
            SetWindowTextW(e->pillHwnd,safeCaption ? safeCaption : stateLabel(state_code));
            NotifyWinEvent(EVENT_OBJECT_NAMECHANGE,e->pillHwnd,OBJID_WINDOW,CHILDID_SELF);
            if (!renderPill(e)) return;
            UINT holdMs = state_code == 8 ? 1250 : e->pillHolding ? (state_code == 7 ? 6000 : 3000) : (state_code == 0 ? 1500 : 0);
            e->readUntil = holdMs ? GetTickCount64() + holdMs : 0;
            if (holdMs) {
                if (!SetTimer(e->pillHwnd, IDT_PILL_READ, holdMs, nullptr)) { hidePill(e); return; }
            } else KillTimer(e->pillHwnd, IDT_PILL_READ);
            if (e->animatePill && (state_code == 1 || state_code == 2 || state_code == 3 || state_code == 8))
                SetTimer(e->pillHwnd, IDT_PILL_ANIM, 100, nullptr);
            else KillTimer(e->pillHwnd, IDT_PILL_ANIM);
        }
}

void lumiere_win_ui_objective_progress(void* handle, int phase, const char* turn_uuid,
                                       unsigned long long admission) {
    auto* e = static_cast<UiEngine*>(handle);
    if (!e || !turn_uuid || !admission || phase < 1 || phase > 8) return;
    postCommand(e, [e, phase, id = std::string(turn_uuid), admission] {
        if (!e->sessionAvailable) return;
        const auto* before = objectiveCaption(e);
        if (!e->objective.accept(phase, admission, id)) return;
        // The only path to a pulse, synchronously on this same UI command.
        // Never enqueue a generic completion that another turn might inherit.
        if (phase == 6) { showOverlayState(e, 8, "", ""); return; }
        if ((phase == 1 && e->pillHolding && e->pillState != 4) ||
            (e->pillState == 8 && !e->objective.permitsCompletion())) hidePill(e);
        else if (before != objectiveCaption(e)) refreshObjective(e);
    });
}

void lumiere_win_ui_overlay_show(void* handle, int state_code, const char* title_utf8, const char* detail_utf8) {
    auto* e = static_cast<UiEngine*>(handle);
    if (!e || state_code == 8) return; // caller has no admission or turn identity
    const auto epoch=e->answerEpoch.load();
    postCommand(e, [e, epoch, state_code, title = std::string(title_utf8 ? title_utf8 : ""),
                    detail = std::string(detail_utf8 ? detail_utf8 : "")] {
        if (!e->sessionAvailable || e->stopRequested.load() || epoch!=e->answerEpoch.load()) return;
        showOverlayState(e, state_code, title, detail);
    });
}

// A managed reply's ordinary status and notices use its exact presentation
// scope. Idle, explicit Stop and confirmations still have their original paths.
void lumiere_win_ui_overlay_turn_state(void* handle, int state_code, const char* detail_utf8,
                                       unsigned long long admission, unsigned long long generation) {
    auto* e=static_cast<UiEngine*>(handle);
    if (!e || !admission || !generation || state_code==0 || state_code==4 || state_code==8) return;
    const auto epoch=e->answerEpoch.load();
    postCommand(e,[e,epoch,state_code,admission,generation,detail=std::string(detail_utf8 ? detail_utf8 : "")] {
        if (!e->sessionAvailable || e->stopRequested.load() || e->queuedConfirmations.load() ||
            epoch!=e->answerEpoch.load() || !e->answerOpen || admission!=e->answerAdmission.load() ||
            generation!=e->answerTurnGeneration) return;
        showOverlayState(e,state_code,"",detail,admission);
    });
}

// Thread-safe read-only gate for reply audio. It returns no screen/model
// information and cannot construct a native/Swift task or affect a decision.
int lumiere_win_ui_reply_ticket_current(void* handle,unsigned long long admission) {
    auto* e=static_cast<UiEngine*>(handle);
    return e && admission && !e->stopRequested.load() && e->answerAdmission.load()==admission ? 1 : 0;
}

void lumiere_win_ui_overlay_confirm_hint(void* handle, const char* hint_utf8) {
    UiEngine* e = static_cast<UiEngine*>(handle);
    if (!e) return;
    postCommand(e, [e, hint = std::string(hint_utf8 ? hint_utf8 : "")] {
        if (e->pillState != 4 || !e->pillVisible.load()) return;
        if (e->confirmHint != hint) invalidatePillPresentation(e);
        e->confirmHint = hint;
        if (renderPill(e)) updateConfirmationReview(e);
    });
}

void lumiere_win_ui_overlay_confirm_invitation(void* handle, const char* invitation_utf8) {
    UiEngine* e = static_cast<UiEngine*>(handle);
    if (!e) return;
    postCommand(e, [e, invitation = std::string(invitation_utf8 ? invitation_utf8 : "")] {
        if (e->pillState != 4 || !e->pillVisible.load()) return;
        if (e->confirmInvitation != invitation) invalidatePillPresentation(e);
        e->confirmInvitation = invitation;
        if (renderPill(e)) updateConfirmationReview(e);
    });
}

// Managed turn, also used to advance a follow-up within the same explicit voice gesture.
void lumiere_win_ui_bind_reply_turn(void* handle, unsigned long long admission, unsigned long long generation, int policy) {
    auto* e=static_cast<UiEngine*>(handle);
    if (!e || !admission || !generation || policy<0 || policy>2) return;
    postCommand(e,[e,admission,generation,policy] {
        if (!e->sessionAvailable || e->stopRequested.load() || !e->answerOpen || admission!=e->answerAdmission ||
            generation<=e->answerTurnGeneration) return;
        e->replyLatency.closeControl(); // a managed generation is no longer a local control ticket
        retireManagedVisual(e); // exact new managed generation supersedes its predecessor
        hideAnswer(e); // no older question/stream retained under the new turn
        clearScopedPillText(e);
        e->suppressedAnswerEpoch=0;
        e->answerTurnGeneration=generation;
        e->answerPolicy=policy;
    });
}

void lumiere_win_ui_overlay_answer(void* handle, const char* text_utf8, int is_complete, unsigned long long admission,
                                   unsigned long long generation) {
    UiEngine* e = static_cast<UiEngine*>(handle);
    if (!e) return;
    const auto epoch=e->answerEpoch.load();
    // Do not clock the local diagnostic's own panel; disabled submission reads no clock.
    const auto stamp=(admission && generation) ? e->replyLatency.submission(replyLatencyCounter) :
        lumiere_reply_latency::Probe::Stamp{};
    postCommand(e, [e, epoch, admission, generation, stamp, text = std::string(text_utf8 ? text_utf8 : ""), is_complete] {
        // The native gesture is authoritative even when its Swift task has yet to run.
        // Zero cannot borrow a new explicit gesture. Generation zero is reserved
        // for local, ticketed presentations with no managed coordinator.
        if (e->enableShell && (!e->answerOpen || !admission || admission!=e->answerAdmission ||
                                generation!=e->answerTurnGeneration)) return;
        if (!e->answerHwnd || text.empty() || !e->sessionAvailable || e->stopRequested.load() ||
            e->queuedConfirmations.load() || e->pillState==4 || epoch==UINT64_MAX ||
            epoch!=e->answerEpoch.load() || e->suppressedAnswerEpoch==epoch) return;
        closeTrainingPreview(e);
        const auto now=GetTickCount64();
        // A delayed final/preview must not renew an already expired reading
        // deadline just because Windows has not dispatched its timer yet.
        if (e->answerVisible && replyPresentationLease(e,now)!=lumiere_reply_reading::Lease::current) {
            replyCanRender(e); return;
        }
        if (!e->answerVisible) {
            e->readingMonitor=nullptr;
            e->answerHardUntil=lumiere_reply_reading::hardEnd(now); e->answerAutoScroll=true; e->answerHeld=false; e->answerTextSize=e->preferredAnswerTextSize;
        }
        if (e->answerHardUntil<=now) { e->suppressedAnswerEpoch=epoch; hideAnswer(e); return; }
        const auto measured=e->enableShell && epoch==e->answerEpoch.load() && e->answerOpen &&
            admission==e->answerAdmission.load() && generation==e->answerTurnGeneration ?
            e->replyLatency.accept(stamp,admission,generation) : lumiere_reply_latency::Probe::Attempt{};
        // Old pixels can remain visible until the next compositor hand-off.
        // Never expose their successor's buffered text before its own commit.
        e->answerExposedViewVersion=0;
        if (e->answerViewVersion != UINT64_MAX) ++e->answerViewVersion;
        e->answerText = text;
        e->answerComplete = is_complete != 0;
        e->answerVisible = true;
        if (is_complete && e->answerAutoScroll) { e->answerScroll=0; e->answerAutoScroll=false; }
        // A later complete notice for this same admitted answer (for example
        // a real TTS failure appended to its text) cannot undo the person's
        // Hold choice or move its original hard deadline. hideAnswer and a
        // new managed generation/admission always clear the Hold.
        const auto deadline=is_complete && !e->answerHeld
            ? lumiere_reply_reading::readingEnd(now,e->answerHardUntil,wideFromUtf8(text).size()) : e->answerHardUntil;
        if (armReplyTimer(e,deadline)) renderAnswer(e,measured);
    });
}

int lumiere_win_ui_reply_latency_control(void* handle, uint64_t admission, int command) {
    auto* e=static_cast<UiEngine*>(handle);
    if (!e || e->stopRequested.load() || !admission || admission!=e->answerAdmission.load()) return 0;
    LARGE_INTEGER frequency{};
    if (command==1 && (!QueryPerformanceFrequency(&frequency) || frequency.QuadPart<=0)) return 0;
    const auto value=static_cast<lumiere_reply_latency::Tick>(frequency.QuadPart);
    return e->replyLatency.control(admission,command,value,&e->answerAdmission) ? 1 : 0;
}

int lumiere_win_ui_reply_latency_snapshot(void* handle, uint64_t admission, lumiere_reply_latency_summary* out) {
    if (!out) return 0;
    *out={};
    auto* e=static_cast<UiEngine*>(handle);
    if (!e || e->stopRequested.load() || !admission || admission!=e->answerAdmission.load()) return 0;
    lumiere_reply_latency::Summary value{};
    if (!e->replyLatency.snapshot(admission,value,&e->answerAdmission)) return 0;
    out->enabled=value.enabled ? 1u : 0u;
    out->retained=value.retained; out->observed=value.observed; out->not_observed=value.notObserved;
    out->p50_ms=value.p50Ms; out->p95_ms=value.p95Ms;
    return 1;
}

// Session retirement and host close are deny-only, usable even if no UI control
// ticket is current. They cannot start a measurement.
void lumiere_win_ui_reply_latency_reset(void* handle) {
    auto* e=static_cast<UiEngine*>(handle);
    if (e) e->replyLatency.reset();
}

void lumiere_win_ui_overlay_set_audio_level(void* handle, float level) {
    UiEngine* e = static_cast<UiEngine*>(handle);
    if (!e) return;
    e->audioLevel.store(level < 0 ? 0 : (level > 1 ? 1 : level));
}

int lumiere_win_ui_guide_scope(void* handle, uint64_t admission, lumiere_guide_scope* out) {
    auto* e = static_cast<UiEngine*>(handle);
    if (!e || !out || !admission || e->stopRequested.load() || e->queuedConfirmations.load()) return 0;
    const auto current = foregroundGuideScope(true); // no native enumeration under the admission lock
    std::lock_guard<std::mutex> lock(e->guideLock);
    if (e->guideTicket != admission || GetTickCount64() - e->guideIssuedAt > 6000 ||
        !sameGuideScope(e->admittedGuide, current) || e->queuedConfirmations.load()) return 0;
    *out = e->admittedGuide;
    return 1;
}

// No click, cursor positioning, focus change, tree text or model output.
void lumiere_win_ui_present_guide(void* handle, uint64_t admission, int result,
                                  double x, double y, double width, double height) {
    auto* e = static_cast<UiEngine*>(handle);
    if (!e || !admission) return;
    postCommand(e, [=] {
        if (!e->sessionAvailable || e->stopRequested.load() || e->objective.admission != admission ||
            !e->objective.turn.empty() || e->invocationShown || e->settingsHwnd || e->reviewHwnd ||
            e->pillState != 0 || e->queuedConfirmations.load() || e->trainingRequested) return;
        {
            std::lock_guard<std::mutex> lock(e->guideLock);
            // Even a neutral refusal cannot appear over a later operation.
            if (e->guideTicket != admission || GetTickCount64() - e->guideIssuedAt > 6000) return;
        }
        const wchar_t* message = result == 3 ? uiText("r11.watch.unavailable") : result == 2 ? uiText("r11.guide.ambiguous")
                                              : uiText("082648af26b9bcc8");
        lumiere_guide_scope scope{};
        bool ok = result == 1 && lumiere_win_ui_guide_scope(e, admission, &scope);
        ok = ok && std::isfinite(x) && std::isfinite(y) && std::isfinite(width) && std::isfinite(height)
             && std::abs(x) < 1000000 && std::abs(y) < 1000000 && width >= 1 && width <= 2048
             && height >= 1 && height <= 2048 && x >= scope.left && y >= scope.top
             && x + width <= scope.right && y + height <= scope.bottom && e->highlightHwnd;
        if (ok) {
            hideLocalGuide(e);
            if (e->hlVisible || !SetTimer(e->highlightHwnd, IDT_LOCAL_GUIDE, 50, nullptr)) return;
            e->shownGuide = admission; e->guideExpiresAt = GetTickCount64() + 1500;
            e->hlX = x; e->hlY = y; e->hlW = width; e->hlH = height; e->hlStyle = 0; e->hlVisible = true;
            renderHighlight(e);
            if (!IsWindowVisible(e->highlightHwnd)) { hideLocalGuide(e); return; }
            message = uiText("fcfb29d54ede052c");
            SetWindowTextW(e->highlightHwnd, uiText("0e4ba50c5dda6d8c"));
            NotifyWinEvent(EVENT_OBJECT_NAMECHANGE, e->highlightHwnd, OBJID_WINDOW, CHILDID_SELF);
        }
        if (e->trayAdded && hostWindow(e)) {
            NOTIFYICONDATAW nid{}; nid.cbSize = sizeof(nid); nid.hWnd = hostWindow(e); nid.uID = 1;
            nid.uFlags = NIF_INFO; nid.dwInfoFlags = NIIF_INFO | NIIF_NOSOUND;
            wcscpy_s(nid.szInfoTitle, uiText("bf0fd9eafc68234d")); wcscpy_s(nid.szInfo, message);
            Shell_NotifyIconW(NIM_MODIFY, &nid);
        }
    });
}

void lumiere_win_ui_bind_visual_mark(void* handle,uint64_t admission,uint64_t generation,uint64_t step) {
    auto* e=static_cast<UiEngine*>(handle);
    const lumiere_visual_mark::Scope scope{admission,generation,step};
    if (!e || !scope.valid()) return;
    const auto stamp=e->visualEpoch.load();
    postCommand(e,[e,scope,stamp] {
        if (!e->enableShell || !e->answerOpen || !e->visualMarks.begin(scope,e->answerAdmission.load(),
            e->answerTurnGeneration,stamp,e->visualEpoch.load(),visualMarkAvailable(e))) return;
        hideLocalGuide(e); // managed action mark is not the local guide
        eraseManagedVisual(e);
    });
}
void lumiere_win_ui_end_visual_mark(void* handle,uint64_t admission,uint64_t generation,uint64_t step) {
    auto* e=static_cast<UiEngine*>(handle);
    const lumiere_visual_mark::Scope scope{admission,generation,step};
    if (!e || !scope.valid()) return;
    postCommand(e,[e,scope] {
        if (e->enableShell && e->answerOpen && e->visualMarks.end(scope,e->answerAdmission.load(),
            e->answerTurnGeneration,e->visualEpoch.load(),visualMarkAvailable(e))) eraseManagedVisual(e);
    });
}

void lumiere_win_ui_overlay_highlight(void* handle, double x, double y, double width, double height, int style, uint64_t admission, uint64_t generation, uint64_t step) {
    UiEngine* e = static_cast<UiEngine*>(handle);
    if (!e) return;
    const lumiere_visual_mark::Scope scope{admission,generation,step};
    postCommand(e, [e, x, y, width, height, style, scope] {
        if (!visualMarkAllowed(e,scope) || style<0 || style>2 || !std::isfinite(x) || !std::isfinite(y) ||
            !std::isfinite(width) || !std::isfinite(height) || std::abs(x)>1000000 || std::abs(y)>1000000 ||
            width>32768 || height>32768 || (width>0 && height>0 && width*height>67108864)) return;
        hideLocalGuide(e); // this mark belongs to another operation
        e->hlX = x; e->hlY = y; e->hlW = width; e->hlH = height; e->hlStyle = style;
        e->hlVisible = (width > 0 && height > 0);
        if (e->hlVisible) {
            renderHighlight(e);
            KillTimer(e->highlightHwnd, IDT_HIGHLIGHT_PULSE);
            if (e->animatePill && style == 2) SetTimer(e->highlightHwnd, IDT_HIGHLIGHT_PULSE, 50, nullptr);
        } else {
            if (e->highlightHwnd) ShowWindow(e->highlightHwnd, SW_HIDE);
            KillTimer(e->highlightHwnd, IDT_HIGHLIGHT_PULSE);
        }
    });
}

void lumiere_win_ui_overlay_pointer_intent(void* handle, double x, double y,
    uint64_t admission,uint64_t generation,uint64_t step) {
    UiEngine* e = static_cast<UiEngine*>(handle);
    if (!e) return;
    const lumiere_visual_mark::Scope scope{admission,generation,step};
    postCommand(e, [e, x, y, scope] {
        if (!visualMarkAllowed(e,scope) || !std::isfinite(x) || !std::isfinite(y) || std::abs(x)>1000000 || std::abs(y)>1000000) return;
        e->ptrX = x; e->ptrY = y;
        renderPointer(e);
    });
}

void lumiere_win_ui_pointer_update(void* handle, double x, double y, int mode,
    uint64_t admission,uint64_t generation,uint64_t step) {
    UiEngine* e = static_cast<UiEngine*>(handle);
    if (!e) return;
    const lumiere_visual_mark::Scope scope{admission,generation,step};
    postCommand(e, [e, x, y, mode, scope] {
        if (!visualMarkAllowed(e,scope) || mode<0 || mode>3 || !std::isfinite(x) || !std::isfinite(y) ||
            std::abs(x)>1000000 || std::abs(y)>1000000) return;
        e->ptrX = x; e->ptrY = y; e->ptrMode = mode;
        if (mode == 0) {
            if (e->pointerHwnd) ShowWindow(e->pointerHwnd, SW_HIDE);
            KillTimer(e->pointerHwnd, IDT_POINTER_PULSE);
        } else {
            renderPointer(e);
            KillTimer(e->pointerHwnd, IDT_POINTER_PULSE);
            if (e->animatePill && mode != 1) SetTimer(e->pointerHwnd, IDT_POINTER_PULSE, 50, nullptr);
        }
    });
}

void lumiere_win_ui_overlay_confirm(void* handle, const char* request_id_utf8, const char* summary_utf8, const char* risk_utf8, int timeout_seconds) {
    UiEngine* e = static_cast<UiEngine*>(handle);
    if (!e) return;
    e->micGate->invalidate(); // also retire any PTT audio or unpublished draft immediately
    e->queuedConfirmations.fetch_add(1);
    revokeVisualMarkEpoch(e); // invalidate immediately, before the UI command can render a confirmation
    postCommand(e, [e, id = std::string(request_id_utf8 ? request_id_utf8 : ""),
                    summary = std::string(summary_utf8 ? summary_utf8 : ""),
                    risk = std::string(risk_utf8 ? risk_utf8 : ""), timeout_seconds] {
        struct PendingConfirmationDispatch {
            std::atomic<unsigned>& count;
            ~PendingConfirmationDispatch() { count.fetch_sub(1); }
        } pending{e->queuedConfirmations};
        retireManagedVisual(e);
        retireLocalGuide(e);
        e->guideOrigin = {};
        // The API is keyed: a new non-empty ID is required for every real prompt.
        if (id.empty()) return;
        // Nobody can decide while the session is unavailable (including a
        // prompt queued before it went away): deny instead of presenting.
        if (!e->sessionAvailable) { fireAction(e, 3, id.c_str()); return; }
        closeTrainingPreview(e);
        closeConfirmationReview(e);
        e->readUntil = 0;
        e->pillAnimPhase = 0;
        e->confirmMonitor = activeMonitor();
        setInputThrough(e, false);
        if (e->pillHwnd) KillTimer(e->pillHwnd, IDT_INPUT_BACK);
        invalidatePillPresentation(e); // a new prompt is a new presentation, even for a reused ID
        e->pillReplyAdmission=0;
        e->confirmId = id;
        e->confirmLanguage = e->interfaceState.confirmed; // frozen for this decision
        SetWindowTextW(e->pillHwnd,uiTextFor("97efbb872032313d",e->confirmLanguage));
        NotifyWinEvent(EVENT_OBJECT_NAMECHANGE,e->pillHwnd,OBJID_WINDOW,CHILDID_SELF);
        e->confirmSummary = summary;
        e->confirmRisk = risk;
        e->confirmHint.clear();
        e->confirmInvitation.clear();
        e->pillHolding = false;
        KillTimer(e->pillHwnd, IDT_PILL_READ);
        hideAnswer(e);
        e->confirmRemaining = timeout_seconds > 0 ? timeout_seconds : 30;
        e->confirmDeadline = GetTickCount64() + static_cast<ULONGLONG>(e->confirmRemaining) * 1000;
        e->pillState = 4;
        if (!renderPill(e)) return;
        if (!SetTimer(e->pillHwnd, IDT_PILL_ANIM, 100, nullptr)) finishPillDecision(e, 3);
    });
}

void lumiere_win_ui_overlay_dismiss_confirmation(void* handle, const char* request_id_utf8) {
    auto* e = static_cast<UiEngine*>(handle);
    if (!e || !request_id_utf8 || !*request_id_utf8) return;
    postCommand(e, [e, id = std::string(request_id_utf8)] {
        if (e->pillState == 4 && e->pillVisible.load() && e->confirmId == id) hidePill(e);
    });
}

void lumiere_win_ui_overlay_hide(void* handle) {
    UiEngine* e = static_cast<UiEngine*>(handle);
    if (!e) return;
    postCommand(e, [e] {
        if (!e->pillHolding && e->pillState != 4) hidePill(e); // pill dismissal does not retire a current mark
        // A whole answer stays for as long as it takes to read, as on the Mac.
        if (!e->answerComplete) hideAnswer(e);
    });
}

int lumiere_win_ui_let_input_through(int pointer, int expect_host) {
    InputHostAddress address;
    {
        std::lock_guard<std::mutex> lock(g_inputHostLock);
        address = g_inputHost;
    }
    if (!address.window) return 0;
    if (!expect_host) return 2;
    DWORD pid = 0;
    if (GetWindowThreadProcessId(address.window, &pid) != address.thread || pid != GetCurrentProcessId()) return 3;
    // No lock or engine borrow crosses threads. The handler never invokes a Swift callback.
    // A recycled HWND cannot pass the cookie check, and failure/timeout is not permission.
    DWORD_PTR reply = 0;
    if (!SendMessageTimeoutW(address.window, WM_APP_INPUT_THROUGH, address.cookie, pointer != 0 ? 1 : 0,
                             SMTO_ABORTIFHUNG | SMTO_BLOCK | SMTO_ERRORONEXIT, 200, &reply)) return 3;
    if (reply == 1 || reply == 2) {
        std::lock_guard<std::mutex> lock(g_inputHostLock);
        if (g_inputHost.cookie != address.cookie || g_inputHost.window != address.window) return 3;
        return static_cast<int>(reply);
    }
    return 3;
}

int lumiere_win_ui_is_own_point(void* handle, double x, double y) {
    UiEngine* e = static_cast<UiEngine*>(handle);
    if (!e) return 0;
    if (e->reviewShown.load()) {
        std::lock_guard<std::mutex> lock(e->reviewRectMutex);
        if (x >= e->reviewScreenRect.left && x < e->reviewScreenRect.right &&
            y >= e->reviewScreenRect.top && y < e->reviewScreenRect.bottom) return 1;
    }
    if (e->answerShown.load()) {
        std::lock_guard<std::mutex> lock(e->answerRectMutex);
        if (x >= e->answerScreenRect.left && x < e->answerScreenRect.right &&
            y >= e->answerScreenRect.top && y < e->answerScreenRect.bottom) return 1;
    }
    if (!e->pillVisible.load()) return 0;
    std::lock_guard<std::mutex> lock(e->pillRectMutex);
    return (x >= e->pillScreenRect.left && x < e->pillScreenRect.right &&
            y >= e->pillScreenRect.top && y < e->pillScreenRect.bottom) ? 1 : 0;
}

void lumiere_win_ui_show_training(void* handle, const char* request_id_utf8, const char* text_utf8, int is_preview) {
    auto* e = static_cast<UiEngine*>(handle);
    if (!e || !request_id_utf8 || !*request_id_utf8 || !text_utf8 || (is_preview!=0 && is_preview!=1)) return;
    const std::string id(request_id_utf8), text(text_utf8);
    if (id.size()>20 || text.size()>32768) return;
    postCommand(e,[e,id,text,is_preview] { showTrainingPreview(e,id,text,is_preview!=0); });
}

void lumiere_win_ui_replay_availability(void* handle) {
    auto* e = static_cast<UiEngine*>(handle);
    if (!e || !hostWindow(e)) return;
    auto emitCurrent = [e] {
        // Sample at delivery, on the same thread that handles WTS transitions.
        fireAction(e, 16, e->sessionAvailabilityKnown && e->sessionAvailable ? "1" : "0");
    };
    if (GetCurrentThreadId() == e->threadId) { emitCurrent(); return; }
    struct Completion {
        HANDLE done = CreateEventW(nullptr, TRUE, FALSE, nullptr);
        ~Completion() { if (done) CloseHandle(done); }
    };
    auto state = std::make_shared<Completion>();
    if (!state->done) return; // consumer remains closed until a WTS notification
    postCommand(e, [state, emitCurrent] {
        emitCurrent();
        SetEvent(state->done);
    });
    // The CLI can start its explicit request right after handler registration.
    // Wait with no Swift/native mutex held. A late reply still samples fresh state.
    (void)WaitForSingleObject(state->done, 1500);
}

void lumiere_win_ui_show_invocation(void* handle, int focus_voice) {
    UiEngine* e = static_cast<UiEngine*>(handle);
    if (!e) return;
    postCommand(e, [e, focus_voice] { showInvocationBar(e, focus_voice); });
}

void lumiere_win_ui_hide_invocation(void* handle) {
    UiEngine* e = static_cast<UiEngine*>(handle);
    if (!e) return;
    postCommand(e, [e] { hideInvocationBar(e); });
}

void lumiere_win_ui_invocation_set_status(void* handle, const char* status_utf8) {
    UiEngine* e = static_cast<UiEngine*>(handle);
    if (!e) return;
    postCommand(e, [e, status = std::string(status_utf8 ? status_utf8 : "")] {
        e->invocationStatusText = status;
        if (e->invocationHwnd) InvalidateRect(e->invocationHwnd, nullptr, FALSE);
    });
}

void lumiere_win_ui_microphone_check_action(void* handle,int begin) {
    auto* e=static_cast<UiEngine*>(handle);
    if (!e) return;
    if (begin) e->micGate->beginAction();
    else e->micGate->endAction();
}

void lumiere_win_ui_set_ptt_source(void* handle,int model,const char* endpoint) {
    auto* e=static_cast<UiEngine*>(handle); if (!e) return;
    try {
        std::string id = endpoint && strnlen_s(endpoint,2049)<=2048 ? endpoint : "";
        std::lock_guard<std::mutex> l(e->pttConfigMutex);
        if (id!=e->pttEndpoint || model!=e->pttModel) {
            e->micGate->invalidate(); e->pttEndpoint.swap(id); e->pttModel=model;
        }
    } catch (...) { e->micGate->allow(false); }
}

void lumiere_win_ui_set_microphone_check_eligible(void* handle,int eligible) {
    auto* e=static_cast<UiEngine*>(handle);
    if (e) e->micGate->allow(eligible!=0 && !e->stopRequested.load());
}

void lumiere_win_ui_show_settings(void* handle, const char* initial_state_json_utf8, int onboarding_mode, unsigned long long request_id) {
    UiEngine* e = static_cast<UiEngine*>(handle);
    if (!e) return;
    postCommand(e, [e, json = std::string(initial_state_json_utf8 ? initial_state_json_utf8 : ""), onboarding_mode, request_id] {
        if (!e->settingsPresentation.take(request_id, e->sessionAvailable)) return;
        // Both public entry paths originate in the foreground tray menu. Swift may
        // assemble the form asynchronously. Do not steal a different app or review.
        const HWND origin = e->settingsRequestOrigin;
        const DWORD originThread = e->settingsRequestThread, originProcess = e->settingsRequestProcess;
        e->settingsRequestOrigin = nullptr;
        if (!origin || !originThread) return;
        const auto ownsSettingsPresentation = [e, origin, originThread, originProcess, request_id]() {
            HWND fg = GetForegroundWindow();
            DWORD pid = 0;
            const bool sameOrigin = fg && fg == origin &&
                GetWindowThreadProcessId(fg, &pid) == originThread && pid == originProcess;
            return e->settingsPresentation.owns(request_id, e->sessionAvailable) &&
                   !e->stopRequested.load() && fg && (sameOrigin || fg == hostWindow(e) || fg == e->settingsHwnd) &&
                   !e->reviewHwnd && !e->queuedConfirmations.load() && e->pillState != 4;
        };
        if (!ownsSettingsPresentation()) return;
        if (!e->settingsHwnd) {
            createSettingsWindow(e);
        }
        if (!ownsSettingsPresentation()) return;
        if (!e->settingsHwnd) return;
        if (IsWindowVisible(e->settingsHwnd)) {
            // Reopening an existing presentation must not replace an unsaved edit or pending choice.
            if (!IsIconic(e->settingsHwnd) && ownsSettingsPresentation()) SetForegroundWindow(e->settingsHwnd);
            return;
        }
        // A reopened same HWND can never accept an ACK minted for its previous presentation.
        e->saveReceipt.cancel();
        e->connectionReceipt.cancel();
        ++e->settingsGeneration;
        e->settingsOpenForLanguage = true;
        e->settingsOnboarding = onboarding_mode != 0;
        populateSettingsForm(e, json);
        if (!ownsSettingsPresentation()) return;
        refreshInterfaceLanguageControls(e,true); // a detached language ACK may have settled while hidden
        // Centre on the monitor of the foreground application.
        if (e->settingsHwnd) {
            RECT work = monitorWorkArea(activeMonitor());
            RECT wr{};
            GetWindowRect(e->settingsHwnd, &wr);
            int w = wr.right - wr.left, h = wr.bottom - wr.top;
            int x = work.left + (work.right - work.left - w) / 2;
            int y = work.top + (work.bottom - work.top - h) / 2;
            // Clamp inside the work area so the window never overflows.
            int margin = S(e->settingsHwnd, 8);
            if (x < work.left + margin) x = work.left + margin;
            if (x + w > work.right - margin) x = work.right - margin - w;
            if (y < work.top + margin) y = work.top + margin;
            if (y + h > work.bottom - margin) y = work.bottom - margin - h;
            if (!ownsSettingsPresentation()) return;
            SetWindowPos(e->settingsHwnd, nullptr, x, y, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
            if (!ownsSettingsPresentation()) return;
            ShowWindow(e->settingsHwnd, SW_SHOWNOACTIVATE);
            if (!ownsSettingsPresentation()) return;
            // The first ShowWindow can inherit SW_HIDE/SW_SHOWMINIMIZED from the launcher.
            if (IsIconic(e->settingsHwnd) || !IsWindowVisible(e->settingsHwnd))
                ShowWindow(e->settingsHwnd, SW_SHOWNOACTIVATE);
            // Do not use SW_RESTORE or SW_SHOW here: they can activate a
            // window. Activation is an explicit final, fenced step.
            if (ownsSettingsPresentation() && IsWindowVisible(e->settingsHwnd) && !IsIconic(e->settingsHwnd))
                SetForegroundWindow(e->settingsHwnd);
        }
    });
}

void lumiere_win_ui_set_reply_mode(void* handle, int text_only, unsigned long long revision) {
    auto* e=static_cast<UiEngine*>(handle);
    if (!e || !revision || (text_only!=0 && text_only!=1)) return;
    const auto apply=[e,text_only,revision] {
        if (revision<=e->replyModeRevision) return;
        e->replyModeRevision=revision;
        e->replyTextOnly=text_only!=0;
        refreshReplyModeControl(e);
    };
    // Two quick clicks must observe one another even if the native message queue
    // hasn't drained yet. Startup from a foreign thread remains marshalled.
    if (GetCurrentThreadId()==e->threadId.load()) apply();
    else postCommand(e,apply);
}

void lumiere_win_ui_set_interface_language(void* handle, const char* raw_confirmed,
                                           unsigned long long request_id) {
    try {
        // Strict bounded whitelist on the caller thread; raw is borrowed
        // only for this call and only the index crosses threads. Invalid
        // or null is a no-op: no fallback, bootstrap not consumed, a valid
        // scheduled ACK never overwritten.
        const int index = lumiere_interface::languageIndexForWire(raw_confirmed);
        if (index < 0) return;
        UiEngine* e = static_cast<UiEngine*>(handle);
        if (!retainRegisteredEngine(e)) return;
        struct Release { UiEngine* e; ~Release() { releaseEngine(e); } } release{e};
        if (e->stopRequested.load()) return;
        bool schedule = false;
        {
            std::lock_guard<std::mutex> lock(e->interfaceAckMutex);
            if (e->interfaceAckHas) {
                // Monotonic mailbox: highest ID wins, first same-ID wins,
                // bootstrap never replaces a positive ACK.
                if (request_id < e->interfaceAckId) return;
                if (request_id == e->interfaceAckId) return;
            }
            e->interfaceAckHas = true;
            e->interfaceAckIndex = index;
            e->interfaceAckId = request_id;
            if (!e->interfaceAckScheduled) {
                e->interfaceAckScheduled = true;
                schedule = true;
            }
        }
        // Always queued, even from the UI thread / reentrant fireAction.
        if (schedule && !postCommand(e, [e] { deliverInterfaceLanguageAck(e); })) {
            std::lock_guard<std::mutex> lock(e->interfaceAckMutex);
            e->interfaceAckScheduled = false; // slot kept; next call retries
        }
    } catch (...) {
        // ABI boundary: never throw into Swift.
    }
}

void lumiere_win_ui_settings_set_go_models(void* handle,const char* request_id_utf8,
                                             const char* ids_json_utf8,const char* message_utf8) {
    lumiere_win_ui_settings_set_go_models_reviewed(handle,request_id_utf8,ids_json_utf8,message_utf8,nullptr,0);
}

void lumiere_win_ui_settings_set_go_models_reviewed(void* handle,const char* request_id_utf8,
    const char* ids_json_utf8,const char* message_utf8,const uint8_t* cells,size_t byte_count) {
    UiEngine* e=static_cast<UiEngine*>(handle);
    if (!e || !request_id_utf8 || !*request_id_utf8) return;
    const auto caption=LumiereSettingsCaption::fromBytes(cells,byte_count);
    postCommand(e,[e,id=std::string(request_id_utf8), json=std::string(ids_json_utf8?ids_json_utf8:"[]"),
                   message=std::string(message_utf8 ? message_utf8 : ""),caption] {
        if (id!=e->goModelsPending || !e->settingsHwnd || !IsWindowVisible(e->settingsHwnd) ||
            e->localOnly || providerLabelUtf8(e->selectedProvider)!="OpenCode (Plano Go)") return;
        invalidateGoModels(e);
        const bool ok=parseGoModelIDs(json,e->goModels) && !e->goModels.empty();
        if (ok) e->goModelsLoadedID=id;
        SetWindowTextW(e->settingsGoModelsButton,ok ? uiText("464433a5be8133c3") : uiText("603db5ed5c71e007"));
        e->settingsStatusOk=ok ? 1 : 0;
        e->settingsStatusCaption=ok ? LumiereSettingsCaption::native("e71517661a5f5765") :
            (message.empty() ? LumiereSettingsCaption::native("eda0c8db8861cc57") : caption);
        e->settingsStatusText=ok ? uiTextUtf8("e71517661a5f5765") :
            (message.empty() ? uiTextUtf8("eda0c8db8861cc57") : message);
        relabelSettingsStatus(e);
        InvalidateRect(e->settingsHwnd,&e->settingsLayout.statusSlot,FALSE);
    });
}

void lumiere_win_ui_settings_set_connection_receipt(void* handle, unsigned long long request_id, const char* message_utf8, int ok) {
    lumiere_win_ui_settings_set_connection_receipt_reviewed(handle,request_id,message_utf8,nullptr,0,ok);
}

void lumiere_win_ui_settings_set_connection_receipt_reviewed(void* handle,unsigned long long request_id,
    const char* message_utf8,const uint8_t* cells,size_t byte_count,int ok) {
    UiEngine* e=static_cast<UiEngine*>(handle);
    if (!e || !request_id || (ok!=0 && ok!=1)) return;
    const auto caption=LumiereSettingsCaption::fromBytes(cells,byte_count);
    postCommand(e,[e,request_id,message=std::string(message_utf8 ? message_utf8 : ""),ok,caption] {
        HWND hwnd=e->settingsHwnd;
        const bool available=e->sessionAvailable && !e->stopRequested.load() && hwnd && IsWindowVisible(hwnd) && !IsIconic(hwnd);
        if (!e->connectionReceipt.accept(request_id,reinterpret_cast<std::uintptr_t>(hwnd),e->settingsGeneration,available)) return;
        e->settingsStatusCaption=caption;
        e->settingsStatusText=message; e->settingsStatusOk=ok;
        relabelSettingsStatus(e);
        InvalidateRect(hwnd,nullptr,FALSE); // never activates/reopens the dialog
    });
}

void lumiere_win_ui_settings_set_test_result(void* handle, const char* message_utf8, int ok) {
    lumiere_win_ui_settings_set_test_result_reviewed(handle,message_utf8,nullptr,0,ok);
}

void lumiere_win_ui_settings_set_test_result_reviewed(void* handle,const char* message_utf8,
    const uint8_t* cells,size_t byte_count,int ok) {
    UiEngine* e = static_cast<UiEngine*>(handle);
    if (!e) return;
    const auto caption=LumiereSettingsCaption::fromBytes(cells,byte_count);
    postCommand(e, [e, message = std::string(message_utf8 ? message_utf8 : ""), ok,caption] {
        e->settingsStatusCaption=caption;
        e->settingsStatusText = message;
        relabelSettingsStatus(e);
        e->settingsStatusOk = ok;
        if (e->settingsHwnd) InvalidateRect(e->settingsHwnd, nullptr, FALSE);
    });
}

void lumiere_win_ui_settings_set_save_receipt(void* handle,unsigned long long request_id,
    const char* message_utf8,const uint8_t* cells,size_t byte_count,int ok,int terminal) {
    UiEngine* e=static_cast<UiEngine*>(handle);
    if (!e || !request_id || (ok!=0 && ok!=1) || (terminal!=0 && terminal!=1)) return;
    const auto caption=LumiereSettingsCaption::fromBytes(cells,byte_count);
    postCommand(e,[e,request_id,message=std::string(message_utf8 ? message_utf8 : ""),ok,terminal,caption] {
        HWND hwnd=e->settingsHwnd;
        const bool available=e->sessionAvailable && !e->stopRequested.load() && hwnd && IsWindowVisible(hwnd) && !IsIconic(hwnd);
        if (!e->saveReceipt.accept(request_id,reinterpret_cast<std::uintptr_t>(hwnd),e->settingsGeneration,available,terminal!=0)) return;
        e->settingsStatusCaption=caption;
        e->settingsStatusText=message; e->settingsStatusOk=ok;
        relabelSettingsStatus(e);
        InvalidateRect(hwnd,nullptr,FALSE); // presentation only; never Save, activate, re-open or retry
    });
}

int lumiere_win_ui_set_hotkey(void* handle, unsigned int modifiers, unsigned int vk) {
    UiEngine* e = static_cast<UiEngine*>(handle);
    if (!e || !hostWindow(e)) return 0;
    auto apply = [e, modifiers, vk]() -> int {
        const UINT oldMods = e->registeredHotkeyMods, oldVk = e->registeredHotkeyVk;
        if (e->pillState!=0 || e->queuedConfirmations.load() || e->reviewHwnd) return 0;
        if (!lumiere_invocation_hotkey::supported(modifiers,vk)) {
            e->hotkeyRetired=lumiere_invocation_hotkey::retired(modifiers,vk);
            e->hotkeyChangeFailed=true; return 0;
        }
        e->hotkeyRetired=false;
        if (oldVk && oldVk == vk && oldMods == modifiers) { e->hotkeyChangeFailed=false; return 1; }
        if (oldVk && !UnregisterHotKey(hostWindow(e), HOTKEY_ID)) { e->hotkeyChangeFailed=true; return 0; }
        e->registeredHotkeyVk = e->registeredHotkeyMods = 0;
        auto refreshTip=[&] {
            e->trayTipKind = e->registeredHotkeyVk ? 0
                : e->hotkeyDisabled ? 1 : 3;
            refreshTrayTip(e);
        };
        if (!vk) {
            e->hotkeyDisabled=true; e->hotkeyChangeFailed=false; refreshTip(); return 1;
        }
        if (RegisterHotKey(hostWindow(e), HOTKEY_ID, modifiers | MOD_NOREPEAT, vk)) {
            e->registeredHotkeyMods=modifiers; e->registeredHotkeyVk=vk;
            e->hotkeyDisabled=false; e->hotkeyChangeFailed=false; refreshTip(); return 1;
        }
        // If the new combination is in use, attempt to restore the previous working shortcut.
        if (vk && lumiere_invocation_hotkey::canRegister(oldMods,oldVk) && RegisterHotKey(hostWindow(e), HOTKEY_ID, oldMods | MOD_NOREPEAT, oldVk)) {
            e->registeredHotkeyMods = oldMods;
            e->registeredHotkeyVk = oldVk;
        }
        e->hotkeyChangeFailed=true;
        refreshTip();
        return 0;
    };
    if (GetCurrentThreadId() == e->threadId) return apply();
    struct Completion {
        HANDLE done = CreateEventW(nullptr, TRUE, FALSE, nullptr);
        std::atomic<int> result{0};
        std::atomic<bool> abandoned{false};
        ~Completion() { if (done) CloseHandle(done); }
    };
    auto state = std::make_shared<Completion>();
    if (!state->done) return 0;
    postCommand(e, [state, apply] {
        if (!state->abandoned.load()) state->result.store(apply());
        SetEvent(state->done);
    });
    if (WaitForSingleObject(state->done, 3000) == WAIT_OBJECT_0) return state->result.load();
    state->abandoned.store(true);
    return 0;
}

} // extern "C"
