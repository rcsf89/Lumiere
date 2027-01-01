// UI Automation bridge: COM implementation behind the plain C ABI in
// lumiere_uia.h. Swift cannot import UIAutomation.h (C++ COM interfaces),
// so every UIA call lives here and Swift sees only JSON and integer codes.

#include "lumiere_uia.h"
#include "uia_event_lifetime.h"
#include "uia_privacy_bounds.h"
#include "uia_walk_budget.h"
#include "uia_field_privacy.h"
#include "uia_media_slider_receipt.h"
#include "uia_a11y_wakeup.h"
#include "uia_cache_policy.h"

#include <windows.h>
#include <UIAutomation.h>

#include <cctype>
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <list>
#include <memory>
#include <mutex>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>

namespace {

template <typename T>
struct ComPtr {
    T* ptr = nullptr;
    ComPtr() = default;
    explicit ComPtr(T* raw) : ptr(raw) {}
    ComPtr(const ComPtr&) = delete;
    ComPtr& operator=(const ComPtr&) = delete;
    ComPtr(ComPtr&& other) noexcept : ptr(other.ptr) { other.ptr = nullptr; }
    ComPtr& operator=(ComPtr&& other) noexcept {
        if (this != &other) {
            reset();
            ptr = other.ptr;
            other.ptr = nullptr;
        }
        return *this;
    }
    ~ComPtr() { reset(); }
    void reset() {
        if (ptr) {
            ptr->Release();
            ptr = nullptr;
        }
    }
    T* get() const { return ptr; }
    T** out() {
        reset();
        return &ptr;
    }
    T* operator->() const { return ptr; }
    explicit operator bool() const { return ptr != nullptr; }
};

// Swift calls in from arbitrary cooperative threads that never initialized
// COM. Cross-process pattern calls (ValuePattern etc.) fail marshaling on
// such threads even though basic/cached element reads succeed, so every
// entry point initializes the calling thread first.
void ensureThreadCOM() {
    static thread_local bool initialized = false;
    if (!initialized) {
        HRESULT ignored = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
        (void)ignored;
        initialized = true;
    }
}

IUIAutomation* sharedUIA() {
    static ComPtr<IUIAutomation> uia;
    static std::once_flag once;
    std::call_once(once, [] {
        // Never CoUninitialize: the automation object lives for the process.
        HRESULT ignored = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
        (void)ignored;
        IUIAutomation* raw = nullptr;
        if (SUCCEEDED(CoCreateInstance(CLSID_CUIAutomation, nullptr, CLSCTX_INPROC_SERVER, IID_IUIAutomation, reinterpret_cast<void**>(&raw)))) {
            // UIA can race its first provider/root and control-walker initialization.
            // Warm both up before another caller can obtain the shared object.
            if (raw) {
                ComPtr<IUIAutomationElement> first;
                ComPtr<IUIAutomationTreeWalker> walker;
                raw->GetRootElement(first.out());
                raw->get_ControlViewWalker(walker.out());
                uia.ptr = raw;
            }
        }
    });
    return uia.get();
}

std::string utf8FromBSTR(BSTR bstr) {
    if (!bstr) return "";
    int needed = WideCharToMultiByte(CP_UTF8, 0, bstr, -1, nullptr, 0, nullptr, nullptr);
    if (needed <= 1) return "";
    std::string out(static_cast<size_t>(needed - 1), '\0');
    WideCharToMultiByte(CP_UTF8, 0, bstr, -1, out.data(), needed, nullptr, nullptr);
    return out;
}

BSTR bstrFromUtf8(const char* text) {
    if (!text) return SysAllocString(L"");
    int needed = MultiByteToWideChar(CP_UTF8, 0, text, -1, nullptr, 0);
    if (needed <= 0) return SysAllocString(L"");
    std::wstring wide(static_cast<size_t>(needed - 1), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, text, -1, wide.data(), needed);
    return SysAllocStringLen(wide.data(), static_cast<UINT>(wide.size()));
}

std::string jsonEscape(const std::string& input) {
    std::string out;
    out.reserve(input.size() + 2);
    for (unsigned char c : input) {
        switch (c) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default:
                if (c < 0x20) {
                    char buffer[8];
                    snprintf(buffer, sizeof(buffer), "\\u%04x", c);
                    out += buffer;
                } else {
                    out += static_cast<char>(c);
                }
        }
    }
    return out;
}

std::string runtimeIdString(IUIAutomationElement* element, bool cached = false) {
    // RuntimeId has no Current* getter on IUIAutomationElement; read it as a property.
    VARIANT value;
    VariantInit(&value);
    const HRESULT read = cached ? element->GetCachedPropertyValue(UIA_RuntimeIdPropertyId, &value)
                                : element->GetCurrentPropertyValue(UIA_RuntimeIdPropertyId, &value);
    if (FAILED(read) || value.vt != (VT_ARRAY | VT_I4) || !value.parray) {
        VariantClear(&value);
        return "";
    }
    SAFEARRAY* array = value.parray;
    value.parray = nullptr;
    VariantClear(&value);
    long lower = 0;
    long upper = -1;
    SafeArrayGetLBound(array, 1, &lower);
    SafeArrayGetUBound(array, 1, &upper);
    std::string out;
    LONG* data = nullptr;
    if (SUCCEEDED(SafeArrayAccessData(array, reinterpret_cast<void**>(&data))) && data) {
        for (long i = lower; i <= upper; ++i) {
            if (!out.empty()) out += ",";
            out += std::to_string(data[i]);
        }
        SafeArrayUnaccessData(array);
    }
    SafeArrayDestroy(array);
    return out;
}

// Bounded runtime-id -> element handle cache. Snapshots visit hundreds of
// nodes per call; resolveElement would otherwise re-walk the desktop tree
// for every pinned/actioned element. Entries hold their own AddRef and are
// evicted FIFO once the bound is hit; resolveElement re-verifies the
// runtime id before trusting a hit, so a recycled runtime id can never
// alias a different element.
class ElementHandleCache {
public:
    static constexpr size_t kMaxEntries = 2048;

    void put(const std::string& id, IUIAutomationElement* element) {
        if (id.empty() || !element) return;
        std::lock_guard<std::mutex> lock(mutex_);
        if (entries_.find(id) != entries_.end()) return;
        if (entries_.size() >= kMaxEntries && !order_.empty()) {
            const std::string& oldest = order_.front();
            auto it = entries_.find(oldest);
            if (it != entries_.end()) {
                it->second.element->Release();
                entries_.erase(it);
            }
            order_.pop_front();
        }
        element->AddRef();
        auto orderIt = order_.insert(order_.end(), id);
        const auto generation = nextGeneration_ == UINT64_MAX ? 0 : nextGeneration_++;
        entries_.emplace(id, Entry{element, orderIt, generation});
    }

    // Returns an AddRef'd element (caller owns the reference) or nullptr.
    IUIAutomationElement* get(const std::string& id, uint64_t* generation = nullptr) {
        std::lock_guard<std::mutex> lock(mutex_);
        auto it = entries_.find(id);
        if (it == entries_.end()) return nullptr;
        if (generation) *generation = it->second.generation;
        it->second.element->AddRef();
        return it->second.element;
    }

    bool stillCurrent(const std::string& id, IUIAutomationElement* element, uint64_t generation) {
        if (!generation) return false;
        std::lock_guard<std::mutex> lock(mutex_);
        const auto it = entries_.find(id);
        return it != entries_.end() && it->second.element == element && it->second.generation == generation;
    }

    void remove(const std::string& id) {
        std::lock_guard<std::mutex> lock(mutex_);
        auto it = entries_.find(id);
        if (it == entries_.end()) return;
        it->second.element->Release();
        order_.erase(it->second.orderIt);
        entries_.erase(it);
    }

private:
    struct Entry {
        IUIAutomationElement* element;
        std::list<std::string>::iterator orderIt;
        uint64_t generation;
    };
    std::mutex mutex_;
    uint64_t nextGeneration_ = 1;
    std::unordered_map<std::string, Entry> entries_;
    std::list<std::string> order_;
};

ElementHandleCache& elementHandleCache() {
    static ElementHandleCache cache;
    return cache;
}

// Names must match the SDK constants, not hand-copied numbers: several
// ids sit one slot away from a different control type (50020 is Text,
// 50027 is Thumb, 50033 is Pane), and a shifted table silently feeds the
// gate wrong roles.
std::string controlTypeName(int id, bool* recognized = nullptr) {
    if (recognized) *recognized = true;
    switch (id) {
        case UIA_ButtonControlTypeId: return "Button";
        case UIA_CalendarControlTypeId: return "Calendar";
        case UIA_CheckBoxControlTypeId: return "CheckBox";
        case UIA_ComboBoxControlTypeId: return "ComboBox";
        case UIA_EditControlTypeId: return "Edit";
        case UIA_HyperlinkControlTypeId: return "Hyperlink";
        case UIA_ImageControlTypeId: return "Image";
        case UIA_ListItemControlTypeId: return "ListItem";
        case UIA_ListControlTypeId: return "List";
        case UIA_MenuControlTypeId: return "Menu";
        case UIA_MenuBarControlTypeId: return "MenuBar";
        case UIA_MenuItemControlTypeId: return "MenuItem";
        case UIA_ProgressBarControlTypeId: return "ProgressBar";
        case UIA_RadioButtonControlTypeId: return "RadioButton";
        case UIA_ScrollBarControlTypeId: return "ScrollBar";
        case UIA_SliderControlTypeId: return "Slider";
        case UIA_SpinnerControlTypeId: return "Spinner";
        case UIA_StatusBarControlTypeId: return "StatusBar";
        case UIA_TabControlTypeId: return "Tab";
        case UIA_TabItemControlTypeId: return "TabItem";
        case UIA_TextControlTypeId: return "Text";
        case UIA_ToolBarControlTypeId: return "ToolBar";
        case UIA_ToolTipControlTypeId: return "ToolTip";
        case UIA_TreeControlTypeId: return "Tree";
        case UIA_TreeItemControlTypeId: return "TreeItem";
        case UIA_CustomControlTypeId: return "Custom";
        case UIA_GroupControlTypeId: return "Group";
        case UIA_ThumbControlTypeId: return "Thumb";
        case UIA_DataGridControlTypeId: return "DataGrid";
        case UIA_DataItemControlTypeId: return "DataItem";
        case UIA_DocumentControlTypeId: return "Document";
        case UIA_SplitButtonControlTypeId: return "SplitButton";
        case UIA_WindowControlTypeId: return "Window";
        case UIA_PaneControlTypeId: return "Pane";
        case UIA_HeaderControlTypeId: return "Header";
        case UIA_HeaderItemControlTypeId: return "HeaderItem";
        case UIA_TableControlTypeId: return "Table";
        case UIA_TitleBarControlTypeId: return "TitleBar";
        case UIA_SeparatorControlTypeId: return "Separator";
        default:
            if (recognized) *recognized = false;
            return "ControlType" + std::to_string(id);
    }
}

struct NodeInfo {
    std::string runtimeId;
    std::string name;
    std::string roleName;
    std::string value;
    std::string className;
    std::string help;
    std::string framework;
    std::string automationId;
    std::string aria;
    int toggleState = -1;  // ToggleState, -1 without the pattern
    bool dialog = false;
    bool modal = false;
    bool scrollAvailable = false;
    bool textAvailable = false;
    bool rangeAvailable = false;
    bool hasRange = false;
    double rangeValue = 0, rangeMin = 0, rangeMax = 0;
    int controlType = 0;
    int pid = 0;
    int depth = 0;
    int parentIndex = -1;
    bool hasValue = false;
    bool enabled = true;
    bool focusable = false;
    bool focused = false;
    bool offscreen = false;
    bool password = false;
    bool selected = false;
    bool hasRect = false;
    bool hasPrivacyRect = false;
    bool invokeAvailable = false;
    bool toggleAvailable = false;
    bool expandCollapseAvailable = false;
    bool selectionItemAvailable = false;
    bool valueAvailable = false;
    bool scrollItemAvailable = false;
    RECT rect{}, privacyRect{};
};

bool cachedString(IUIAutomationElement* element, PROPERTYID id, std::string& out) {
    VARIANT value;
    VariantInit(&value);
    HRESULT hr = element->GetCachedPropertyValue(id, &value);
    bool ok = SUCCEEDED(hr) && value.vt == VT_BSTR && value.bstrVal != nullptr;
    if (ok) out = utf8FromBSTR(value.bstrVal);
    VariantClear(&value);
    return ok;
}

bool cachedBool(IUIAutomationElement* element, PROPERTYID id, bool& out) {
    VARIANT value;
    VariantInit(&value);
    HRESULT hr = element->GetCachedPropertyValue(id, &value);
    bool ok = SUCCEEDED(hr) && value.vt == VT_BOOL;
    if (ok) out = value.boolVal != VARIANT_FALSE;
    VariantClear(&value);
    return ok;
}

// Do not accept UIA's substitute VARIANT_FALSE for an unsupported property.
// Only an actual provider-supplied BOOL, cached or read live, is evidence.
bool explicitBooleanProperty(IUIAutomationElement* element, PROPERTYID id, bool cached, bool& out) {
    VARIANT value;
    VariantInit(&value);
    const HRESULT hr = cached
        ? element->GetCachedPropertyValueEx(id, TRUE, &value)
        : element->GetCurrentPropertyValueEx(id, TRUE, &value);
    const bool isBool = value.vt == VT_BOOL;
    const bool known = lumiere_uia_field_privacy::explicitBool(hr == S_OK, isBool, isBool ? value.boolVal : 0, out);
    VariantClear(&value);
    return known;
}

bool cachedInt(IUIAutomationElement* element, PROPERTYID id, int& out) {
    VARIANT value;
    VariantInit(&value);
    HRESULT hr = element->GetCachedPropertyValue(id, &value);
    bool ok = SUCCEEDED(hr) && value.vt == VT_I4;
    if (ok) out = static_cast<int>(value.lVal);
    VariantClear(&value);
    return ok;
}

bool cachedDouble(IUIAutomationElement* element, PROPERTYID id, double& out) {
    VARIANT value;
    VariantInit(&value);
    bool ok = SUCCEEDED(element->GetCachedPropertyValue(id, &value)) && value.vt == VT_R8 && std::isfinite(value.dblVal);
    if (ok) out = value.dblVal;
    VariantClear(&value);
    return ok;
}

enum class CachedRectResult { missing, malformed, valid };

CachedRectResult cachedRect(IUIAutomationElement* element, RECT& action, RECT& privacy, bool& hasPrivacy) {
    hasPrivacy = false;
    VARIANT value;
    VariantInit(&value);
    const HRESULT hr = element->GetCachedPropertyValue(UIA_BoundingRectanglePropertyId, &value);
    if (FAILED(hr) || value.vt == VT_EMPTY || value.vt == VT_NULL || value.vt == VT_UNKNOWN) {
        VariantClear(&value);
        return CachedRectResult::missing;
    }
    if (value.vt != (VT_ARRAY | VT_R8) || !value.parray) {
        VariantClear(&value);
        return CachedRectResult::malformed;
    }
    SAFEARRAY* array = value.parray;
    value.parray = nullptr;
    VariantClear(&value);
    CachedRectResult result = CachedRectResult::malformed;
    LONG lower = 0, upper = 0;
    if (SafeArrayGetDim(array) == 1 && SUCCEEDED(SafeArrayGetLBound(array,1,&lower))
        && SUCCEEDED(SafeArrayGetUBound(array,1,&upper))
        && lumiere_uia_bounds::isFourDoubleArray(1,lower,upper,SafeArrayGetElemsize(array))) {
        DOUBLE* data = nullptr;
        if (SUCCEEDED(SafeArrayAccessData(array, reinterpret_cast<void**>(&data)))) {
            lumiere_uia_bounds::Pair bounds{};
            if (lumiere_uia_bounds::convert(data,bounds,hasPrivacy)) {
                action = {bounds.action.left,bounds.action.top,bounds.action.right,bounds.action.bottom};
                privacy = {bounds.privacy.left,bounds.privacy.top,bounds.privacy.right,bounds.privacy.bottom};
                result = CachedRectResult::valid;
            }
            SafeArrayUnaccessData(array);
        }
    }
    SafeArrayDestroy(array);
    return result;
}

// Truncate to maxBytes without splitting a UTF-8 sequence (snapshot JSON
// must stay valid UTF-8 for the Swift decoder).
std::string truncateUtf8(const std::string& input, size_t maxBytes) {
    if (input.size() <= maxBytes) return input;
    size_t cut = maxBytes;
    while (cut > 0 && (static_cast<unsigned char>(input[cut]) & 0xC0) == 0x80) {
        cut--;
    }
    return input.substr(0, cut);
}

// The page of a browser (or of an app made of one), not a text document: browsers expose the page root as Document.
bool isWebDocument(const NodeInfo& node) {
    return node.controlType == UIA_DocumentControlTypeId
        && (node.framework == "Chrome" || node.framework == "Gecko" || node.framework == "InternetExplorer" || node.framework == "MicrosoftEdge");
}

// `prefetched`: the walker already brought the cached properties with the element, in the same call.
NodeInfo readNode(IUIAutomationElement* element, IUIAutomationCacheRequest* cache, int depth, const std::string& focusedId,
                  bool prefetched = false) {
    NodeInfo node;
    node.depth = depth;
    if (prefetched) node.runtimeId = runtimeIdString(element, true);
    if (node.runtimeId.empty()) node.runtimeId = runtimeIdString(element);
    elementHandleCache().put(node.runtimeId, element);
    node.focused = !focusedId.empty() && node.runtimeId == focusedId;
    ComPtr<IUIAutomationElement> updated;
    IUIAutomationElement* cachedSource = element;
    bool cacheBuilt = prefetched;
    if (cache && !prefetched) {
        if (SUCCEEDED(element->BuildUpdatedCache(cache, updated.out())) && updated) {
            cachedSource = updated.get();
            cacheBuilt = true;
        }
    }
    const bool nameSupplied = cachedString(cachedSource, UIA_NamePropertyId, node.name);
    cachedString(cachedSource, UIA_ClassNamePropertyId, node.className);
    cachedString(cachedSource, UIA_HelpTextPropertyId, node.help);
    cachedString(cachedSource, UIA_FrameworkIdPropertyId, node.framework);
    cachedString(cachedSource, UIA_AutomationIdPropertyId, node.automationId);
    cachedString(cachedSource, UIA_AriaPropertiesPropertyId, node.aria);
    cachedBool(cachedSource, UIA_IsDialogPropertyId, node.dialog);
    cachedBool(cachedSource, UIA_WindowIsModalPropertyId, node.modal);
    cachedBool(cachedSource, UIA_IsScrollPatternAvailablePropertyId, node.scrollAvailable);
    cachedBool(cachedSource, UIA_IsTextPatternAvailablePropertyId, node.textAvailable);
    cachedBool(cachedSource, UIA_IsRangeValuePatternAvailablePropertyId, node.rangeAvailable);
    node.hasRange = node.rangeAvailable && cachedDouble(cachedSource, UIA_RangeValueValuePropertyId, node.rangeValue)
        && cachedDouble(cachedSource, UIA_RangeValueMinimumPropertyId, node.rangeMin)
        && cachedDouble(cachedSource, UIA_RangeValueMaximumPropertyId, node.rangeMax);
    cachedInt(cachedSource, UIA_ControlTypePropertyId, node.controlType);
    cachedInt(cachedSource, UIA_ProcessIdPropertyId, node.pid);
    cachedBool(cachedSource, UIA_IsEnabledPropertyId, node.enabled);
    const bool focusabilityKnown = explicitBooleanProperty(cachedSource, UIA_IsKeyboardFocusablePropertyId, true, node.focusable);
    cachedBool(cachedSource, UIA_IsOffscreenPropertyId, node.offscreen);
    cachedBool(cachedSource, UIA_SelectionItemIsSelectedPropertyId, node.selected);
    cachedBool(cachedSource, UIA_IsInvokePatternAvailablePropertyId, node.invokeAvailable);
    cachedBool(cachedSource, UIA_IsTogglePatternAvailablePropertyId, node.toggleAvailable);
    if (node.toggleAvailable) cachedInt(cachedSource, UIA_ToggleToggleStatePropertyId, node.toggleState);
    cachedBool(cachedSource, UIA_IsExpandCollapsePatternAvailablePropertyId, node.expandCollapseAvailable);
    cachedBool(cachedSource, UIA_IsSelectionItemPatternAvailablePropertyId, node.selectionItemAvailable);
    cachedBool(cachedSource, UIA_IsValuePatternAvailablePropertyId, node.valueAvailable);
    cachedBool(cachedSource, UIA_IsScrollItemPatternAvailablePropertyId, node.scrollItemAvailable);
    {
        bool password = false;
        const bool passwordKnown = explicitBooleanProperty(cachedSource, UIA_IsPasswordPropertyId, true, password)
            || explicitBooleanProperty(element, UIA_IsPasswordPropertyId, false, password);
        node.password = lumiere_uia_field_privacy::classify(node.controlType, UIA_EditControlTypeId,
            UIA_DocumentControlTypeId, UIA_CustomControlTypeId, passwordKnown, password, focusabilityKnown, node.focusable,
            node.textAvailable, node.valueAvailable, [&] {
                CONTROLTYPEID actual = 0;
                return element->get_CurrentControlType(&actual) == S_OK ? static_cast<int>(actual) : 0;
            }, [&](int resolvedType) {
                bool recognized = false;
                node.roleName = controlTypeName(resolvedType, &recognized);
                return recognized;
            });
    }
    const auto rectStatus = cachedRect(cachedSource, node.rect, node.privacyRect, node.hasPrivacyRect);
    node.hasRect = rectStatus == CachedRectResult::valid;
    // Trust a supplied empty name from the batched cache; re-read live
    // only on cache-build failure or a cached miss (uia_cache_policy.h).
    if (lumiere_uia_cache_policy::liveNameFallback(cacheBuilt, nameSupplied, node.name.empty())) {
        BSTR bstr = nullptr;
        if (SUCCEEDED(element->get_CurrentName(&bstr)) && bstr) {
            node.name = utf8FromBSTR(bstr);
            SysFreeString(bstr);
        }
    }
    if (lumiere_uia_cache_policy::liveRectFallback(
            rectStatus == CachedRectResult::valid ? lumiere_uia_cache_policy::CachedValue::supplied
            : rectStatus == CachedRectResult::malformed ? lumiere_uia_cache_policy::CachedValue::malformed
            : lumiere_uia_cache_policy::CachedValue::missing)) {
        node.hasRect = SUCCEEDED(element->get_CurrentBoundingRectangle(&node.rect))
            && lumiere_uia_bounds::validInteger({node.rect.left,node.rect.top,node.rect.right,node.rect.bottom},false);
        // The live integer RECT is retained only for action geometry.
        // It cannot prove the original fractional mask edges. A secure
        // field without a valid cached rectangle will block capture.
    }
    if (!node.password) {
        // ValuePattern where offered (Edit, Document, and rich editors that
        // expose it despite a Custom control type, like modern Notepad).
        if (node.valueAvailable && cachedString(cachedSource, UIA_ValueValuePropertyId, node.value)) {
            // An address is only useful whole.
            node.value = truncateUtf8(node.value, isWebDocument(node) ? 4096 : 500);
            node.hasValue = true;
        }
        if (!node.hasValue && node.focusable && node.textAvailable && !isWebDocument(node)) {
            // TextPattern fallback for focusable rich-text surfaces.
            ComPtr<IUIAutomationTextPattern> textPattern;
            if (SUCCEEDED(element->GetCurrentPatternAs(UIA_TextPatternId, __uuidof(IUIAutomationTextPattern), reinterpret_cast<void**>(textPattern.out()))) && textPattern) {
                ComPtr<IUIAutomationTextRange> range;
                if (SUCCEEDED(textPattern->get_DocumentRange(range.out())) && range) {
                    BSTR bstr = nullptr;
                    if (SUCCEEDED(range->GetText(500, &bstr)) && bstr) {
                        node.value = truncateUtf8(utf8FromBSTR(bstr), 500);
                        node.hasValue = true;
                        SysFreeString(bstr);
                    }
                }
            }
        }
    }
    return node;
}

bool isInteractive(const NodeInfo& node) {
    if (node.focusable) return true;
    switch (node.controlType) {
        case UIA_ButtonControlTypeId: case UIA_CheckBoxControlTypeId: case UIA_ComboBoxControlTypeId:
        case UIA_EditControlTypeId: case UIA_HyperlinkControlTypeId: case UIA_ListItemControlTypeId:
        case UIA_MenuItemControlTypeId: case UIA_RadioButtonControlTypeId: case UIA_SliderControlTypeId:
        case UIA_SplitButtonControlTypeId: case UIA_TabItemControlTypeId: case UIA_DataGridControlTypeId:
        case UIA_DataItemControlTypeId: case UIA_TreeItemControlTypeId: case UIA_ThumbControlTypeId:
            return true;
        default:
            return false;
    }
}

std::string elementJson(const NodeInfo& node) {
    std::string out = "{";
    out += "\"id\":\"" + jsonEscape(node.runtimeId) + "\"";
    out += ",\"name\":\"" + jsonEscape(node.name) + "\"";
    out += ",\"role\":\"" + jsonEscape(node.roleName) + "\"";
    out += ",\"rect\":";
    if (node.hasRect) {
        out += "[" + std::to_string(node.rect.left) + "," + std::to_string(node.rect.top) + "," +
               std::to_string(node.rect.right - node.rect.left) + "," + std::to_string(node.rect.bottom - node.rect.top) + "]";
    } else {
        out += "null";
    }
    out += ",\"privacy_rect\":";
    if (node.hasPrivacyRect) {
        const RECT& p = node.privacyRect;
        out += "[" + std::to_string(p.left) + "," + std::to_string(p.top) + "," +
               std::to_string(int64_t(p.right) - p.left) + "," + std::to_string(int64_t(p.bottom) - p.top) + "]";
    } else { out += "null"; }
    out += ",\"enabled\":" + std::string(node.enabled ? "true" : "false");
    out += ",\"focusable\":" + std::string(node.focusable ? "true" : "false");
    out += ",\"focused\":" + std::string(node.focused ? "true" : "false");
    out += ",\"offscreen\":" + std::string(node.offscreen ? "true" : "false");
    out += ",\"password\":" + std::string(node.password ? "true" : "false");
    out += ",\"value\":";
    if (node.hasValue && !node.password) {
        out += "\"" + jsonEscape(node.value) + "\"";
    } else {
        out += "null";
    }
    out += ",\"depth\":" + std::to_string(node.depth);
    out += ",\"parent\":" + (node.parentIndex >= 0 ? std::to_string(node.parentIndex) : std::string("null"));
    out += ",\"pid\":" + std::to_string(node.pid);
    out += ",\"class_name\":\"" + jsonEscape(node.className) + "\"";
    out += ",\"help\":\"" + jsonEscape(node.help) + "\"";
    out += ",\"selected\":" + std::string(node.selected ? "true" : "false");
    out += ",\"framework\":\"" + jsonEscape(node.framework) + "\"";
    out += ",\"automation_id\":\"" + jsonEscape(node.automationId) + "\"";
    out += ",\"web\":" + std::string(isWebDocument(node) ? "true" : "false");
    out += ",\"dialog\":" + std::string(node.dialog || node.modal || node.className == "#32770" ? "true" : "false");
    out += ",\"scrolls\":" + std::string(node.scrollAvailable ? "true" : "false");
    out += ",\"multiline\":" + std::string(node.aria.find("multiline=true") != std::string::npos ? "true" : "false");
    if (node.toggleState >= 0) out += ",\"toggle\":" + std::to_string(node.toggleState);
    if (node.hasRange) {
        out += ",\"range\":[" + std::to_string(node.rangeValue) + "," + std::to_string(node.rangeMin) + "," + std::to_string(node.rangeMax) + "]";
    }
    std::vector<std::string> actions;
    if (node.invokeAvailable || node.toggleAvailable || node.selectionItemAvailable) {
        actions.emplace_back("AXPress");
    }
    if (node.toggleAvailable) actions.emplace_back("AXToggle");
    if (node.selectionItemAvailable) actions.emplace_back("AXSelect");
    if (node.expandCollapseAvailable) {
        actions.emplace_back("AXExpand");
        actions.emplace_back("AXCollapse");
    }
    if (node.rangeAvailable && node.controlType == UIA_SliderControlTypeId) {
        actions.emplace_back("AXIncrement");
        actions.emplace_back("AXDecrement");
    }
    if (node.focusable) actions.emplace_back("AXFocus");
    out += ",\"actions\":[";
    for (size_t i = 0; i < actions.size(); ++i) {
        if (i > 0) out += ",";
        out += "\"" + actions[i] + "\"";
    }
    out += "]";
    out += "}";
    return out;
}

char* dupJson(const std::string& json) {
    size_t length = json.size() + 1;
    char* copy = static_cast<char*>(std::malloc(length));
    if (copy) {
        std::memcpy(copy, json.c_str(), length);
    }
    return copy;
}

std::string focusedRuntimeId(IUIAutomation* uia) {
    ComPtr<IUIAutomationElement> focused;
    if (SUCCEEDED(uia->GetFocusedElement(focused.out())) && focused) {
        return runtimeIdString(focused.get());
    }
    return "";
}

ComPtr<IUIAutomationCacheRequest> makeCacheRequest(IUIAutomation* uia) {
    ComPtr<IUIAutomationCacheRequest> cache;
    if (FAILED(uia->CreateCacheRequest(cache.out())) || !cache) return cache;
    const PROPERTYID properties[] = {
        UIA_NamePropertyId, UIA_ControlTypePropertyId, UIA_BoundingRectanglePropertyId,
        UIA_IsKeyboardFocusablePropertyId, UIA_IsEnabledPropertyId, UIA_IsOffscreenPropertyId,
        UIA_ProcessIdPropertyId, UIA_ClassNamePropertyId,
        UIA_IsPasswordPropertyId, UIA_RuntimeIdPropertyId,
        UIA_HelpTextPropertyId, UIA_SelectionItemIsSelectedPropertyId,
        UIA_IsInvokePatternAvailablePropertyId, UIA_IsTogglePatternAvailablePropertyId,
        UIA_IsExpandCollapsePatternAvailablePropertyId, UIA_IsSelectionItemPatternAvailablePropertyId,
        UIA_IsValuePatternAvailablePropertyId, UIA_IsScrollItemPatternAvailablePropertyId,
        UIA_ValueValuePropertyId, UIA_IsTextPatternAvailablePropertyId, UIA_IsScrollPatternAvailablePropertyId,
        UIA_ToggleToggleStatePropertyId, UIA_FrameworkIdPropertyId, UIA_AutomationIdPropertyId, UIA_AriaPropertiesPropertyId,
        UIA_IsDialogPropertyId, UIA_WindowIsModalPropertyId, UIA_IsRangeValuePatternAvailablePropertyId,
        UIA_RangeValueValuePropertyId, UIA_RangeValueMinimumPropertyId, UIA_RangeValueMaximumPropertyId,
    };
    for (PROPERTYID id : properties) {
        cache->AddProperty(id);
    }
    // Element scope: the walker/BuildUpdatedCache call per visited node
    // is the batch. A Children/Subtree cache has no result-count limit
    // in UIA, so it would fetch siblings/descendants past the visit
    // budget, maxDepth and deadline in one uninterruptible call
    // (see uia_cache_policy.h).
    cache->put_TreeScope(TreeScope_Element);
    return cache;
}

struct WalkState {
    IUIAutomationTreeWalker* walker = nullptr;
    IUIAutomationCacheRequest* cache = nullptr;
    std::string focusedId;
    int maxElements = 200;
    int maxDepth = 8;
    int maxVisited = 0;
    int visited = 0;
    bool interactiveOnly = false;
    bool truncated = false;
    std::vector<NodeInfo> nodes;
    // Pages are read after the window around them: a long page must not leave the tabs and the address bar out.
    struct Page { ComPtr<IUIAutomationElement> element; int depth; int index; };
    std::vector<Page> pages;
    bool readingPage = false;
    bool includeOffscreen = true;
    bool leftOut = false;
    std::chrono::steady_clock::time_point deadline = (std::chrono::steady_clock::time_point::max)();
};

// The visit and time budgets also govern asking a provider for its next
// child/sibling. Counting emitted nodes alone does not bound interactiveOnly
// walks: a provider may have thousands of non-interactive siblings.
constexpr bool withinWalkBudget(size_t emitted,int maxElements,int visited,int maxVisited,bool expired) {
    return !expired && maxElements>0 && maxVisited>0 &&
        emitted<static_cast<size_t>(maxElements) && visited<maxVisited;
}
static_assert(withinWalkBudget(0,200,499,500,false));
static_assert(!withinWalkBudget(0,200,500,500,false)); // no emitted nodes, visit budget exhausted
static_assert(!withinWalkBudget(0,200,1,500,true)); // deadline wins before another provider call
static_assert(!withinWalkBudget(200,200,1,500,false));
static_assert(!withinWalkBudget(0,200,0,0,false));

bool mayContinueWalk(WalkState& state) {
    if (withinWalkBudget(state.nodes.size(),state.maxElements,state.visited,state.maxVisited,
                         std::chrono::steady_clock::now()>=state.deadline)) return true;
    state.truncated=true;
    return false;
}

void walkChildren(WalkState& state, IUIAutomationElement* element, int depth, int index);

void walkNode(WalkState& state, IUIAutomationElement* element, int depth, int parentIndex, bool prefetched = false) {
    if (!mayContinueWalk(state)) return;
    ++state.visited;
    NodeInfo node = readNode(element, state.cache, depth, state.focusedId, prefetched);
    // What is out of sight takes its content with it. One without a size may still hold something that shows.
    if (!state.includeOffscreen && depth > 0 && node.offscreen) {
        state.leftOut = true;
        if (node.hasRect && node.rect.right > node.rect.left && node.rect.bottom > node.rect.top) return;
    }
    int myIndex = -1;
    if (!state.interactiveOnly || depth == 0 || isInteractive(node)) {
        node.parentIndex = parentIndex;
        myIndex = static_cast<int>(state.nodes.size());
        state.nodes.push_back(node);
    }
    if (depth >= state.maxDepth) return;
    const int index = myIndex >= 0 ? myIndex : parentIndex;
    if (!state.readingPage && depth > 0 && isWebDocument(node)) {
        element->AddRef();
        state.pages.push_back({ComPtr<IUIAutomationElement>(element), depth, index});
        return;
    }
    walkChildren(state, element, depth, index);
}

void walkChildren(WalkState& state, IUIAutomationElement* element, int depth, int index) {
    // The local budget is a scheduling limit, not a way to interrupt a COM
    // call which is already in flight.
    if (!mayContinueWalk(state)) return;
    ComPtr<IUIAutomationElement> child;
    if (FAILED(state.walker->GetFirstChildElementBuildCache(element, state.cache, child.out()))) {
        state.truncated = true; // failure is not evidence that there were no children
        return;
    }
    if (!child) return;
    // Past the bottom of a long list: this many in a row out of sight, after one that shows, and the rest is too.
    constexpr int kOutOfSightInARow = 40;
    bool anyShown = false;
    int outOfSight = 0;
    while (child) {
        if (!mayContinueWalk(state)) break;
        bool hidden = false;
        if (!state.includeOffscreen && cachedBool(child.get(), UIA_IsOffscreenPropertyId, hidden) && hidden) {
            if (anyShown && ++outOfSight > kOutOfSightInARow) {
                state.leftOut = true;
                break;
            }
        } else {
            anyShown = true;
            outOfSight = 0;
        }
        walkNode(state, child.get(), depth + 1, index, true);
        if (!mayContinueWalk(state)) break;
        ComPtr<IUIAutomationElement> next;
        if (FAILED(state.walker->GetNextSiblingElementBuildCache(child.get(), state.cache, next.out()))) {
            state.truncated = true;
            break;
        }
        if (!next) break;
        child = std::move(next);
    }
}

// Back to the order of the tree: what was read of a page goes after the page, not at the end.
void restoreTreeOrder(std::vector<NodeInfo>& nodes) {
    std::vector<std::vector<int>> children(nodes.size() + 1);
    for (int i = 0; i < static_cast<int>(nodes.size()); ++i) children[static_cast<size_t>(nodes[i].parentIndex + 1)].push_back(i);
    std::vector<int> place(nodes.size(), -1), pending(children[0].rbegin(), children[0].rend());
    std::vector<NodeInfo> ordered;
    ordered.reserve(nodes.size());
    while (!pending.empty()) {
        const int i = pending.back();
        pending.pop_back();
        place[static_cast<size_t>(i)] = static_cast<int>(ordered.size());
        ordered.push_back(std::move(nodes[static_cast<size_t>(i)]));
        // A parent always comes before its children, so its new place is known.
        if (ordered.back().parentIndex >= 0) ordered.back().parentIndex = place[static_cast<size_t>(ordered.back().parentIndex)];
        const auto& inside = children[static_cast<size_t>(i) + 1];
        pending.insert(pending.end(), inside.rbegin(), inside.rend());
    }
    nodes = std::move(ordered);
}

// True when `focused` lives inside `root`'s tree. RuntimeId prefixes do
// NOT encode ancestry (siblings under one window have unrelated ids), so
// test real ancestry: same top-level HWND, else climb parents comparing
// element identity with the root.
bool isInRootTree(IUIAutomation* uia, IUIAutomationTreeWalker* walker, IUIAutomationElement* focused, IUIAutomationElement* root) {
    void* focusedRaw = nullptr;
    void* rootRaw = nullptr;
    if (SUCCEEDED(focused->get_CurrentNativeWindowHandle(&focusedRaw)) &&
        SUCCEEDED(root->get_CurrentNativeWindowHandle(&rootRaw)) && focusedRaw && rootRaw) {
        HWND focusedHwnd = static_cast<HWND>(focusedRaw);
        HWND rootHwnd = static_cast<HWND>(rootRaw);
        return GetAncestor(focusedHwnd, GA_ROOT) == rootHwnd;
    }
    if (!walker) return false;
    ComPtr<IUIAutomationElement> current;
    current.ptr = focused;
    focused->AddRef();
    for (int depth = 0; depth < 64 && current; ++depth) {
        BOOL same = FALSE;
        if (SUCCEEDED(uia->CompareElements(current.get(), root, &same)) && same) return true;
        ComPtr<IUIAutomationElement> parent;
        if (FAILED(walker->GetParentElement(current.get(), parent.out())) || !parent) break;
        current.reset();
        current.ptr = parent.ptr;
        parent.ptr = nullptr;
    }
    return false;
}

// Some legacy providers expose a shared mutable sibling cursor. A desktop
// walk also visits those providers. Serialize overlapping subtree enumerations
// irrespective of the reported framework (including nested WinForms hosts).
// A stalled provider must not queue a stale read or produce a partial tree
// that looks complete: callers fail closed and keep their usual scope checks.
std::unique_lock<std::timed_mutex> treeReadTurn() {
    static std::timed_mutex lock;
    return std::unique_lock<std::timed_mutex>(lock, std::chrono::milliseconds(200));
}

// Chromium/Electron keep their accessibility tree off until a client
// sends WM_GETOBJECT with UiaRootObjectId; without this the walk below
// sees only the bare window. Bounded and fail-open: a target that does
// not answer costs at most the wake budget and the snapshot proceeds
// exactly as before. Policy (when to wake/retry) is pinned by
// uia_a11y_wakeup.h and its portable fixture.
void wakeAccessibilityTree(HWND window) {
    if (!window || !IsWindow(window)) return;
    DWORD pid = 0;
    GetWindowThreadProcessId(window, &pid);
    if (pid == 0 || pid == GetCurrentProcessId()) return;
    const auto deadline = std::chrono::steady_clock::now() +
        std::chrono::milliseconds(lumiere_uia_a11y_wakeup::kWakeBudgetMs);
    auto sendWake = [&deadline](HWND target) {
        const auto remaining = std::chrono::duration_cast<std::chrono::milliseconds>(
            deadline - std::chrono::steady_clock::now()).count();
        if (remaining <= 0) return;
        const UINT timeout = static_cast<UINT>(std::min<long long>(
            remaining, lumiere_uia_a11y_wakeup::kWakeTimeoutMs));
        DWORD_PTR ignored = 0;
        SendMessageTimeoutW(target, WM_GETOBJECT, 0,
                            static_cast<LPARAM>(lumiere_uia_a11y_wakeup::kUiaRootObjectId),
                            SMTO_ABORTIFHUNG | SMTO_BLOCK, timeout, &ignored);
    };
    sendWake(window);
    // The render widget that owns the page tree is a direct child
    // (Chrome_RenderWidgetHostHWND); wake it too, within the same budget.
    int children = 0;
    for (HWND child = GetWindow(window, GW_CHILD);
         child && children < lumiere_uia_a11y_wakeup::kMaxWakeChildren;
         child = GetWindow(child, GW_HWNDNEXT), ++children) {
        if (std::chrono::steady_clock::now() >= deadline) break;
        sendWake(child);
    }
}

char* snapshotJson(IUIAutomationElement* root, int maxElements, int maxInPage, int maxDepth, int interactiveOnly, int includeOffscreen,
                   int* nodeCountOut = nullptr, bool* truncatedOut = nullptr) {
    const int initialElements = maxElements > 0 ? maxElements : 200;
    int initialVisits = 0, pageVisits = 0;
    // A clamped Int32 query must not overflow native visit arithmetic or
    // wrap into a partial traversal reported as complete.
    if (!lumiere_uia_walk_budget::visits(initialElements,0,initialVisits) ||
        (maxInPage > 0 && !lumiere_uia_walk_budget::visits(maxInPage,0,pageVisits))) return nullptr;
    IUIAutomation* uia = sharedUIA();
    if (!uia || !root) return nullptr;
    auto turn = treeReadTurn();
    if (!turn.owns_lock()) return nullptr;
    ComPtr<IUIAutomationTreeWalker> walker;
    if (FAILED(uia->get_ControlViewWalker(walker.out())) || !walker) return nullptr;
    auto cache = makeCacheRequest(uia);
    WalkState state;
    state.walker = walker.get();
    state.cache = cache.get();
    state.focusedId = focusedRuntimeId(uia);
    state.maxElements = initialElements;
    state.maxVisited = initialVisits;
    // 0 is the window alone, what a short check asks for.
    state.maxDepth = maxDepth >= 0 ? maxDepth : 8;
    state.interactiveOnly = interactiveOnly != 0;
    state.includeOffscreen = includeOffscreen != 0;
    walkNode(state, root, 0, -1);
    if (!state.pages.empty()) {
        state.readingPage = true;
        const int allowed = maxInPage > 0 ? maxInPage : state.maxElements;
        // Combined first/page budget must still fit before another
        // provider traversal. Refuse the snapshot, never truncate it.
        if (maxInPage > 0 &&
            !lumiere_uia_walk_budget::extendElements(state.nodes.size(),allowed,state.maxElements)) return nullptr;
        if (!lumiere_uia_walk_budget::visits(allowed,state.visited,state.maxVisited)) return nullptr;
        // A reading of what shows is waited for; one of the whole page is not.
        if (maxInPage > 0 && !state.includeOffscreen) state.deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(600);
        for (auto& page : state.pages) {
            if (!mayContinueWalk(state)) break;
            walkChildren(state,page.element.get(),page.depth,page.index);
        }
        restoreTreeOrder(state.nodes);
    }
    // The focused element must always be present (contract: keyboard input
    // only goes to a focused element that was seen), even past maxElements
    // or when the walk pruned/skipped it.
    if (!state.focusedId.empty() &&
        !std::any_of(state.nodes.begin(), state.nodes.end(), [&state](const NodeInfo& node) { return node.runtimeId == state.focusedId; })) {
        ComPtr<IUIAutomationElement> focused;
        if (SUCCEEDED(uia->GetFocusedElement(focused.out())) && focused) {
            NodeInfo extra = readNode(focused.get(), state.cache, 0, state.focusedId);
            extra.parentIndex = -1;
            // Only append when the focused element really lives in this
            // root's tree (another app's focus must never enter this
            // snapshot, prompt, or gate evaluation as if it were the target's).
            if (extra.runtimeId == state.focusedId && isInRootTree(uia, walker.get(), focused.get(), root)) {
                state.nodes.push_back(extra);
            }
        }
    }

    std::string json = "{\"truncated\":";
    json += state.truncated ? "true" : "false";
    json += ",\"offscreen_left_out\":";
    json += state.leftOut ? "true" : "false";
    json += ",\"focused_id\":";
    json += state.focusedId.empty() ? "null" : "\"" + jsonEscape(state.focusedId) + "\"";
    json += ",\"elements\":[";
    for (size_t i = 0; i < state.nodes.size(); ++i) {
        if (i > 0) json += ",";
        json += elementJson(state.nodes[i]);
    }
    json += "]}";
    if (nodeCountOut) *nodeCountOut = static_cast<int>(state.nodes.size());
    if (truncatedOut) *truncatedOut = state.truncated;
    return dupJson(json);
}

bool findByRuntimeId(IUIAutomationTreeWalker* walker, IUIAutomationElement* element, const std::string& target, int& budget, ComPtr<IUIAutomationElement>& found) {
    if (budget-- <= 0) return false;
    if (runtimeIdString(element) == target) {
        found.reset();
        found.ptr = element;
        element->AddRef();
        return true;
    }
    ComPtr<IUIAutomationElement> child;
    if (FAILED(walker->GetFirstChildElement(element, child.out())) || !child) return false;
    while (child) {
        if (findByRuntimeId(walker, child.get(), target, budget, found)) return true;
        if (budget <= 0) return false;
        ComPtr<IUIAutomationElement> next;
        if (FAILED(walker->GetNextSiblingElement(child.get(), next.out())) || !next) break;
        child.reset();
        child.ptr = next.ptr;
        next.ptr = nullptr;
    }
    return false;
}

bool resolveElement(const std::string& runtimeId, ComPtr<IUIAutomationElement>& found) {
    IUIAutomation* uia = sharedUIA();
    if (!uia || runtimeId.empty()) return false;
    // Handle cache first: the hit is AddRef'd under the lock, then verified
    // outside it so a stale/recycled runtime id falls back to the tree walk.
    if (IUIAutomationElement* cached = elementHandleCache().get(runtimeId)) {
        ComPtr<IUIAutomationElement> candidate;
        candidate.ptr = cached;
        if (runtimeIdString(candidate.get()) == runtimeId) {
            found = std::move(candidate);
            return true;
        }
        elementHandleCache().remove(runtimeId);
    }
    ComPtr<IUIAutomationTreeWalker> walker;
    if (FAILED(uia->get_ControlViewWalker(walker.out())) || !walker) return false;
    ComPtr<IUIAutomationElement> root;
    if (FAILED(uia->GetRootElement(root.out())) || !root) return false;
    auto turn = treeReadTurn();
    if (!turn.owns_lock()) return false;
    int budget = 20000;
    if (!findByRuntimeId(walker.get(), root.get(), runtimeId, budget, found)) return false;
    elementHandleCache().put(runtimeId, found.get());
    return true;
}

std::string lowercased(const char* text) {
    std::string out = text ? text : "";
    for (char& c : out) {
        c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    }
    return out;
}

// --- UIA change-event watcher -------------------------------------------
// A dedicated thread owns a Win32 message loop; SetWinEventHook callbacks
// for WINEVENT_OUTOFCONTEXT hooks are delivered on the installing thread.
// The registry maps each hook handle back to its watcher so the shared
// WINEVENTPROC can dispatch. runtime_id is deliberately never resolved:
// the hook thread must stay cheap and must not make cross-process UIA
// calls (it would stall every queued UI event).

struct UiEventWatcher {
    explicit UiEventWatcher(lumiere_uia_event_lifetime::ContextOwner&& context,
                            lumiere_uia_event_callback deliver,int32_t pid) noexcept
        : lifetime(std::move(context)),callback(deliver),targetPid(pid) {}
    ~UiEventWatcher() {
        if (thread) CloseHandle(thread);
        if (readyEvent) CloseHandle(readyEvent);
        if (stopEvent) CloseHandle(stopEvent);
    }

    lumiere_uia_event_lifetime::Lifetime lifetime;
    DWORD threadId = 0;
    HANDLE thread = nullptr;
    HANDLE readyEvent = nullptr;
    HANDLE stopEvent = nullptr;
    std::atomic<bool> started{false};
    // Only the installing worker owns or mutates these handles.
    HWINEVENTHOOK hookObjectRange = nullptr;  // EVENT_OBJECT_CREATE..EVENT_OBJECT_VALUECHANGE
    HWINEVENTHOOK hookForeground = nullptr;   // EVENT_SYSTEM_FOREGROUND
    const lumiere_uia_event_callback callback;
    const int32_t targetPid;
    long long lastReorderMs = -100000;  // steady-clock ms of last kind-0 emit
};

// The public handle and worker argument each own a separate reference.
// Even if waiting for the worker times out or stop is reentrant from its
// callback, its state, events and Swift context cannot be freed underneath it.
using UiEventOwner=std::shared_ptr<UiEventWatcher>;

void requestWatcherStop(UiEventWatcher& watcher) {
    watcher.lifetime.requestStop();
    if (watcher.stopEvent) SetEvent(watcher.stopEvent);
}

struct WatcherRegistry {
    std::mutex mutex;
    std::unordered_map<HWINEVENTHOOK,UiEventWatcher*> watchers;
};

// A stalled worker can outlive a caller's bounded stop and still finish
// during process shutdown. Keep one registry alive until the process exits,
// not a destructible global mutex/map that this worker could use too late.
WatcherRegistry& eventRegistry() {
    static auto* registry=new WatcherRegistry;
    return *registry;
}

void CALLBACK uiEventProc(HWINEVENTHOOK hook, DWORD event, HWND hwnd, LONG idObject, LONG idChild, DWORD idEventThread, DWORD msEventTime) {
    UiEventWatcher* watcher = nullptr;
    {
        auto& registry=eventRegistry();
        std::lock_guard<std::mutex> lock(registry.mutex);
        auto it=registry.watchers.find(hook);
        if (it!=registry.watchers.end()) watcher=it->second;
    }
    if (!watcher || !watcher->callback || !watcher->lifetime.admitsCallback()) return;

    int kind = -1;
    switch (event) {
        case EVENT_SYSTEM_FOREGROUND:
            kind = 5;
            break;
        case EVENT_OBJECT_FOCUS:
            kind = 1;
            break;
        case EVENT_OBJECT_VALUECHANGE:
            kind = 2;
            break;
        case EVENT_OBJECT_CREATE:
            if (idObject == OBJID_WINDOW && idChild == CHILDID_SELF && hwnd != nullptr) kind = 3;
            break;
        case EVENT_OBJECT_DESTROY:
            if (idObject == OBJID_WINDOW && idChild == CHILDID_SELF && hwnd != nullptr) kind = 4;
            break;
        case EVENT_OBJECT_REORDER: {
            // Tree churn (list re-sorts, panel resizes) fires continuously;
            // cap notifications at one per 100 ms.
            auto nowMs = std::chrono::duration_cast<std::chrono::milliseconds>(
                std::chrono::steady_clock::now().time_since_epoch()).count();
            if (nowMs - watcher->lastReorderMs < 100) return;
            watcher->lastReorderMs = nowMs;
            kind = 0;
            break;
        }
        default:
            break;
    }
    if (kind < 0) return;

    DWORD pid = 0;
    if (hwnd != nullptr) {
        GetWindowThreadProcessId(hwnd, &pid);
    }
    if (pid == 0 && watcher->targetPid > 0) pid = static_cast<DWORD>(watcher->targetPid);
    // No registry lock spans Swift. A callback admitted before Stop can
    // finish, including an onTermination that calls Stop on this thread.
    if (!watcher->lifetime.admitsCallback()) return;
    watcher->callback(kind,static_cast<int32_t>(pid),nullptr,watcher->lifetime.context());
}

DWORD WINAPI uiEventThreadProc(LPVOID param) {
    // The creator transfers this independent shared owner before starting
    // the thread. It survives the installing loop, callbacks and unhooking.
    std::unique_ptr<UiEventOwner> ownership(static_cast<UiEventOwner*>(param));
    UiEventWatcher* watcher=ownership->get();
    const DWORD idProcess=watcher->targetPid>0 ? static_cast<DWORD>(watcher->targetPid) : 0;
    const DWORD flags=WINEVENT_OUTOFCONTEXT | WINEVENT_SKIPOWNPROCESS;
    try {
        MSG message{};
        PeekMessageW(&message,nullptr,0,0,PM_NOREMOVE);
        if (watcher->lifetime.admitsCallback()) {
            watcher->hookObjectRange=SetWinEventHook(
                EVENT_OBJECT_CREATE,EVENT_OBJECT_VALUECHANGE,nullptr,uiEventProc,idProcess,0,flags);
            if (watcher->lifetime.admitsCallback())
                watcher->hookForeground=SetWinEventHook(
                    EVENT_SYSTEM_FOREGROUND,EVENT_SYSTEM_FOREGROUND,nullptr,uiEventProc,idProcess,0,flags);
            auto& registry=eventRegistry();
            std::lock_guard<std::mutex> lock(registry.mutex);
            if (watcher->lifetime.admitsCallback()) {
                if (watcher->hookObjectRange) registry.watchers[watcher->hookObjectRange]=watcher;
                if (watcher->hookForeground) registry.watchers[watcher->hookForeground]=watcher;
            }
        }
        watcher->started.store(watcher->lifetime.admitsCallback() &&
            (watcher->hookObjectRange || watcher->hookForeground));
        SetEvent(watcher->readyEvent);

        // A stop event cannot be lost before the message queue exists or
        // sent to a different thread with a reused thread id.
        while (watcher->started.load() && watcher->lifetime.admitsCallback()) {
            const DWORD ready=MsgWaitForMultipleObjectsEx(
                1,&watcher->stopEvent,INFINITE,QS_ALLINPUT,MWMO_INPUTAVAILABLE);
            if (ready!=WAIT_OBJECT_0+1) break; // stop event or wait failure
            while (watcher->lifetime.admitsCallback() &&
                PeekMessageW(&message,nullptr,0,0,PM_REMOVE)) {
                if (!watcher->lifetime.admitsCallback()) break;
                if (message.message==WM_QUIT) {
                    watcher->lifetime.requestStop();
                    break;
                }
                TranslateMessage(&message);
                DispatchMessageW(&message);
            }
        }
    } catch (...) {
        // Partial registration/allocation failure follows the same cleanup.
    }

    watcher->lifetime.requestStop();
    watcher->started.store(false);
    SetEvent(watcher->readyEvent); // also wake a caller on early failure
    {
        auto& registry=eventRegistry();
        std::lock_guard<std::mutex> lock(registry.mutex);
        if (watcher->hookObjectRange) registry.watchers.erase(watcher->hookObjectRange);
        if (watcher->hookForeground) registry.watchers.erase(watcher->hookForeground);
    }
    // Unhook only on the installing thread; callbacks have no new admission.
    if (watcher->hookObjectRange) UnhookWinEvent(watcher->hookObjectRange);
    if (watcher->hookForeground) UnhookWinEvent(watcher->hookForeground);
    return 0; // the worker owner releases only after cleanup
}

// No locks span a COM call. Check on the calling thread after resolving the
// runtime ID/pattern, immediately before dispatch; an already issued COM
// operation is not cancellable here.
template <class Dispatch>
int checkedMutation(lumiere_uia_mutation_check check, void* context, Dispatch&& dispatch) {
    if (!check || check(context) == 0) return 4;
    return SUCCEEDED(dispatch()) ? 0 : 3;
}

// A typed receipt demands the documented success result, not a generic
// SUCCEEDED code such as S_FALSE. Keep the existing generic action ABI intact.
template <class Dispatch>
int checkedReceiptMutation(lumiere_uia_mutation_check check, void* context, Dispatch&& dispatch) {
    if (!check || check(context) == 0) return 4;
    return dispatch() == S_OK ? 0 : 3;
}

// A provider lookup failure or a missing interface pointer is not a declaration that
// selection is unsupported. Only the explicit pre-dispatch answer can permit a new route.
constexpr int selectionLookupStatus(HRESULT hr, bool hasPattern) {
    return hr == S_OK && hasPattern ? 0
         : hr == UIA_E_NOTSUPPORTED && !hasPattern ? LUMIERE_UIA_SELECTION_PATTERN_ABSENT : 2;
}
static_assert(selectionLookupStatus(S_OK, true) == 0);
static_assert(selectionLookupStatus(UIA_E_NOTSUPPORTED, false) == LUMIERE_UIA_SELECTION_PATTERN_ABSENT);
static_assert(selectionLookupStatus(UIA_E_ELEMENTNOTAVAILABLE, false) == 2);
static_assert(selectionLookupStatus(E_FAIL, false) == 2);
static_assert(selectionLookupStatus(S_OK, false) == 2);
static_assert(selectionLookupStatus(UIA_E_NOTSUPPORTED, true) == 2);

// Typed cache-bound receipts need an actual explicit one-dimensional I4 ID,
// never a default, prefix of a multidimensional array or unchecked bound.
static std::string exactRuntimeIdString(IUIAutomationElement* element) {
    if (!element) return {};
    VARIANT raw;
    VariantInit(&raw);
    const HRESULT hr = element->GetCurrentPropertyValueEx(UIA_RuntimeIdPropertyId, TRUE, &raw);
    std::array<LONG, 256> units{};
    size_t count = 0;
    if (hr == S_OK && raw.vt == (VT_ARRAY | VT_I4) && raw.parray) {
        SAFEARRAY* array = raw.parray;
        VARTYPE type = VT_EMPTY;
        LONG lower = 0, upper = -1;
        if (SafeArrayGetDim(array) == 1 && SafeArrayGetElemsize(array) == sizeof(LONG)
            && SafeArrayGetVartype(array, &type) == S_OK && type == VT_I4
            && SafeArrayGetLBound(array, 1, &lower) == S_OK && SafeArrayGetUBound(array, 1, &upper) == S_OK) {
            // LONG's extreme signed values fit in int64_t. Index by a bounded
            // count, not a LONG loop whose last increment could overflow.
            const int64_t length = static_cast<int64_t>(upper) - static_cast<int64_t>(lower) + 1;
            if (length > 0 && length <= static_cast<int64_t>(units.size())) {
                void* data = nullptr;
                if (SafeArrayAccessData(array, &data) == S_OK) {
                    if (data) {
                        count = static_cast<size_t>(length);
                        std::memcpy(units.data(), data, count * sizeof(LONG));
                    }
                    if (SafeArrayUnaccessData(array) != S_OK) count = 0;
                }
            }
        }
    }
    // Do not leak or return identity proof if a malformed provider's array
    // could not be released. Allocate the string only after unlocking.
    if (VariantClear(&raw) != S_OK || count == 0) return {};
    std::string result;
    for (size_t i = 0; i < count; ++i) {
        if (i) result += ',';
        result += std::to_string(units[i]);
    }
    return result;
}

// Private checkbox state only. It must never ask for ValuePattern/RangeValue,
// enumerate a form or fall back to another window if its cached ID disappeared.
bool currentScopedControl(IUIAutomationElement* element, const std::string& id, HWND window, int32_t pid, CONTROLTYPEID expected) {
    if (!element || id.empty() || !window || pid <= 0 || window != GetForegroundWindow()
        || IsIconic(window) || !IsWindowVisible(window) || exactRuntimeIdString(element) != id) return false;
    CONTROLTYPEID type = 0;
    int process = 0;
    bool enabled = false, offscreen = true, password = true;
    if (element->get_CurrentControlType(&type) != S_OK || type != expected
        || element->get_CurrentProcessId(&process) != S_OK || process != pid
        || !explicitBooleanProperty(element, UIA_IsEnabledPropertyId, false, enabled) || !enabled
        || !explicitBooleanProperty(element, UIA_IsOffscreenPropertyId, false, offscreen) || offscreen
        || !explicitBooleanProperty(element, UIA_IsPasswordPropertyId, false, password) || password) return false;
    DWORD owner = 0;
    if (!GetWindowThreadProcessId(window, &owner) || owner != static_cast<DWORD>(pid)) return false;
    // Climb only the original element's ancestry, not the desktop tree.
    IUIAutomation* uia = sharedUIA();
    ComPtr<IUIAutomationTreeWalker> walker;
    if (!uia || uia->get_ControlViewWalker(walker.out()) != S_OK || !walker) return false;
    ComPtr<IUIAutomationElement> cursor;
    cursor.ptr = element; element->AddRef();
    for (int level = 0; level < 64 && cursor; ++level) {
        UIA_HWND handle = nullptr;
        if (cursor->get_CurrentNativeWindowHandle(&handle) != S_OK) return false;
        if (handle) {
            return GetAncestor(static_cast<HWND>(handle), GA_ROOT) == window
                && GetForegroundWindow() == window && exactRuntimeIdString(element) == id;
        }
        ComPtr<IUIAutomationElement> parent;
        if (walker->GetParentElement(cursor.get(), parent.out()) != S_OK) return false;
        cursor = std::move(parent);
    }
    return false;
}

bool currentCheckbox(IUIAutomationElement* element, const std::string& id, HWND window, int32_t pid) {
    return currentScopedControl(element, id, window, pid, UIA_CheckBoxControlTypeId);
}

bool boundCheckbox(const std::string& id, HWND window, int32_t pid,
                   ComPtr<IUIAutomationElement>& element,
                   ComPtr<IUIAutomationTogglePattern>& pattern, uint64_t& generation) {
    if (id.empty() || !window || GetForegroundWindow() != window) return false;
    element.ptr = elementHandleCache().get(id, &generation);
    return generation != 0 && currentCheckbox(element.get(), id, window, pid)
        && element->GetCurrentPatternAs(UIA_TogglePatternId,
             __uuidof(IUIAutomationTogglePattern), reinterpret_cast<void**>(pattern.out())) == S_OK && pattern;
}

int typedToggleState(IUIAutomationElement* element) {
    if (!element) return -1;
    // Accessors can supply UIA defaults; a receipt needs the provider's
    // actual integer state, not a substituted value when unsupported.
    VARIANT raw;
    VariantInit(&raw);
    const auto hr = element->GetCurrentPropertyValueEx(UIA_ToggleToggleStatePropertyId, TRUE, &raw);
    int state = -1;
    if (hr == S_OK && raw.vt == VT_I4) {
        if (raw.lVal == ToggleState_Off) state = 0;
        else if (raw.lVal == ToggleState_On) state = 1;
    }
    VariantClear(&raw);
    return state;
}

} // namespace

extern "C" {

char* lumiere_uia_snapshot_for_window(uintptr_t hwnd, int max_elements, int max_in_page, int max_depth, int interactive_only, int include_offscreen) {
    try {
        ensureThreadCOM();
        IUIAutomation* uia = sharedUIA();
        if (!uia || hwnd == 0) return nullptr;
        const HWND window = reinterpret_cast<HWND>(hwnd);
        // Wake a sleeping Chromium/Electron tree before walking it.
        if (lumiere_uia_a11y_wakeup::shouldWake(IsWindow(window) != FALSE, false, max_depth))
            wakeAccessibilityTree(window);
        ComPtr<IUIAutomationElement> root;
        if (FAILED(uia->ElementFromHandle(window, root.out())) || !root) return nullptr;
        int nodeCount = -1;
        bool truncated = false;
        char* json = snapshotJson(root.get(), max_elements, max_in_page, max_depth,
                                  interactive_only, include_offscreen, &nodeCount, &truncated);
        // The tree may need a moment to materialise after the wake-up:
        // one bounded retry, keeping the first result if the retry fails.
        if (json && lumiere_uia_a11y_wakeup::shouldRetry(nodeCount, truncated, max_depth, false)) {
            Sleep(lumiere_uia_a11y_wakeup::kRetryDelayMs);
            wakeAccessibilityTree(window);
            ComPtr<IUIAutomationElement> freshRoot;
            if (SUCCEEDED(uia->ElementFromHandle(window, freshRoot.out())) && freshRoot) {
                if (char* retryJson = snapshotJson(freshRoot.get(), max_elements, max_in_page,
                                                   max_depth, interactive_only, include_offscreen)) {
                    std::free(json);
                    return retryJson;
                }
            }
        }
        return json;
    } catch (...) {
        return nullptr;
    }
}

char* lumiere_uia_snapshot_desktop(int max_elements, int max_in_page, int max_depth, int interactive_only, int include_offscreen) {
    try {
        ensureThreadCOM();
        IUIAutomation* uia = sharedUIA();
        if (!uia) return nullptr;
        ComPtr<IUIAutomationElement> root;
        if (FAILED(uia->GetRootElement(root.out())) || !root) return nullptr;
        return snapshotJson(root.get(), max_elements, max_in_page, max_depth, interactive_only, include_offscreen);
    } catch (...) {
        return nullptr;
    }
}

char* lumiere_uia_element_from_point(int x, int y) {
    try {
        ensureThreadCOM();
        IUIAutomation* uia = sharedUIA();
        if (!uia) return nullptr;
        POINT point{x, y};
        ComPtr<IUIAutomationElement> element;
        if (FAILED(uia->ElementFromPoint(point, element.out())) || !element) return nullptr;
        auto cache = makeCacheRequest(uia);
        NodeInfo node = readNode(element.get(), cache.get(), 0, focusedRuntimeId(uia));
        return dupJson(elementJson(node));
    } catch (...) {
        return nullptr;
    }
}

char* lumiere_uia_element_by_runtime_id(const char* runtime_id) {
    try {
        ensureThreadCOM();
        ComPtr<IUIAutomationElement> element;
        if (!resolveElement(runtime_id ? runtime_id : "", element)) return nullptr;
        IUIAutomation* uia = sharedUIA();
        auto cache = makeCacheRequest(uia);
        NodeInfo node = readNode(element.get(), cache.get(), 0, focusedRuntimeId(uia));
        return dupJson(elementJson(node));
    } catch (...) {
        return nullptr;
    }
}

int lumiere_uia_checkbox_state(const char* runtime_id, uintptr_t window_token, int32_t pid, uint64_t* handle_generation) {
    if (!handle_generation) return -1;
    *handle_generation = 0;
    try {
        ensureThreadCOM();
        const std::string id = runtime_id ? runtime_id : "";
        HWND window = reinterpret_cast<HWND>(window_token);
        ComPtr<IUIAutomationElement> element;
        ComPtr<IUIAutomationTogglePattern> pattern;
        uint64_t generation = 0;
        if (!boundCheckbox(id, window, pid, element, pattern, generation)) return -1;
        const int state = typedToggleState(element.get());
        if (state < 0 || !currentCheckbox(element.get(), id, window, pid)
            || !elementHandleCache().stillCurrent(id, element.get(), generation)) return -1;
        *handle_generation = generation;
        return state;
    } catch (...) { return -1; }
}

int lumiere_uia_checkbox_toggle_checked(const char* runtime_id, uintptr_t window_token, int32_t pid,
                                       int expected_was_on, uint64_t expected_generation,
                                       lumiere_uia_mutation_check check, void* context) {
    bool dispatched = false;
    try {
        if (expected_was_on != 0 && expected_was_on != 1) return 2;
        ensureThreadCOM();
        const std::string id = runtime_id ? runtime_id : "";
        HWND window = reinterpret_cast<HWND>(window_token);
        ComPtr<IUIAutomationElement> element;
        ComPtr<IUIAutomationTogglePattern> pattern;
        uint64_t generation = 0;
        if (!boundCheckbox(id, window, pid, element, pattern, generation) || generation != expected_generation
            || typedToggleState(element.get()) != expected_was_on
            || !currentCheckbox(element.get(), id, window, pid)
            || !elementHandleCache().stillCurrent(id, element.get(), generation)) return 2;
        return checkedReceiptMutation(check, context, [&] {
            dispatched = true;
            return pattern->Toggle();
        });
    } catch (...) { return dispatched ? 3 : 2; }
}

// The checkbox source and this typed selection path share only the strict
// identity check and the private retained-handle cache. Never resolve a
// replacement element or inspect a selection container/form.
static bool selectionTypeAllowed(CONTROLTYPEID type, int kind) {
    switch (kind) {
        case 0: return type == UIA_ListItemControlTypeId || type == UIA_DataItemControlTypeId
                    || type == UIA_TreeItemControlTypeId || type == UIA_HeaderItemControlTypeId;
        case 1: return type == UIA_TabItemControlTypeId;
        case 2: return type == UIA_HeaderControlTypeId;
        case 3: return type == UIA_RadioButtonControlTypeId;
        default: return false;
    }
}

static int boundSelection(const std::string& id, HWND window, int32_t pid, int kind,
                          ComPtr<IUIAutomationElement>& element,
                          ComPtr<IUIAutomationSelectionItemPattern>& pattern,
                          uint64_t& generation, CONTROLTYPEID& nativeType) {
    if (id.empty() || !window || window != GetForegroundWindow()) return 2;
    element.ptr = elementHandleCache().get(id, &generation);
    if (!element || !generation || element->get_CurrentControlType(&nativeType) != S_OK
        || !selectionTypeAllowed(nativeType, kind)
        || !currentScopedControl(element.get(), id, window, pid, nativeType)) return 2;
    const auto hr = element->GetCurrentPatternAs(UIA_SelectionItemPatternId,
        __uuidof(IUIAutomationSelectionItemPattern), reinterpret_cast<void**>(pattern.out()));
    const auto result = selectionLookupStatus(hr, pattern.get() != nullptr);
    if (!currentScopedControl(element.get(), id, window, pid, nativeType)
        || !elementHandleCache().stillCurrent(id, element.get(), generation)) return 2;
    return result;
}

int lumiere_uia_selection_state(const char* runtime_id, uintptr_t window_token, int32_t pid, int kind,
                                uint64_t* handle_generation, int32_t* native_type) {
    if (!handle_generation || !native_type) return -1;
    *handle_generation = 0; *native_type = 0;
    try {
        ensureThreadCOM();
        const std::string id = runtime_id ? runtime_id : "";
        HWND window = reinterpret_cast<HWND>(window_token);
        ComPtr<IUIAutomationElement> element;
        ComPtr<IUIAutomationSelectionItemPattern> pattern;
        uint64_t generation = 0; CONTROLTYPEID type = 0;
        const int status = boundSelection(id, window, pid, kind, element, pattern, generation, type);
        if (status == LUMIERE_UIA_SELECTION_PATTERN_ABSENT) return -2;
        if (status != 0) return -1;
        bool selected = false;
        if (!explicitBooleanProperty(element.get(), UIA_SelectionItemIsSelectedPropertyId, false, selected)
            || !currentScopedControl(element.get(), id, window, pid, type)
            || !elementHandleCache().stillCurrent(id, element.get(), generation)) return -1;
        *handle_generation = generation; *native_type = type;
        return selected ? 1 : 0;
    } catch (...) { return -1; }
}

int lumiere_uia_selection_select_checked(const char* runtime_id, uintptr_t window_token, int32_t pid, int kind,
                                          uint64_t expected_generation, int32_t expected_type,
                                          lumiere_uia_mutation_check check, void* context) {
    bool dispatched = false;
    try {
        ensureThreadCOM();
        const std::string id = runtime_id ? runtime_id : "";
        HWND window = reinterpret_cast<HWND>(window_token);
        ComPtr<IUIAutomationElement> element;
        ComPtr<IUIAutomationSelectionItemPattern> pattern;
        uint64_t generation = 0; CONTROLTYPEID type = 0;
        bool selected = true;
        if (boundSelection(id, window, pid, kind, element, pattern, generation, type) != 0
            || generation != expected_generation || type != expected_type
            || !explicitBooleanProperty(element.get(), UIA_SelectionItemIsSelectedPropertyId, false, selected) || selected
            || !currentScopedControl(element.get(), id, window, pid, type)
            || !elementHandleCache().stillCurrent(id, element.get(), generation)) return 2;
        return checkedReceiptMutation(check, context, [&] {
            dispatched = true;
            return pattern->Select();
        });
    } catch (...) { return dispatched ? 3 : 2; }
}

// A selected bit alone cannot identify a recycled item. Compare only the
// exact already-approved labels/content on the same retained native handle.
// This read never resolves another handle and never serializes current text.
static bool selectionIdentityUnits(const uint16_t* units, size_t count, size_t maxBytes) {
    if (count > maxBytes || (count && !units)) return false;
    size_t bytes = 0;
    for (size_t i = 0; i < count; ++i) {
        const uint16_t c = units[i];
        if (c == 0) return false;
        if (c >= 0xd800 && c <= 0xdbff) {
            if (++i >= count || units[i] < 0xdc00 || units[i] > 0xdfff) return false;
            bytes += 4;
        } else if (c >= 0xdc00 && c <= 0xdfff) return false;
        else bytes += c < 0x80 ? 1 : c < 0x800 ? 2 : 3;
        if (bytes > maxBytes) return false;
    }
    return true;
}

static bool exactSelectionIdentityProperty(IUIAutomationElement* element, PROPERTYID property,
                                           const uint16_t* expected, size_t count) {
    VARIANT raw;
    VariantInit(&raw);
    const auto hr = element->GetCurrentPropertyValueEx(property, TRUE, &raw);
    bool matches = hr == S_OK && raw.vt == VT_BSTR && raw.bstrVal && SysStringLen(raw.bstrVal) == count;
    if (matches) for (size_t i = 0; i < count; ++i) {
        if (static_cast<uint16_t>(raw.bstrVal[i]) != expected[i]) { matches = false; break; }
    }
    VariantClear(&raw);
    return matches;
}

// Dialog/Modal and class-name flags supply the same optional subrole metadata
// as the ordinary native projection, with its documented default false/empty.
// They do not prove selection or the item's content. A malformed read refuses.
static bool selectionProjectionFlag(IUIAutomationElement* element, PROPERTYID property, bool& value) {
    VARIANT raw;
    VariantInit(&raw);
    const auto hr = element->GetCurrentPropertyValueEx(property, FALSE, &raw);
    const bool isBool = raw.vt == VT_BOOL;
    const bool known = lumiere_uia_field_privacy::explicitBool(hr == S_OK, isBool, isBool ? raw.boolVal : 0, value);
    VariantClear(&raw);
    return known;
}

static bool selectionProjectionSubrole(IUIAutomationElement* element, CONTROLTYPEID type, int32_t& result) {
    if (type == UIA_TabItemControlTypeId) { result = 1; return true; }
    bool dialog = false, modal = false;
    if (!selectionProjectionFlag(element, UIA_IsDialogPropertyId, dialog)
        || !selectionProjectionFlag(element, UIA_WindowIsModalPropertyId, modal)) return false;
    VARIANT raw;
    VariantInit(&raw);
    const auto hr = element->GetCurrentPropertyValueEx(UIA_ClassNamePropertyId, FALSE, &raw);
    const bool known = hr == S_OK && raw.vt == VT_BSTR && raw.bstrVal;
    constexpr uint16_t dialogClass[] = {'#','3','2','7','7','0'};
    bool classIsDialog = known && SysStringLen(raw.bstrVal) == 6;
    if (classIsDialog) for (size_t i = 0; i < 6; ++i) {
        if (static_cast<uint16_t>(raw.bstrVal[i]) != dialogClass[i]) { classIsDialog = false; break; }
    }
    VariantClear(&raw);
    if (!known) return false;
    result = dialog || modal || classIsDialog ? 2 : 0;
    return true;
}

// R12: strictly bounded expansion. The existing generic UIA mutation is not
// a receipt. Read only the original retained menu and its ancestor chain, never
// resolve a replacement, enumerate siblings, focus a window or synthesize input.
static int exactMenuExpansion(IUIAutomationElement* element) {
    VARIANT raw; VariantInit(&raw);
    const auto hr = element->GetCurrentPropertyValueEx(UIA_ExpandCollapseExpandCollapseStatePropertyId, TRUE, &raw);
    int value = -1;
    if (hr == S_OK && raw.vt == VT_I4) {
        if (raw.lVal == ExpandCollapseState_Collapsed) value = 0;
        else if (raw.lVal == ExpandCollapseState_Expanded) value = 1;
    }
    return VariantClear(&raw) == S_OK ? value : -1;
}

static bool exactMenuRoot(IUIAutomationElement* target, IUIAutomationElement* root,
        const std::string& rootID, HWND window, int32_t pid) {
    if (!target || !root || !window || rootID.empty() || GetForegroundWindow() != window
        || exactRuntimeIdString(root) != rootID) return false;
    UIA_HWND rootHandle = nullptr; int rootPID = 0;
    IUIAutomation* uia = sharedUIA();
    ComPtr<IUIAutomationTreeWalker> walker;
    if (root->get_CurrentNativeWindowHandle(&rootHandle) != S_OK || static_cast<HWND>(rootHandle) != window
        || root->get_CurrentProcessId(&rootPID) != S_OK || rootPID != pid
        || !uia || uia->get_ControlViewWalker(walker.out()) != S_OK || !walker) return false;
    ComPtr<IUIAutomationElement> cursor; cursor.ptr = target; target->AddRef();
    for (int level = 0; level < 64 && cursor; ++level) {
        BOOL same = FALSE; int ancestorPID = 0;
        if (cursor->get_CurrentProcessId(&ancestorPID) != S_OK || ancestorPID != pid
            || uia->CompareElements(cursor.get(), root, &same) != S_OK) return false;
        if (same == TRUE) return level != 0 && exactRuntimeIdString(cursor.get()) == rootID
            && GetForegroundWindow() == window;
        UIA_HWND handle = nullptr;
        if (cursor->get_CurrentNativeWindowHandle(&handle) != S_OK
            || (handle && GetAncestor(static_cast<HWND>(handle), GA_ROOT) != window)) return false;
        ComPtr<IUIAutomationElement> parent;
        if (walker->GetParentElement(cursor.get(), parent.out()) != S_OK) return false;
        cursor = std::move(parent);
    }
    return false;
}

static bool approvedMenuIdentity(const lumiere_uia_menu_identity& a) {
    return a.name_length && selectionIdentityUnits(a.name, a.name_length, 16384)
        && selectionIdentityUnits(a.help, a.help_length, 16384) && (a.kind == 0 || a.kind == 1)
        && (a.subrole == 0 || a.subrole == 2)
        && lumiere_uia_bounds::validInteger({a.left, a.top, a.right, a.bottom}, true);
}

static bool approvedMenuLocation(IUIAutomationElement* element, const lumiere_uia_menu_identity& a,
        CONTROLTYPEID type, bool compareEmptyHelp = false) {
    RECT frame{}; int32_t subrole = -1;
    return exactSelectionIdentityProperty(element, UIA_NamePropertyId, a.name, a.name_length)
        && ((!compareEmptyHelp && !a.help_length)
            || exactSelectionIdentityProperty(element, UIA_HelpTextPropertyId, a.help, a.help_length))
        && selectionProjectionSubrole(element, type, subrole) && subrole == a.subrole
        && element->get_CurrentBoundingRectangle(&frame) == S_OK && frame.left == a.left && frame.top == a.top
        && frame.right == a.right && frame.bottom == a.bottom;
}

static bool readRetainedMenu(const std::string& id, const std::string& rootID, HWND window, int32_t pid,
        const lumiere_uia_menu_identity& a, ComPtr<IUIAutomationExpandCollapsePattern>& pattern,
        lumiere_uia_menu_state& out) {
    if (id.empty() || rootID.empty() || id == rootID || !window || GetForegroundWindow() != window
        || !approvedMenuIdentity(a) || a.kind != 0) return false;
    // The Menu container is structural; only a MenuItem has the supported
    // expand/collapse operation in the native menu control contract.
    const CONTROLTYPEID type = UIA_MenuItemControlTypeId;
    uint64_t generation = 0, rootGeneration = 0; bool available = false;
    ComPtr<IUIAutomationElement> element, root;
    element.ptr = elementHandleCache().get(id, &generation);
    root.ptr = elementHandleCache().get(rootID, &rootGeneration);
    if (!generation || !rootGeneration || !currentScopedControl(element.get(), id, window, pid, type)
        || !exactMenuRoot(element.get(), root.get(), rootID, window, pid)
        || !explicitBooleanProperty(element.get(), UIA_IsExpandCollapsePatternAvailablePropertyId, false, available)
        || !available || element->GetCurrentPatternAs(UIA_ExpandCollapsePatternId,
             __uuidof(IUIAutomationExpandCollapsePattern), reinterpret_cast<void**>(pattern.out())) != S_OK || !pattern) return false;
    const int first = exactMenuExpansion(element.get());
    if (first < 0 || !approvedMenuLocation(element.get(), a, type)
        || !exactMenuRoot(element.get(), root.get(), rootID, window, pid)
        || !currentScopedControl(element.get(), id, window, pid, type)
        || exactMenuExpansion(element.get()) != first
        || !elementHandleCache().stillCurrent(rootID, root.get(), rootGeneration)
        || !elementHandleCache().stillCurrent(id, element.get(), generation)) return false;
    out = {first, generation, rootGeneration};
    return true;
}

int lumiere_uia_menu_read(const char* target_id, const char* root_id, uintptr_t window, int32_t pid,
        const lumiere_uia_menu_identity* approved, lumiere_uia_menu_state* out) {
    if (!out) return -1;
    *out = {};
    try {
        ensureThreadCOM(); ComPtr<IUIAutomationExpandCollapsePattern> pattern;
        return approved && target_id && root_id && readRetainedMenu(target_id, root_id,
            reinterpret_cast<HWND>(window), pid, *approved, pattern, *out) ? 0 : -1;
    } catch (...) { return -1; }
}

int lumiere_uia_menu_set_checked(const char* target_id, const char* root_id, uintptr_t window, int32_t pid,
        const lumiere_uia_menu_identity* approved, const lumiere_uia_menu_state* before, int expanded,
        lumiere_uia_mutation_check check, lumiere_uia_mutation_check commit, void* context) {
    bool dispatched = false;
    try {
        if (!approved || !before || !target_id || !root_id || !check || !commit || (expanded != 0 && expanded != 1)
            || before->expanded != 1 - expanded || !before->generation || !before->root_generation) return 2;
        // Authorization may wait for the UI host. Re-read all native facts AFTER
        // that check, then atomically claim the live request at the final line.
        if (!check(context)) return 4;
        ensureThreadCOM(); ComPtr<IUIAutomationExpandCollapsePattern> pattern;
        lumiere_uia_menu_state now{};
        if (!readRetainedMenu(target_id, root_id, reinterpret_cast<HWND>(window), pid, *approved, pattern, now)
            || now.expanded != before->expanded || now.generation != before->generation
            || now.root_generation != before->root_generation) return 2;
        return checkedReceiptMutation(commit, context, [&] {
            dispatched = true;
            return expanded ? pattern->Expand() : pattern->Collapse();
        });
    } catch (...) { return dispatched ? 3 : 2; }
}

// Real direct-parent relation, not ID-prefix, rectangle overlap or title
// similarity. Only a single intermediate Menu container is allowed.
static bool exactDirectMenuChild(IUIAutomationElement* child, IUIAutomationElement* parent,
        const std::string& parentID, HWND window, int32_t pid) {
    IUIAutomation* uia = sharedUIA(); ComPtr<IUIAutomationTreeWalker> walker;
    ComPtr<IUIAutomationElement> first, second;
    if (!uia || !child || !parent || uia->get_ControlViewWalker(walker.out()) != S_OK || !walker
        || walker->GetParentElement(child, first.out()) != S_OK || !first) return false;
    BOOL same = FALSE;
    if (uia->CompareElements(first.get(), parent, &same) != S_OK) return false;
    if (same == TRUE) return exactRuntimeIdString(first.get()) == parentID;
    if (!currentScopedControl(first.get(), exactRuntimeIdString(first.get()), window, pid, UIA_MenuControlTypeId)
        || walker->GetParentElement(first.get(), second.out()) != S_OK || !second) return false;
    same = FALSE;
    return uia->CompareElements(second.get(), parent, &same) == S_OK && same == TRUE
        && exactRuntimeIdString(second.get()) == parentID;
}

static bool terminalMenuItem(IUIAutomationElement* item) {
    bool canExpand = false;
    if (!explicitBooleanProperty(item, UIA_IsExpandCollapsePatternAvailablePropertyId, false, canExpand)) return false;
    if (!canExpand) return true;
    VARIANT raw; VariantInit(&raw);
    const auto hr = item->GetCurrentPropertyValueEx(UIA_ExpandCollapseExpandCollapseStatePropertyId, TRUE, &raw);
    const bool leaf = hr == S_OK && raw.vt == VT_I4 && raw.lVal == ExpandCollapseState_LeafNode;
    return VariantClear(&raw) == S_OK && leaf;
}

static bool retainedMenuChild(const std::string& itemID, const lumiere_uia_menu_identity& approvedItem,
        const std::string& parentID, const lumiere_uia_menu_identity& approvedParent, const std::string& rootID,
        HWND window, int32_t pid, ComPtr<IUIAutomationInvokePattern>& invoke, lumiere_uia_menu_child_binding& out) {
    if (itemID.empty() || parentID.empty() || rootID.empty() || itemID == parentID || parentID == rootID
        || itemID == rootID || !approvedMenuIdentity(approvedItem) || approvedItem.kind != 0
        || !approvedMenuIdentity(approvedParent) || GetForegroundWindow() != window) return false;
    ComPtr<IUIAutomationElement> item, parent, root; uint64_t i = 0, p = 0, r = 0;
    item.ptr = elementHandleCache().get(itemID, &i);
    parent.ptr = elementHandleCache().get(parentID, &p);
    root.ptr = elementHandleCache().get(rootID, &r);
    const CONTROLTYPEID parentType = approvedParent.kind == 0 ? UIA_MenuItemControlTypeId : UIA_MenuControlTypeId;
    bool available = false;
    if (!i || !p || !r || !currentScopedControl(item.get(), itemID, window, pid, UIA_MenuItemControlTypeId)
        || !currentScopedControl(parent.get(), parentID, window, pid, parentType)
        || !exactMenuRoot(parent.get(), root.get(), rootID, window, pid)
        || !exactDirectMenuChild(item.get(), parent.get(), parentID, window, pid) || !terminalMenuItem(item.get())
        || !explicitBooleanProperty(item.get(), UIA_IsInvokePatternAvailablePropertyId, false, available) || !available
        || item->GetCurrentPatternAs(UIA_InvokePatternId, __uuidof(IUIAutomationInvokePattern),
                                     reinterpret_cast<void**>(invoke.out())) != S_OK || !invoke
        // An empty observed help string is still part of the terminal
        // command's meaning. Only an explicitly supported, zero-length BSTR
        // matches it; unsupported, null or changed text never permits Invoke.
        || !approvedMenuLocation(parent.get(), approvedParent, parentType, true)
        || !approvedMenuLocation(item.get(), approvedItem, UIA_MenuItemControlTypeId, true)
        || !exactDirectMenuChild(item.get(), parent.get(), parentID, window, pid)
        || !exactMenuRoot(parent.get(), root.get(), rootID, window, pid)
        || !currentScopedControl(parent.get(), parentID, window, pid, parentType)
        || !currentScopedControl(item.get(), itemID, window, pid, UIA_MenuItemControlTypeId)
        || !terminalMenuItem(item.get()) || !elementHandleCache().stillCurrent(rootID, root.get(), r)
        || !elementHandleCache().stillCurrent(parentID, parent.get(), p)
        || !elementHandleCache().stillCurrent(itemID, item.get(), i)) return false;
    out = {i, p, r}; return true;
}

int lumiere_uia_menu_child_read(const char* item, const lumiere_uia_menu_identity* item_identity,
        const char* parent, const lumiere_uia_menu_identity* parent_identity, const char* root,
        uintptr_t window, int32_t pid, lumiere_uia_menu_child_binding* out) {
    if (!out) return -1;
    *out = {};
    try {
        ensureThreadCOM(); ComPtr<IUIAutomationInvokePattern> invoke;
        return item && parent && root && item_identity && parent_identity
            && retainedMenuChild(item, *item_identity, parent, *parent_identity, root,
                reinterpret_cast<HWND>(window), pid, invoke, *out) ? 0 : -1;
    } catch (...) { return -1; }
}

int lumiere_uia_menu_child_invoke_checked(const char* item, const lumiere_uia_menu_identity* item_identity,
        const char* parent, const lumiere_uia_menu_identity* parent_identity, const char* root,
        uintptr_t window, int32_t pid, const lumiere_uia_menu_child_binding* prior,
        lumiere_uia_mutation_check check, lumiere_uia_mutation_check commit, void* context) {
    bool dispatched = false;
    try {
        if (!item || !parent || !root || !item_identity || !parent_identity || !prior || !check || !commit) return 2;
        if (!check(context)) return 4;
        ensureThreadCOM(); ComPtr<IUIAutomationInvokePattern> invoke; lumiere_uia_menu_child_binding now{};
        if (!retainedMenuChild(item, *item_identity, parent, *parent_identity, root, reinterpret_cast<HWND>(window),
             pid, invoke, now) || now.item_generation != prior->item_generation
             || now.parent_generation != prior->parent_generation || now.root_generation != prior->root_generation) return 2;
        return checkedReceiptMutation(commit, context, [&] { dispatched = true; return invoke->Invoke(); });
    } catch (...) { return dispatched ? 3 : 2; }
}

// Exact post-Toggle receipt: the opposite explicit state now belongs to the
// same retained logical checkbox. Its state is not its naming identity.
// This read never resolves another handle, reads generic Value, or dispatches.
int lumiere_uia_checkbox_confirm_toggled(const char* runtime_id, uintptr_t window_token, int32_t pid,
        int expected_was_on, uint64_t expected_generation, const uint16_t* name, size_t name_length,
        int compare_help, const uint16_t* help, size_t help_length, lumiere_uia_checkbox_identity* identity) {
    if (!identity) return -1;
    *identity = {};
    try {
        if ((expected_was_on != 0 && expected_was_on != 1) || !expected_generation
            || !selectionIdentityUnits(name, name_length, 16384)
            || (compare_help != 0 && compare_help != 1)
            || (!compare_help && (!name_length || help_length))
            || (compare_help && (!help_length || !selectionIdentityUnits(help, help_length, 16384)))) return -1;
        ensureThreadCOM();
        const std::string id = runtime_id ? runtime_id : "";
        HWND window = reinterpret_cast<HWND>(window_token);
        ComPtr<IUIAutomationElement> element;
        ComPtr<IUIAutomationTogglePattern> pattern;
        uint64_t generation = 0;
        RECT frame{};
        int32_t subrole = 0;
        const int expectedNow = expected_was_on ? 0 : 1;
        if (!boundCheckbox(id, window, pid, element, pattern, generation) || generation != expected_generation
            || typedToggleState(element.get()) != expectedNow
            || !exactSelectionIdentityProperty(element.get(), UIA_NamePropertyId, name, name_length)
            || (compare_help && !exactSelectionIdentityProperty(element.get(), UIA_HelpTextPropertyId, help, help_length))
            || element->get_CurrentBoundingRectangle(&frame) != S_OK
            || !lumiere_uia_bounds::validInteger({frame.left, frame.top, frame.right, frame.bottom}, true)
            || !selectionProjectionSubrole(element.get(), UIA_CheckBoxControlTypeId, subrole)
            || typedToggleState(element.get()) != expectedNow
            || !currentCheckbox(element.get(), id, window, pid)
            || !elementHandleCache().stillCurrent(id, element.get(), generation)) return -1;
        *identity = {frame.left, frame.top, frame.right, frame.bottom, subrole};
        return 0;
    } catch (...) { return -1; }
}

// The ordinary Swift projection uses ToggleState in preference to Value.
// A direct Value comparison cannot prove that projected unnamed-cell content
// unless the current provider explicitly offers Value but not Toggle. No
// TextPattern or default availability is accepted in this narrow proof.
static bool selectedValueOnlyCell(IUIAutomationElement* element) {
    bool toggleAvailable = true, valueAvailable = false;
    return explicitBooleanProperty(element, UIA_IsTogglePatternAvailablePropertyId, false, toggleAvailable) && !toggleAvailable
        && explicitBooleanProperty(element, UIA_IsValuePatternAvailablePropertyId, false, valueAvailable) && valueAvailable;
}

int lumiere_uia_selection_confirm_selected(const char* runtime_id, uintptr_t window_token, int32_t pid, int kind,
        uint64_t expected_generation, int32_t expected_type, const uint16_t* name, size_t name_length,
        int compare_help, const uint16_t* help, size_t help_length,
        int compare_value, const uint16_t* value, size_t value_length, lumiere_uia_selected_identity* identity) {
    if (!identity) return -1;
    *identity = {};
    try {
        // Generic snapshots truncate a cell's content to at most 500 UTF-8 bytes.
        // A 497–500 byte observed prefix might already have been truncated at a
        // scalar boundary; it cannot be used to certify an unchanged item.
        if (!expected_generation || expected_type <= 0 || !selectionIdentityUnits(name, name_length, 16384)
            || (compare_help != 0 && compare_help != 1) || (compare_value != 0 && compare_value != 1)
            || (!compare_help && (!name_length || help_length || compare_value))
            || (compare_help && !selectionIdentityUnits(help, help_length, 16384))
            || (compare_help && kind == 2 && !compare_value)
            || (compare_help && kind != 2 && !help_length)
            || (compare_value && (kind != 2 || !value_length || !selectionIdentityUnits(value, value_length, 496)))
            || (!compare_value && value_length)) return -1;
        ensureThreadCOM();
        const std::string id = runtime_id ? runtime_id : "";
        HWND window = reinterpret_cast<HWND>(window_token);
        ComPtr<IUIAutomationElement> element;
        ComPtr<IUIAutomationSelectionItemPattern> pattern;
        uint64_t generation = 0; CONTROLTYPEID type = 0;
        bool selected = false;
        if (boundSelection(id, window, pid, kind, element, pattern, generation, type) != 0
            || generation != expected_generation || type != expected_type
            || !explicitBooleanProperty(element.get(), UIA_SelectionItemIsSelectedPropertyId, false, selected) || !selected
            || !exactSelectionIdentityProperty(element.get(), UIA_NamePropertyId, name, name_length)
            || (compare_help && !exactSelectionIdentityProperty(element.get(), UIA_HelpTextPropertyId, help, help_length))) return -1;
        // Content is needed only for a formerly unnamed selected cell. Never
        // read Value on a named item, another role, or a stale/secure handle.
        if (compare_value && (!currentScopedControl(element.get(), id, window, pid, type)
            || !elementHandleCache().stillCurrent(id, element.get(), generation)
            || !selectedValueOnlyCell(element.get())
            || !exactSelectionIdentityProperty(element.get(), UIA_ValueValuePropertyId, value, value_length)
            || !selectedValueOnlyCell(element.get()))) return -1;
        RECT frame{};
        int32_t subrole = 0;
        if (element->get_CurrentBoundingRectangle(&frame) != S_OK
            || !lumiere_uia_bounds::validInteger({frame.left, frame.top, frame.right, frame.bottom}, true)
            || !selectionProjectionSubrole(element.get(), type, subrole)
            || !explicitBooleanProperty(element.get(), UIA_SelectionItemIsSelectedPropertyId, false, selected) || !selected
            || !currentScopedControl(element.get(), id, window, pid, type)
            || !elementHandleCache().stillCurrent(id, element.get(), generation)) return -1;
        const int32_t rawRole = type == UIA_HeaderControlTypeId || type == UIA_HeaderItemControlTypeId ? 1
            : type == UIA_TabItemControlTypeId || type == UIA_RadioButtonControlTypeId ? 2 : 0;
        *identity = {frame.left, frame.top, frame.right, frame.bottom, rawRole, subrole};
        return 0;
    } catch (...) { return -1; }
}

// Whole-field writes use only a typed editable ValuePattern on the retained
// target. The reader returns equality, never the COM field string.
static constexpr size_t kMaxWholeValueUnits = 65'536;

static bool wholeValueUnitsValid(const uint16_t* units, size_t count) {
    return count <= kMaxWholeValueUnits && (count == 0 || units != nullptr);
}

static bool desiredValueValid(const uint16_t* units, size_t count) {
    if (!wholeValueUnitsValid(units, count)) return false;
    for (size_t i = 0; i < count; ++i) {
        const auto c = units[i];
        if ((c < 0x20 && c != 0x09 && c != 0x0a && c != 0x0d) ||
            c == 0x7f || (c >= 0xf700 && c <= 0xf8ff)) return false;
    }
    return true;
}

static bool wholeValueSame(const uint16_t* one, size_t a, const uint16_t* two, size_t b) {
    if (a != b) return false;
    for (size_t i = 0; i < a; ++i) if (one[i] != two[i]) return false;
    return true;
}

static bool valueTypeAllowed(CONTROLTYPEID type, int kind) {
    return (kind == 0 && type == UIA_EditControlTypeId)
        || (kind == 1 && (type == UIA_EditControlTypeId || type == UIA_DocumentControlTypeId));
}

static bool currentPlainEditable(IUIAutomationElement* element, const std::string& id, HWND window, int32_t pid, CONTROLTYPEID type) {
    bool readOnly = true;
    return currentScopedControl(element, id, window, pid, type)
        && explicitBooleanProperty(element, UIA_ValueIsReadOnlyPropertyId, false, readOnly) && !readOnly;
}

static bool boundWholeValue(const std::string& id, HWND window, int32_t pid, int kind,
                            ComPtr<IUIAutomationElement>& element,
                            ComPtr<IUIAutomationValuePattern>& pattern,
                            uint64_t& generation, CONTROLTYPEID& nativeType) {
    if (id.empty() || !window || window != GetForegroundWindow()) return false;
    element.ptr = elementHandleCache().get(id, &generation);
    return element && generation != 0 && element->get_CurrentControlType(&nativeType) == S_OK
        && valueTypeAllowed(nativeType, kind) && currentPlainEditable(element.get(), id, window, pid, nativeType)
        && element->GetCurrentPatternAs(UIA_ValuePatternId, __uuidof(IUIAutomationValuePattern),
              reinterpret_cast<void**>(pattern.out())) == S_OK && pattern
        && currentPlainEditable(element.get(), id, window, pid, nativeType)
        && elementHandleCache().stillCurrent(id, element.get(), generation);
}

// Explicit provider property only: a default empty VARIANT is not an empty
// field. Compare exact UTF-16, not normalized strings, summaries or prefixes.
static int compareExplicitWholeValue(IUIAutomationElement* element, const uint16_t* expected, size_t count) {
    VARIANT raw;
    VariantInit(&raw);
    const auto hr = element->GetCurrentPropertyValueEx(UIA_ValueValuePropertyId, TRUE, &raw);
    int matched = -1;
    if (hr == S_OK && raw.vt == VT_BSTR && raw.bstrVal) {
        const size_t actual = SysStringLen(raw.bstrVal);
        bool masksOnly = actual != 0 && actual <= kMaxWholeValueUnits;
        if (masksOnly) {
            for (size_t i = 0; i < actual; ++i) {
                switch (static_cast<uint16_t>(raw.bstrVal[i])) {
                    case 0x2022: case 0x25cf: case 0x2219: case 0x00b7: case 0x002a: case 0x25e6: case 0x2981: break;
                    default: masksOnly = false; break;
                }
                if (!masksOnly) break;
            }
        }
        if (actual <= kMaxWholeValueUnits && !masksOnly) {
            matched = actual == count ? 1 : 0;
            if (matched == 1) {
                for (size_t i = 0; i < count; ++i) {
                    if (static_cast<uint16_t>(raw.bstrVal[i]) != expected[i]) { matched = 0; break; }
                }
            }
        }
    }
    VariantClear(&raw);
    return matched;
}

int lumiere_uia_whole_value_compare(const char* runtime_id, uintptr_t window_token, int32_t pid, int kind,
                                    const uint16_t* expected, size_t length, uint64_t* handle_generation, int32_t* native_type) {
    if (!handle_generation || !native_type) return -1;
    *handle_generation = 0; *native_type = 0;
    try {
        if (!wholeValueUnitsValid(expected, length)) return -1;
        ensureThreadCOM();
        const std::string id = runtime_id ? runtime_id : "";
        HWND window = reinterpret_cast<HWND>(window_token);
        ComPtr<IUIAutomationElement> element;
        ComPtr<IUIAutomationValuePattern> pattern;
        uint64_t generation = 0; CONTROLTYPEID type = 0;
        if (!boundWholeValue(id, window, pid, kind, element, pattern, generation, type)) return -1;
        const int matched = compareExplicitWholeValue(element.get(), expected, length);
        if (matched < 0 || !currentPlainEditable(element.get(), id, window, pid, type)
            || !elementHandleCache().stillCurrent(id, element.get(), generation)) return -1;
        *handle_generation = generation; *native_type = type;
        return matched;
    } catch (...) { return -1; }
}

// A whole-value no-op is still about a particular approved field. Read only
// its original retained handle, exact named identity, actual role/geometry
// and complete current value. No text is serialized or mutation is issued.
static bool readWholeIdentityMetadata(IUIAutomationElement* element, PROPERTYID property,
                                      BOOL ignoreDefaults, std::u16string& text) {
    VARIANT raw;
    VariantInit(&raw);
    const auto hr = element->GetCurrentPropertyValueEx(property, ignoreDefaults, &raw);
    bool known = hr == S_OK && raw.vt == VT_BSTR && raw.bstrVal;
    try {
        if (known) {
            const size_t count = SysStringLen(raw.bstrVal);
            known = count <= 16384;
            if (known) {
                std::vector<uint16_t> units;
                units.reserve(count);
                for (size_t i = 0; i < count; ++i) units.push_back(static_cast<uint16_t>(raw.bstrVal[i]));
                known = selectionIdentityUnits(units.data(), units.size(), 16384);
                if (known) text.assign(units.begin(), units.end());
            }
        }
    } catch (...) { VariantClear(&raw); throw; }
    VariantClear(&raw);
    return known;
}

static bool wholeIdentityRole(IUIAutomationElement* element, CONTROLTYPEID type, int kind, int32_t& role) {
    std::u16string metadata;
    if (type == UIA_EditControlTypeId) {
        // Match the native projection's multiline role from its current ARIA
        // metadata, rather than borrowing a prior approved Edit subtype.
        if (!readWholeIdentityMetadata(element, UIA_AriaPropertiesPropertyId, FALSE, metadata)) return false;
        role = metadata.find(u"multiline=true") != std::u16string::npos ? 1 : 0;
    } else if (type == UIA_DocumentControlTypeId) {
        // Browser documents are AXWebArea, not approved plain text areas.
        if (!readWholeIdentityMetadata(element, UIA_FrameworkIdPropertyId, TRUE, metadata) || metadata.empty()
            || metadata == u"Chrome" || metadata == u"Gecko" || metadata == u"InternetExplorer"
            || metadata == u"MicrosoftEdge") return false;
        role = 1;
    } else return false;
    return role == kind;
}

int lumiere_uia_whole_value_confirm_equal(const char* runtime_id, uintptr_t window_token, int32_t pid, int kind,
        uint64_t expected_generation, int32_t expected_type, const uint16_t* name, size_t name_length,
        int compare_help, const uint16_t* help, size_t help_length,
        const uint16_t* value, size_t value_length, lumiere_uia_whole_identity* identity) {
    if (!identity) return -1;
    *identity = {};
    try {
        if (!expected_generation || expected_type <= 0 || !selectionIdentityUnits(name, name_length, 16384)
            || (compare_help != 0 && compare_help != 1)
            || (!compare_help && (!name_length || help_length))
            || (compare_help && (!help_length || !selectionIdentityUnits(help, help_length, 16384)))
            || !desiredValueValid(value, value_length)) return -1;
        ensureThreadCOM();
        const std::string id = runtime_id ? runtime_id : "";
        HWND window = reinterpret_cast<HWND>(window_token);
        ComPtr<IUIAutomationElement> element;
        ComPtr<IUIAutomationValuePattern> pattern;
        uint64_t generation = 0; CONTROLTYPEID type = 0;
        RECT frame{};
        int32_t role = 0, subrole = 0;
        if (!boundWholeValue(id, window, pid, kind, element, pattern, generation, type)
            || generation != expected_generation || type != expected_type
            || !exactSelectionIdentityProperty(element.get(), UIA_NamePropertyId, name, name_length)
            || (compare_help && !exactSelectionIdentityProperty(element.get(), UIA_HelpTextPropertyId, help, help_length))
            || !wholeIdentityRole(element.get(), type, kind, role)
            || element->get_CurrentBoundingRectangle(&frame) != S_OK
            || !lumiere_uia_bounds::validInteger({frame.left, frame.top, frame.right, frame.bottom}, true)
            || !selectionProjectionSubrole(element.get(), type, subrole)
            || !currentPlainEditable(element.get(), id, window, pid, type)
            || !elementHandleCache().stillCurrent(id, element.get(), generation)
            || compareExplicitWholeValue(element.get(), value, value_length) != 1
            || !currentPlainEditable(element.get(), id, window, pid, type)
            || !elementHandleCache().stillCurrent(id, element.get(), generation)) return -1;
        *identity = {frame.left, frame.top, frame.right, frame.bottom, role, subrole};
        return 0;
    } catch (...) { return -1; }
}

int lumiere_uia_whole_value_set_checked(const char* runtime_id, uintptr_t window_token, int32_t pid, int kind,
                                        const uint16_t* before, size_t before_length,
                                        const uint16_t* desired, size_t desired_length,
                                        uint64_t expected_generation, int32_t expected_type,
                                        lumiere_uia_mutation_check check, void* context) {
    bool dispatched = false;
    BSTR allocated = nullptr;
    try {
        if (!wholeValueUnitsValid(before, before_length) || !desiredValueValid(desired, desired_length)
            || wholeValueSame(before, before_length, desired, desired_length)) return 2;
        ensureThreadCOM();
        const std::string id = runtime_id ? runtime_id : "";
        HWND window = reinterpret_cast<HWND>(window_token);
        ComPtr<IUIAutomationElement> element;
        ComPtr<IUIAutomationValuePattern> pattern;
        uint64_t generation = 0; CONTROLTYPEID type = 0;
        if (!boundWholeValue(id, window, pid, kind, element, pattern, generation, type)
            || generation != expected_generation || type != expected_type) return 2;
        // A counted BSTR preserves every code unit, including an intentional empty value.
        allocated = SysAllocStringLen(reinterpret_cast<const OLECHAR*>(desired), static_cast<UINT>(desired_length));
        if (!allocated) return 2;
        // The value may have changed since pinning/approval (or pinning may
        // have returned only a preview). Never replace an unverified baseline.
        if (compareExplicitWholeValue(element.get(), before, before_length) != 1
            || !currentPlainEditable(element.get(), id, window, pid, type)
            || !elementHandleCache().stillCurrent(id, element.get(), generation)) {
            SysFreeString(allocated); return 2;
        }
        const int result = checkedReceiptMutation(check, context, [&] {
            dispatched = true;
            return pattern->SetValue(allocated);
        });
        SysFreeString(allocated);
        return result;
    } catch (...) {
        if (allocated) SysFreeString(allocated);
        return dispatched ? 3 : 2;
    }
}

// Scoped media slider receipt. No new generic RangeValue setter: use only
// the original cached control, its exact native type/ancestry/runtime ID, and
// an explicitly reported writable RangeValue with a known small change.
static bool explicitMediaDouble(IUIAutomationElement* element, PROPERTYID id, double& out) {
    if (!element) return false;
    VARIANT raw;
    VariantInit(&raw);
    const HRESULT hr = element->GetCurrentPropertyValueEx(id, TRUE, &raw);
    const bool known = hr == S_OK && raw.vt == VT_R8 && std::isfinite(raw.dblVal);
    if (known) out = raw.dblVal;
    VariantClear(&raw);
    return known;
}

// Only the approved native Name/Help identity is compared. Reuse the
// bounded exact UTF-16 comparator of the retained selected-item receipt;
// neither string is returned, and no new element or form lookup is allowed.
static bool meaningfulMediaIdentity(const uint16_t* units, size_t count) {
    for (size_t i = 0; i < count; ++i) {
        const uint16_t c = units[i];
        if (!(c >= 0x09 && c <= 0x0d) && c != 0x20 && c != 0x85 && c != 0xa0 && c != 0x1680
            && !(c >= 0x2000 && c <= 0x200a) && c != 0x2028 && c != 0x2029 && c != 0x202f
            && c != 0x205f && c != 0x3000) return true;
    }
    return false;
}

static bool validMediaIdentity(const lumiere_uia_media_slider_identity* identity) {
    if (!identity || !selectionIdentityUnits(identity->name, identity->name_length, 16384)
        || (identity->compare_help != 0 && identity->compare_help != 1)
        || (!identity->compare_help && identity->help_length)
        || (identity->compare_help && !selectionIdentityUnits(identity->help, identity->help_length, 16384))) return false;
    const bool named = meaningfulMediaIdentity(identity->name, identity->name_length);
    return named || (identity->compare_help && meaningfulMediaIdentity(identity->help, identity->help_length));
}

static bool exactMediaIdentity(IUIAutomationElement* element, const lumiere_uia_media_slider_identity& identity) {
    int32_t subrole = 0;
    return exactSelectionIdentityProperty(element, UIA_NamePropertyId, identity.name, identity.name_length)
        && (!identity.compare_help || exactSelectionIdentityProperty(element, UIA_HelpTextPropertyId,
                                                identity.help, identity.help_length))
        && selectionProjectionSubrole(element, UIA_SliderControlTypeId, subrole) && subrole == 0;
}

static bool boundMediaSlider(const std::string& id, HWND window, int32_t pid,
                             const lumiere_uia_media_slider_identity* identity,
                             ComPtr<IUIAutomationElement>& element,
                             ComPtr<IUIAutomationRangeValuePattern>& pattern,
                             lumiere_uia_media_slider_reading& state) {
    if (!validMediaIdentity(identity)) return false;
    uint64_t generation = 0;
    element.ptr = elementHandleCache().get(id, &generation);
    if (!generation || !currentScopedControl(element.get(), id, window, pid, UIA_SliderControlTypeId)
        || element->GetCurrentPatternAs(UIA_RangeValuePatternId, __uuidof(IUIAutomationRangeValuePattern),
               reinterpret_cast<void**>(pattern.out())) != S_OK || !pattern) return false;
    bool readOnly = true;
    if (!explicitBooleanProperty(element.get(), UIA_RangeValueIsReadOnlyPropertyId, false, readOnly) || readOnly
        || !explicitMediaDouble(element.get(), UIA_RangeValueMinimumPropertyId, state.minimum)
        || !explicitMediaDouble(element.get(), UIA_RangeValueMaximumPropertyId, state.maximum)
        || !explicitMediaDouble(element.get(), UIA_RangeValueSmallChangePropertyId, state.small_change)
        || !currentScopedControl(element.get(), id, window, pid, UIA_SliderControlTypeId)
        || !elementHandleCache().stillCurrent(id, element.get(), generation)
        || !exactMediaIdentity(element.get(), *identity)) return false;
    RECT rect{};
    if (!currentScopedControl(element.get(), id, window, pid, UIA_SliderControlTypeId)
        || element->get_CurrentBoundingRectangle(&rect) != S_OK
        || !explicitMediaDouble(element.get(), UIA_RangeValueValuePropertyId, state.value)
        || !elementHandleCache().stillCurrent(id, element.get(), generation)
        || GetForegroundWindow() != window) return false;
    state.left = rect.left; state.top = rect.top; state.right = rect.right; state.bottom = rect.bottom;
    state.handle_generation = generation;
    return media_slider::valid(state);
}

int lumiere_uia_media_slider_read(const char* runtime_id, uintptr_t window_token, int32_t pid,
                                  const lumiere_uia_media_slider_identity* identity,
                                  lumiere_uia_media_slider_reading* reading) {
    if (!reading) return -1;
    *reading = {};
    try {
        ensureThreadCOM();
        const std::string id = runtime_id ? runtime_id : "";
        HWND window = reinterpret_cast<HWND>(window_token);
        ComPtr<IUIAutomationElement> element;
        ComPtr<IUIAutomationRangeValuePattern> pattern;
        lumiere_uia_media_slider_reading current{};
        if (!boundMediaSlider(id, window, pid, identity, element, pattern, current)) return -1;
        *reading = current;
        return 0;
    } catch (...) { return -1; }
}

int lumiere_uia_media_slider_step_checked(const char* runtime_id, uintptr_t window_token, int32_t pid,
                                           const lumiere_uia_media_slider_identity* identity,
                                           const lumiere_uia_media_slider_reading* expected,
                                           int forward, double target, double goal,
                                           lumiere_uia_mutation_check check, void* context) {
    bool dispatched = false;
    try {
        if (!expected || !media_slider::safeStep(*expected, forward, target, goal)) return 2;
        ensureThreadCOM();
        const std::string id = runtime_id ? runtime_id : "";
        HWND window = reinterpret_cast<HWND>(window_token);
        ComPtr<IUIAutomationElement> element;
        ComPtr<IUIAutomationRangeValuePattern> pattern;
        lumiere_uia_media_slider_reading now{};
        if (!boundMediaSlider(id, window, pid, identity, element, pattern, now)
            || !media_slider::sameBaseline(*expected, now)
            || !media_slider::safeStep(now, forward, target, goal)
            || !elementHandleCache().stillCurrent(id, element.get(), now.handle_generation)
            || GetForegroundWindow() != window) return 2;
        return checkedReceiptMutation(check, context, [&] {
            dispatched = true;
            return pattern->SetValue(target);
        });
    } catch (...) { return dispatched ? 3 : 2; }
}

int lumiere_uia_perform(const char* runtime_id, const char* action) {
    const int result = lumiere_uia_perform_checked(runtime_id, action, [](void*) -> int { return 1; }, nullptr);
    return result == LUMIERE_UIA_SELECTION_PATTERN_ABSENT ? 2 : result; // preserve the unguarded ABI
}

int lumiere_uia_perform_checked(const char* runtime_id, const char* action, lumiere_uia_mutation_check check, void* context) {
    try {
        ensureThreadCOM();
        ComPtr<IUIAutomationElement> element;
        if (!resolveElement(runtime_id ? runtime_id : "", element)) return 1;
        std::string name = lowercased(action);
        if (name == "setfocus" || name == "focus" || name == "axfocus") {
            return checkedMutation(check, context, [&] { return element->SetFocus(); });
        }
        if (name == "invoke" || name == "axpress" || name == "press" || name == "click" || name == "axconfirm" || name == "confirm") {
            // A semantic tab press means SelectionItem.Select. Never substitute
            // Invoke or Toggle when a TabItem's selection cannot be established.
            if (name == "axpress" || name == "press") {
                CONTROLTYPEID type = 0;
                if (FAILED(element->get_CurrentControlType(&type))) return 2;
                if (type == UIA_TabItemControlTypeId) {
                    BOOL enabled = FALSE;
                    BOOL offscreen = TRUE;
                    ComPtr<IUIAutomationSelectionItemPattern> selection;
                    if (FAILED(element->get_CurrentIsEnabled(&enabled)) || !enabled ||
                        FAILED(element->get_CurrentIsOffscreen(&offscreen)) || offscreen ||
                        FAILED(element->GetCurrentPatternAs(UIA_SelectionItemPatternId,
                            __uuidof(IUIAutomationSelectionItemPattern), reinterpret_cast<void**>(selection.out()))) ||
                        !selection) return 2;
                    BOOL selected = FALSE;
                    if (SUCCEEDED(selection->get_CurrentIsSelected(&selected)) && selected) return 0;
                    // If Select returns a failure after dispatch, the tab may
                    // already have changed. The caller must not retry or close
                    // another tab on this uncertain result.
                    const int selectedResult = checkedMutation(check, context, [&] { return selection->Select(); });
                    if (selectedResult != 0) return selectedResult;
                    selected = FALSE;
                    return SUCCEEDED(selection->get_CurrentIsSelected(&selected)) && selected ? 0 : 3;
                }
            }
            ComPtr<IUIAutomationInvokePattern> invoke;
            if (SUCCEEDED(element->GetCurrentPatternAs(UIA_InvokePatternId, __uuidof(IUIAutomationInvokePattern), reinterpret_cast<void**>(invoke.out()))) && invoke) {
                return checkedMutation(check, context, [&] { return invoke->Invoke(); });
            }
            ComPtr<IUIAutomationTogglePattern> toggle;
            if (SUCCEEDED(element->GetCurrentPatternAs(UIA_TogglePatternId, __uuidof(IUIAutomationTogglePattern), reinterpret_cast<void**>(toggle.out()))) && toggle) {
                return checkedMutation(check, context, [&] { return toggle->Toggle(); });
            }
            // A tab or a list item is pressed by selecting it.
            ComPtr<IUIAutomationSelectionItemPattern> item;
            if (SUCCEEDED(element->GetCurrentPatternAs(UIA_SelectionItemPatternId, __uuidof(IUIAutomationSelectionItemPattern), reinterpret_cast<void**>(item.out()))) && item) {
                return checkedMutation(check, context, [&] { return item->Select(); });
            }
            return 2;
        }
        if (name == "axincrement" || name == "axdecrement") {
            ComPtr<IUIAutomationRangeValuePattern> range;
            double value = 0, step = 0, low = 0, high = 0;
            if (!(SUCCEEDED(element->GetCurrentPatternAs(UIA_RangeValuePatternId, __uuidof(IUIAutomationRangeValuePattern), reinterpret_cast<void**>(range.out()))) && range)
                || FAILED(range->get_CurrentValue(&value)) || FAILED(range->get_CurrentMinimum(&low))
                || FAILED(range->get_CurrentMaximum(&high)) || !(high > low)) return 2;
            if (FAILED(range->get_CurrentSmallChange(&step)) || !(step > 0)) step = (high - low) / 20;
            value += name == "axincrement" ? step : -step;
            return checkedMutation(check, context, [&] { return range->SetValue((std::min)(high, (std::max)(low, value))); });
        }
        if (name == "toggle" || name == "axtoggle") {
            ComPtr<IUIAutomationTogglePattern> toggle;
            if (!(SUCCEEDED(element->GetCurrentPatternAs(UIA_TogglePatternId, __uuidof(IUIAutomationTogglePattern), reinterpret_cast<void**>(toggle.out()))) && toggle)) return 2;
            return checkedMutation(check, context, [&] { return toggle->Toggle(); });
        }
        // A runtime ID/name cannot attest a bounded expansion; all expansion
        // routes must use the exact typed API. No generic or ambiguous toggle.
        if (name == "expand" || name == "collapse" || name == "expandcollapse" || name == "axexpand" || name == "axcollapse") return 2;
        if (name == "select" || name == "axselect") {
            ComPtr<IUIAutomationSelectionItemPattern> pattern;
            const HRESULT hr = element->GetCurrentPatternAs(UIA_SelectionItemPatternId, __uuidof(IUIAutomationSelectionItemPattern),
                reinterpret_cast<void**>(pattern.out()));
            const int lookup = selectionLookupStatus(hr, pattern.get() != nullptr);
            if (lookup != 0) return lookup;
            return checkedMutation(check, context, [&] { return pattern->Select(); });
        }
        if (name == "scrollintoview") {
            ComPtr<IUIAutomationScrollItemPattern> pattern;
            if (!(SUCCEEDED(element->GetCurrentPatternAs(UIA_ScrollItemPatternId, __uuidof(IUIAutomationScrollItemPattern), reinterpret_cast<void**>(pattern.out()))) && pattern)) return 2;
            return checkedMutation(check, context, [&] { return pattern->ScrollIntoView(); });
        }
        return 2;
    } catch (...) {
        return 3;
    }
}

int lumiere_uia_set_value(const char* runtime_id, const char* value_utf8) {
    return lumiere_uia_set_value_checked(runtime_id, value_utf8, [](void*) -> int { return 1; }, nullptr);
}

int lumiere_uia_set_value_checked(const char* runtime_id, const char* value_utf8, lumiere_uia_mutation_check check, void* context) {
    try {
        ensureThreadCOM();
        ComPtr<IUIAutomationElement> element;
        if (!resolveElement(runtime_id ? runtime_id : "", element)) return 1;
        BSTR value = bstrFromUtf8(value_utf8 ? value_utf8 : "");
        int result = 2;
        // Only a live, non-password target may receive a value write. Query
        // metadata, never its current text; refuse on error as well as password.
        // Perform this after pattern resolution and before the final session
        // callback so a slow provider cannot bypass a concurrent Stop.
        auto plainTarget = [&] {
            BOOL password = TRUE;
            return SUCCEEDED(element->get_CurrentIsPassword(&password)) && password == FALSE;
        };
        ComPtr<IUIAutomationValuePattern> pattern;
        if (SUCCEEDED(element->GetCurrentPatternAs(UIA_ValuePatternId, __uuidof(IUIAutomationValuePattern), reinterpret_cast<void**>(pattern.out()))) && pattern) {
            result = plainTarget() ? checkedMutation(check, context, [&] { return pattern->SetValue(value); }) : 2;
        } else {
            ComPtr<IUIAutomationRangeValuePattern> range;
            if (SUCCEEDED(element->GetCurrentPatternAs(UIA_RangeValuePatternId, __uuidof(IUIAutomationRangeValuePattern), reinterpret_cast<void**>(range.out()))) && range) {
                const char* text = value_utf8 ? value_utf8 : "";
                char* endPtr = nullptr;
                double parsed = std::strtod(text, &endPtr);
                // Unparseable input must not silently set the range to 0.
                result = endPtr == text || !plainTarget() ? 2 : checkedMutation(check, context, [&] { return range->SetValue(parsed); });
            }
            // No WM_SETTEXT fallback: NativeWindowHandle is often the
            // top-level/container HWND, so writing to it could rename the
            // window or hit a control other than the pinned element.
        }
        SysFreeString(value);
        return result;
    } catch (...) {
        return 3;
    }
}

int lumiere_uia_set_focus(const char* runtime_id) {
    return lumiere_uia_set_focus_checked(runtime_id, [](void*) -> int { return 1; }, nullptr);
}

int lumiere_uia_set_focus_checked(const char* runtime_id, lumiere_uia_mutation_check check, void* context) {
    try {
        ensureThreadCOM();
        ComPtr<IUIAutomationElement> element;
        if (!resolveElement(runtime_id ? runtime_id : "", element)) return 1;
        return checkedMutation(check, context, [&] { return element->SetFocus(); });
    } catch (...) {
        return 3;
    }
}

char* lumiere_uia_focused_element(void) {
    try {
        ensureThreadCOM();
        IUIAutomation* uia = sharedUIA();
        if (!uia) return nullptr;
        ComPtr<IUIAutomationElement> element;
        if (FAILED(uia->GetFocusedElement(element.out())) || !element) return nullptr;
        auto cache = makeCacheRequest(uia);
        NodeInfo node = readNode(element.get(), cache.get(), 0, focusedRuntimeId(uia));
        return dupJson(elementJson(node));
    } catch (...) {
        return nullptr;
    }
}

char* lumiere_uia_page_address(uintptr_t hwnd) {
    try {
        ensureThreadCOM();
        IUIAutomation* uia = sharedUIA();
        if (hwnd != 0) wakeAccessibilityTree(reinterpret_cast<HWND>(hwnd));
        ComPtr<IUIAutomationElement> root;
        if (!uia || hwnd == 0 || FAILED(uia->ElementFromHandle(reinterpret_cast<HWND>(hwnd), root.out())) || !root) return nullptr;
        VARIANT type, no;
        type.vt = VT_I4;
        type.lVal = UIA_DocumentControlTypeId;
        no.vt = VT_BOOL;
        no.boolVal = VARIANT_FALSE;
        ComPtr<IUIAutomationCondition> isDocument, isShown, both;
        if (FAILED(uia->CreatePropertyCondition(UIA_ControlTypePropertyId, type, isDocument.out()))
            || FAILED(uia->CreatePropertyCondition(UIA_IsOffscreenPropertyId, no, isShown.out()))
            || FAILED(uia->CreateAndCondition(isDocument.get(), isShown.get(), both.out()))) return nullptr;
        auto turn = treeReadTurn();
        if (!turn.owns_lock()) return nullptr;
        ComPtr<IUIAutomationElement> page;
        if (FAILED(root->FindFirst(TreeScope_Subtree, both.get(), page.out())) || !page) return nullptr;
        auto cache = makeCacheRequest(uia);
        NodeInfo node = readNode(page.get(), cache.get(), 0, "");
        return isWebDocument(node) ? dupJson(elementJson(node)) : nullptr;
    } catch (...) {
        return nullptr;
    }
}

int lumiere_uia_same_window(const char* one_runtime_id, const char* other_runtime_id) {
    try {
        ensureThreadCOM();
        IUIAutomation* uia = sharedUIA();
        ComPtr<IUIAutomationTreeWalker> walker;
        if (!uia || FAILED(uia->get_ControlViewWalker(walker.out())) || !walker) return 0;
        auto window = [&](const char* id) -> HWND {
            ComPtr<IUIAutomationElement> cursor;
            if (!resolveElement(id ? id : "", cursor)) return nullptr;
            for (int level = 0; level < 64 && cursor; ++level) {
                UIA_HWND handle = nullptr;
                if (SUCCEEDED(cursor->get_CurrentNativeWindowHandle(&handle)) && handle) {
                    return GetAncestor(static_cast<HWND>(handle), GA_ROOT);
                }
                ComPtr<IUIAutomationElement> parent;
                if (FAILED(walker->GetParentElement(cursor.get(), parent.out()))) break;
                cursor = std::move(parent);
            }
            return nullptr;
        };
        const HWND one = window(one_runtime_id);
        return one && one == window(other_runtime_id) ? 1 : 0;
    } catch (...) {
        return 0;
    }
}

int lumiere_uia_is_descendant_of(const char* ancestor_runtime_id, const char* descendant_runtime_id) {
    try {
        ensureThreadCOM();
        const std::string ancestorId = ancestor_runtime_id ? ancestor_runtime_id : "";
        const std::string descendantId = descendant_runtime_id ? descendant_runtime_id : "";
        if (ancestorId.empty() || descendantId.empty()) return 0;
        if (ancestorId == descendantId) return 1;
        IUIAutomation* uia = sharedUIA();
        if (!uia) return 0;
        ComPtr<IUIAutomationElement> ancestor;
        ComPtr<IUIAutomationElement> descendant;
        if (!resolveElement(ancestorId, ancestor) || !resolveElement(descendantId, descendant)) return 0;
        ComPtr<IUIAutomationTreeWalker> walker;
        if (FAILED(uia->get_ControlViewWalker(walker.out())) || !walker) return 0;
        ComPtr<IUIAutomationElement> cursor;
        cursor.ptr = descendant.get();
        cursor.ptr->AddRef();
        for (int level = 0; level < 64 && cursor; ++level) {
            ComPtr<IUIAutomationElement> parent;
            if (FAILED(walker->GetParentElement(cursor.get(), parent.out())) || !parent) break;
            BOOL same = FALSE;
            if (SUCCEEDED(uia->CompareElements(parent.get(), ancestor.get(), &same)) && same) return 1;
            cursor = std::move(parent);
        }
        return 0;
    } catch (...) {
        return 0;
    }
}

void* lumiere_uia_events_start(int32_t target_pid,lumiere_uia_event_callback callback,
                               void* context,lumiere_uia_event_release_context release_context) {
    // Consume this retain on every outcome, even an invalid callback,
    // allocation failure, or worker startup timeout.
    lumiere_uia_event_lifetime::ContextOwner ownedContext(context,release_context);
    if (!callback || (context && !release_context)) return nullptr;
    try {
        (void)eventRegistry(); // initialize before any worker/hook can enter it
        auto watcher=std::make_shared<UiEventWatcher>(std::move(ownedContext),callback,target_pid);
        watcher->readyEvent=CreateEventW(nullptr,TRUE,FALSE,nullptr);
        watcher->stopEvent=CreateEventW(nullptr,TRUE,FALSE,nullptr);
        if (!watcher->readyEvent || !watcher->stopEvent) return nullptr;

        auto caller=std::make_unique<UiEventOwner>(watcher);
        auto worker=std::make_unique<UiEventOwner>(watcher);
        // Transfer before CreateThread: the worker may exit before it returns.
        auto* workerContext=worker.release();
        watcher->thread=CreateThread(nullptr,0,uiEventThreadProc,workerContext,0,&watcher->threadId);
        if (!watcher->thread) {
            delete workerContext;
            return nullptr;
        }
        if (WaitForSingleObject(watcher->readyEvent,5000)!=WAIT_OBJECT_0 ||
            !watcher->started.load() || !watcher->lifetime.admitsCallback()) {
            // Do not wait again on a failed startup. The worker retains its
            // context and cleans up on its own thread whenever it exits.
            requestWatcherStop(*watcher);
            return nullptr;
        }
        return caller.release();
    } catch (...) {
        return nullptr;
    }
}

void lumiere_uia_events_stop(void* handle) {
    // Consume the caller handle exactly once. The worker owns an independent
    // reference, so WAIT_TIMEOUT/WAIT_FAILED can never free live thread state.
    std::unique_ptr<UiEventOwner> caller(static_cast<UiEventOwner*>(handle));
    if (!caller || !*caller) return;
    UiEventWatcher& watcher=**caller;
    requestWatcherStop(watcher);
    if (watcher.thread && GetCurrentThreadId()!=watcher.threadId) {
        if (WaitForSingleObject(watcher.thread,5000)!=WAIT_OBJECT_0) return;
    }
}

void lumiere_uia_free(char* text) {
    std::free(text);
}

} // extern "C"
