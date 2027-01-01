// Fixed known-folder location proof. No screen titles, directory enumeration,
// document content, shell command line, or resolved path leaves this file.
#ifndef NOMINMAX
#define NOMINMAX
#endif

#include "lumiere_win_native.h"
#include "com_ptr.h"
#include "known_folder_policy.hpp"
#include <windows.h>
#include <objbase.h>
#include <exdisp.h>
#include <shlobj.h>
#include <shlguid.h>
#include <knownfolders.h>
#include <servprov.h>
#include <algorithm>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>
#include <type_traits>

namespace {
using known_folder::Location;
using known_folder::different;
using known_folder::requested;
using known_folder::unavailable;

struct ComApartment {
    HRESULT status = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    ~ComApartment() { if (SUCCEEDED(status)) CoUninitialize(); }
    bool valid() const { return status == S_OK || status == S_FALSE; }
};
struct CoMemory {
    void operator()(void* p) const noexcept { CoTaskMemFree(p); }
};
using Pidl = std::unique_ptr<std::remove_pointer_t<PIDLIST_ABSOLUTE>, CoMemory>;
using CoString = std::unique_ptr<wchar_t, CoMemory>;

struct Stamp {
    HWND hwnd;
    DWORD pid;
    RECT rect;
    bool current() const {
        if (!hwnd || !pid || rect.right <= rect.left || rect.bottom <= rect.top ||
            lumiere_win_interactive_desktop() != 1 || GetForegroundWindow() != hwnd ||
            GetAncestor(hwnd, GA_ROOT) != hwnd || !IsWindowVisible(hwnd) || IsIconic(hwnd)) return false;
        DWORD observedPid = 0;
        RECT observed{};
        return GetWindowThreadProcessId(hwnd, &observedPid) != 0 && observedPid == pid &&
            GetWindowRect(hwnd, &observed) && EqualRect(&rect, &observed) &&
            GetForegroundWindow() == hwnd;
    }
};

enum class WindowKind { unavailable, other, explorer };
bool equalOrdinal(const std::wstring& left, const std::wstring& right) {
    return !left.empty() && !right.empty() &&
           CompareStringOrdinal(left.c_str(), static_cast<int>(left.size()),
                                right.c_str(), static_cast<int>(right.size()), TRUE) == CSTR_EQUAL;
}
bool actualExplorer(DWORD pid) {
    HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!process) return false;
    std::vector<wchar_t> path(32768);
    DWORD length = static_cast<DWORD>(path.size());
    BOOL ok = QueryFullProcessImageNameW(process, 0, path.data(), &length);
    CloseHandle(process);
    if (!ok || !length || length >= path.size()) return false;
    std::vector<wchar_t> windows(32768);
    UINT n = GetWindowsDirectoryW(windows.data(), static_cast<UINT>(windows.size()));
    if (!n || n >= windows.size()) return false;
    std::wstring expected(windows.data(), n);
    if (expected.back() != L'\\') expected += L'\\';
    expected += L"explorer.exe";
    return equalOrdinal(expected, std::wstring(path.data(), length));
}

WindowKind kind(const Stamp& stamp) {
    if (!stamp.current()) return WindowKind::unavailable;
    wchar_t name[128]{};
    int count = GetClassNameW(stamp.hwnd, name, 128);
    if (count <= 0 || count == 127) return WindowKind::unavailable;
    if (std::wstring(name, count) != L"CabinetWClass" && std::wstring(name, count) != L"ExploreWClass")
        return stamp.current() ? WindowKind::other : WindowKind::unavailable;
    return actualExplorer(stamp.pid) && stamp.current() ? WindowKind::explorer : WindowKind::unavailable;
}

const KNOWNFOLDERID* folderId(int folder) {
    switch (folder) {
    case 0: return &FOLDERID_Downloads;
    case 1: return &FOLDERID_Documents;
    case 2: return &FOLDERID_Desktop;
    case 3: return &FOLDERID_Pictures;
    default: return nullptr; // virtual AppsFolder and every other token are excluded
    }
}

struct FolderLocation {
    Pidl pidl;
    std::wstring path;
};
bool pathFor(PCIDLIST_ABSOLUTE pidl, std::wstring& path) {
    if (!pidl) return false;
    // The W API returns false for a non-filesystem IDList. Never use a display
    // name or a short buffer that might represent only a prefix.
    std::vector<wchar_t> buffer(32768, L'\0');
    if (!SHGetPathFromIDListEx(pidl, buffer.data(), static_cast<DWORD>(buffer.size()), GPFIDL_DEFAULT))
        return false;
    auto end = std::find(buffer.begin(), buffer.end(), L'\0');
    if (end == buffer.begin() || end == buffer.end()) return false;
    path.assign(buffer.begin(), end);
    return true;
}
bool resolveKnown(const KNOWNFOLDERID& id, FolderLocation& location) {
    // Read the current user's registered location. Do not create a folder,
    // enumerate contents, or assume USERPROFILE/Downloads etc.
    constexpr DWORD flags = KF_FLAG_DONT_VERIFY;
    PWSTR rawPath = nullptr;
    HRESULT pathResult = SHGetKnownFolderPath(id, flags, nullptr, &rawPath);
    CoString path(rawPath);
    if (pathResult != S_OK || !path || !*path) return false;
    PIDLIST_ABSOLUTE rawPidl = nullptr;
    HRESULT pidlResult = SHGetKnownFolderIDList(id, flags, nullptr, &rawPidl);
    Pidl pidl(rawPidl);
    if (pidlResult != S_OK || !pidl) return false;
    std::wstring fromPidl;
    if (!pathFor(pidl.get(), fromPidl) || fromPidl != path.get()) return false;
    location = FolderLocation{std::move(pidl), std::move(fromPidl)};
    return true;
}
Location compare(const FolderLocation& expected, const FolderLocation& actual) {
    return known_folder::compare(expected.pidl && actual.pidl && !expected.path.empty() && !actual.path.empty(),
        expected.pidl && actual.pidl && ILIsEqual(expected.pidl.get(), actual.pidl.get()) != FALSE,
        expected.path == actual.path, equalOrdinal(expected.path, actual.path));
}

bool uniqueShellWindow(IShellWindows* windows, const Stamp& stamp, ComPtr<IWebBrowserApp>& matched) {
    long count = 0;
    if (!windows || !stamp.current() || windows->get_Count(&count) != S_OK || count < 1 || count > 128)
        return false;
    known_folder::Match match{reinterpret_cast<std::uintptr_t>(stamp.hwnd)};
    for (long index = 0; index < count; ++index) {
        if (!stamp.current()) return false;
        VARIANT at{};
        at.vt = VT_I4;
        at.lVal = index;
        ComPtr<IDispatch> dispatch;
        if (windows->Item(at, dispatch.out()) != S_OK || !dispatch) return false;
        ComPtr<IWebBrowserApp> browser;
        if (dispatch->QueryInterface(__uuidof(IWebBrowserApp), ppv(browser)) != S_OK || !browser) return false;
        SHANDLE_PTR handle = 0;
        if (browser->get_HWND(&handle) != S_OK || !handle) return false;
        auto hwnd = reinterpret_cast<HWND>(handle);
        auto root = GetAncestor(hwnd, GA_ROOT);
        if (!match.add(reinterpret_cast<std::uintptr_t>(hwnd), reinterpret_cast<std::uintptr_t>(root)))
            return false;
        if (hwnd == stamp.hwnd) matched = std::move(browser);
        // No location query was made for any other browser/window.
    }
    long after = 0;
    return match.unique() && matched && windows->get_Count(&after) == S_OK && after == count && stamp.current();
}
bool sameObject(IUnknown* left, IUnknown* right) {
    ComPtr<IUnknown> a, b;
    return left && right && left->QueryInterface(__uuidof(IUnknown), ppv(a)) == S_OK &&
           right->QueryInterface(__uuidof(IUnknown), ppv(b)) == S_OK && a && b && a.get() == b.get();
}
bool shellView(IWebBrowserApp* window, const Stamp& stamp, ComPtr<IShellView>& view) {
    if (!window || !stamp.current()) return false;
    ComPtr<IServiceProvider> provider;
    ComPtr<IShellBrowser> browser;
    if (window->QueryInterface(__uuidof(IServiceProvider), ppv(provider)) != S_OK || !provider ||
        provider->QueryService(SID_STopLevelBrowser, __uuidof(IShellBrowser), ppv(browser)) != S_OK || !browser ||
        browser->QueryActiveShellView(view.out()) != S_OK || !view || !stamp.current()) return false;
    HWND viewWindow = nullptr;
    DWORD viewPid = 0;
    return view->GetWindow(&viewWindow) == S_OK && viewWindow &&
        GetAncestor(viewWindow, GA_ROOT) == stamp.hwnd && IsWindowVisible(viewWindow) &&
        GetWindowThreadProcessId(viewWindow, &viewPid) != 0 && viewPid == stamp.pid && stamp.current();
}
bool currentPidl(IShellView* view, const Stamp& stamp, Pidl& result) {
    ComPtr<IFolderView> folderView;
    ComPtr<IPersistFolder2> folder;
    if (!view || !stamp.current() ||
        view->QueryInterface(__uuidof(IFolderView), ppv(folderView)) != S_OK || !folderView ||
        folderView->GetFolder(__uuidof(IPersistFolder2), ppv(folder)) != S_OK || !folder || !stamp.current())
        return false;
    PIDLIST_ABSOLUTE rawPidl = nullptr;
    HRESULT hr = folder->GetCurFolder(&rawPidl);
    Pidl pidl(rawPidl);
    if (hr != S_OK || !pidl || !stamp.current()) return false;
    result = std::move(pidl);
    return true;
}
bool currentLocation(IShellView* view, const Stamp& stamp, FolderLocation& location) {
    Pidl pidl;
    std::wstring path;
    if (!currentPidl(view, stamp, pidl) || !pathFor(pidl.get(), path) || !stamp.current()) return false;
    location = FolderLocation{std::move(pidl), std::move(path)};
    return true;
}
Location inspect(const Stamp& stamp, const KNOWNFOLDERID& id, const FolderLocation& expected) {
    auto registrationStillMatches = [&] {
        FolderLocation current;
        return stamp.current() && resolveKnown(id, current) &&
            compare(expected, current) == requested && stamp.current();
    };
    WindowKind before = kind(stamp);
    switch (before) {
    case WindowKind::unavailable: return unavailable;
    case WindowKind::other:
        return known_folder::stableObservation([] { return different; }, registrationStillMatches,
            [&] { return kind(stamp) == WindowKind::other ? different : unavailable; });
    case WindowKind::explorer: break;
    }
    ComPtr<IShellWindows> windows;
    // The documented ShellWindows sample permits in-process/local-server
    // activation; restrict it to those local contexts, never remote activation.
    if (CoCreateInstance(CLSID_ShellWindows, nullptr, CLSCTX_INPROC_SERVER | CLSCTX_LOCAL_SERVER,
                         __uuidof(IShellWindows), ppv(windows)) != S_OK || !windows) return unavailable;
    ComPtr<IWebBrowserApp> first, second, finalWindow;
    ComPtr<IShellView> view, viewAgain, finalView;
    FolderLocation a, b;
    return known_folder::stableObservation([&] {
        if (!uniqueShellWindow(windows.get(), stamp, first) || !shellView(first.get(), stamp, view) ||
            !currentLocation(view.get(), stamp, a)) return unavailable;
        return compare(expected, a);
    }, registrationStillMatches, [&] {
        // The slow OS registration read sits BETWEEN these observations.
        // Re-establish the actual active view and full location even when
        // Explorer still has the same HWND/PID/rectangle.
        if (!uniqueShellWindow(windows.get(), stamp, second) || !sameObject(first.get(), second.get()) ||
            !shellView(second.get(), stamp, viewAgain) || !sameObject(view.get(), viewAgain.get()) ||
            !currentLocation(viewAgain.get(), stamp, b) || compare(a, b) != requested) return unavailable;
        // The full path conversion above can itself block. Obtain the actual
        // active view's PIDL once more after it, without another path lookup.
        Pidl finalPidl;
        if (!uniqueShellWindow(windows.get(), stamp, finalWindow) || !sameObject(second.get(), finalWindow.get()) ||
            !shellView(finalWindow.get(), stamp, finalView) || !sameObject(viewAgain.get(), finalView.get()) ||
            !currentPidl(finalView.get(), stamp, finalPidl) ||
            !ILIsEqual(b.pidl.get(), finalPidl.get()) || !stamp.current()) return unavailable;
        return compare(expected, b);
    });
}

// Only the requested folder's immutable native location is retained for the
// bounded readback. A changed known-folder registration invalidates this proof.
struct Prepared {
    const KNOWNFOLDERID* id;
    FolderLocation expected;
};

Stamp stampFrom(uintptr_t hwnd, int32_t pid, int32_t left, int32_t top, int32_t right, int32_t bottom) {
    return {reinterpret_cast<HWND>(hwnd), pid > 0 ? static_cast<DWORD>(pid) : 0,
            {left, top, right, bottom}};
}
} // namespace

extern "C" void* lumiere_win_known_folder_prepare(int folder, uintptr_t hwnd, int32_t pid,
    int32_t left, int32_t top, int32_t right, int32_t bottom, int* location) {
    if (!location) return nullptr;
    *location = unavailable;
    try {
        const auto* id = folderId(folder);
        const auto stamp = stampFrom(hwnd, pid, left, top, right, bottom);
        if (!id || !stamp.current()) return nullptr;
        ComApartment com;
        FolderLocation expected;
        if (!com.valid() || !resolveKnown(*id, expected) || !stamp.current()) return nullptr;
        Location result = inspect(stamp, *id, expected);
        if (result == unavailable || !stamp.current()) return nullptr;
        auto proof = std::make_unique<Prepared>(Prepared{id, std::move(expected)});
        *location = result;
        return proof.release();
    } catch (...) { return nullptr; }
}

extern "C" int lumiere_win_known_folder_verify(const void* opaque, uintptr_t hwnd, int32_t pid,
    int32_t left, int32_t top, int32_t right, int32_t bottom) {
    if (!opaque) return unavailable;
    try {
        const auto& proof = *static_cast<const Prepared*>(opaque);
        const auto stamp = stampFrom(hwnd, pid, left, top, right, bottom);
        if (!stamp.current()) return unavailable;
        ComApartment com;
        if (!com.valid() || !stamp.current()) return unavailable;
        // No known-folder registration lookup follows the final active-view
        // evidence: a same-HWND folder switch must invalidate this readback.
        return inspect(stamp, *proof.id, proof.expected);
    } catch (...) { return unavailable; }
}

extern "C" void lumiere_win_known_folder_free(void* value) {
    delete static_cast<Prepared*>(value);
}
