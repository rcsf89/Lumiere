#!/usr/bin/env python3
"""Generated-buffer tests only. No desktop, WIC, model, input, network, or image files."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def run(*args, cwd, env=None):
    subprocess.run([str(x) for x in args], cwd=cwd, env=env, check=True)


def swift_env(tmp, executable):
    tool = Path(shutil.which(str(executable)) or str(executable)).absolute()
    env = os.environ.copy()
    env.update(HOME=str(tmp), XDG_CACHE_HOME=str(tmp / "cache"),
               CLANG_MODULE_CACHE_PATH=str(tmp / "clang-cache"),
               SWIFTPM_MODULECACHE_OVERRIDE=str(tmp / "module-cache"),
               PATH=str(tool.parent) + os.pathsep + env["PATH"])
    return env


def ordered(text, *tokens):
    cursor = 0
    for token in tokens:
        at = text.find(token, cursor)
        if at < 0:
            raise ValueError(f"Missing or reordered production boundary: {token}")
        cursor = at + len(token)


def native(tmp, cxx):
    p = ROOT / "Sources/CWinNative"
    source = (p / "imaging.cpp").read_text()
    swift = (ROOT / "Sources/LumiereWindows/WindowsScreenSource.swift").read_text()
    # Check that the tested logic is actually in the producer/consumer path.
    encoder = source.split("int encodePngOrJpeg(", 1)[1]
    ordered(encoder, "CreateStreamOnHGlobal(nullptr, TRUE", "encoder->Commit()",
            "return exportCommittedStream(stream.get(), out_data, out_size)")
    transfer = source[source.index("int exportCommittedStream("):source.index("int encodePngOrJpeg(")]
    ordered(transfer, "stream->Stat(", "GetHGlobalFromStream(", "lumiere_wic::exactLength(",
            "GlobalLock(", "std::malloc(byteCount)", "std::memcpy(copy, locked, byteCount)",
            "GlobalUnlock(hGlobal)", "*out_data = copy", "*out_size = byteCount")
    entry = source[source.index("int lumiere_win_encode_image("):]
    ordered(entry, "*out_data = nullptr", "*out_size = 0", "lumiere_wic::inputFits",
            "const WicApartment", "apartment.usable()", "return encodePngOrJpeg(")
    assert source.count("std::memcpy(") == 1
    assert "std::free(ptr)" in entry
    encoded = swift.split("private static func encode(rgba:", 1)[1].split("/// Paint physical", 1)[0]
    ordered(encoded, "footprint.fitsNativeCaptureBudget", "lumiere_win_encode_image(",
            "NativeEncodedImageBytes.take(status: status, buffer: &outData, count: outSize,",
            "release: { lumiere_win_free($0) }", "return (data, mimeType)", "PNGEncoder.encodeRGBA(")
    assert "Data(bytes:" not in encoded and encoded.count("lumiere_win_free(") == 1
    # Compile the actual bounds, apartment lifetime, and exact stream-copy body
    # against intentionally small COM/stream/HGLOBAL stand-ins. This is not a
    # substitute for compiling the complete TU or invoking Microsoft's real WIC.
    apt = source[source.index("struct WicApartment {"):source.index("int exportCommittedStream(")]
    (tmp / "fixture.cpp").write_text(NATIVE_PREFIX + apt + transfer + NATIVE_TEST)
    run(cxx, "-std=c++17", "-Wall", "-Wextra", "-Werror", "-I", p,
        tmp / "fixture.cpp", "-o", tmp / "native-fixture", cwd=tmp)
    run(tmp / "native-fixture", cwd=tmp)


NATIVE_PREFIX = r"""
#include "wic_capture_bounds.h"
#include <cassert>
#include <climits>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <vector>
using HRESULT = std::int32_t;
#define SUCCEEDED(x) ((x)>=0)
#define FAILED(x) ((x)<0)
constexpr int COINIT_MULTITHREADED = 0, STATFLAG_NONAME = 1;
constexpr HRESULT RPC_E_CHANGED_MODE = -2;
int inits=0, uninits=0;
HRESULT status=0;
HRESULT CoInitializeEx(void*, int) { ++inits; return status; }
void CoUninitialize() { ++uninits; }
struct STATSTG { struct { std::uint64_t QuadPart; } cbSize{}; };
struct Stream {
    std::uint64_t logical=0;
    std::vector<std::uint8_t> storage;
    bool statWorks=true, handleWorks=true, noHandle=false, lockWorks=true;
    int locks=0, unlocks=0;
    HRESULT Stat(STATSTG* s, int) { s->cbSize.QuadPart=logical; return statWorks?0:-1; }
};
using IStream = Stream;
using HGLOBAL = Stream*;
HRESULT GetHGlobalFromStream(Stream* s, HGLOBAL* h) {
    *h=s->noHandle?nullptr:s; return s->handleWorks?0:-1;
}
size_t GlobalSize(HGLOBAL s) { return s->storage.size(); }
void* GlobalLock(HGLOBAL s) {
    if (!s->lockWorks) return nullptr;
    ++s->locks; return s->storage.data();
}
void GlobalUnlock(HGLOBAL s) { ++s->unlocks; }
"""

NATIVE_TEST = r"""
int main() {
    using namespace lumiere_wic;
    static_assert(maxEncodedBytes == 512ULL*1024*1024, "Review Swift and native ceilings together");
    for (const int invalid : {INT_MIN,-1,0}) {
        assert(!inputFits(invalid,1) && !inputFits(1,invalid));
    }
    assert(inputFits(1,1) && inputFits(1<<26,1) && inputFits(8192,8192));
    assert(!inputFits((1<<26)+1,1) && !inputFits(8192,8193) && !inputFits(INT_MAX,INT_MAX));
    assert(!exactLength(0, 0) && !exactLength(1, 0) && exactLength(1, 4)==1);
    assert(exactLength(maxEncodedBytes, maxEncodedBytes)==maxEncodedBytes);
    assert(!exactLength(maxEncodedBytes+1, static_cast<size_t>(maxEncodedBytes+1)));
    assert(!exactLength(std::numeric_limits<std::uint64_t>::max(), SIZE_MAX));
    int calls=0;
    for (const HRESULT h : {0, 1, RPC_E_CHANGED_MODE, -9}) {
        for (const bool unwind : {false,true}) {
            status=h; inits=uninits=0;
            try {
                WicApartment apartment;
                assert(apartment.usable() == (h >= 0 || h == RPC_E_CHANGED_MODE));
                if (unwind) throw 17;
            } catch (int) {}
            assert(inits==1 && uninits==(h>=0?1:0));
            ++calls;
        }
    }
    int valid=0, invalid=0;
    for (const size_t n : {1,7,16,31,255,4097,65535,262145}) {
        for (const size_t padding : {0,1,7,31}) {
            Stream s;
            s.logical=n; s.storage.resize(n+padding, 0xEE);
            for (size_t i=0;i<n;++i) s.storage[i]=static_cast<uint8_t>((i*131)^(i>>5));
            std::uint8_t* result=nullptr; size_t length=0;
            assert(exportCommittedStream(&s, &result, &length)==0);
            assert(result && length==n && std::memcmp(result, s.storage.data(), n)==0);
            assert(s.locks==1 && s.unlocks==1);
            // Mutating and destroying the fake stream does not affect the
            // independently owned malloc result. No pointer alias into HGLOBAL.
            std::vector<std::uint8_t> expected(s.storage.begin(),s.storage.begin()+n);
            std::memset(s.storage.data(),0xAB,s.storage.size());
            s.storage.clear(); s.storage.shrink_to_fit();
            assert(std::memcmp(result,expected.data(),n)==0);
            std::free(result);
            ++valid;
        }
    }
    for (int failure=0;failure<8;++failure) {
        Stream s; s.storage.assign(4,0xF5); s.logical=4;
        switch (failure) {
        case 0: s.statWorks=false;break;
        case 1: s.handleWorks=false;break;
        case 2: s.noHandle=true;break;
        case 3: s.logical=0;break;
        case 4: s.logical=5;break;
        case 5: s.logical=maxEncodedBytes+1;break;
        case 6: s.lockWorks=false;break;
        case 7: s.logical=std::numeric_limits<uint64_t>::max();break;
        }
        std::uint8_t* result=nullptr; size_t length=0;
        assert(exportCommittedStream(&s, &result, &length)!=0);
        assert(!result && length==0 && s.locks==0 && s.unlocks==0);
        ++invalid;
    }
    std::printf("Stream stand-ins: %d valid, %d rejected; apartment stand-ins: %d; input/length boundaries passed.\n",
                valid,invalid,calls);
}
"""


def typecheck_bridge(tmp, swift):
    # Typecheck the actual C ABI callback and complete Swift encode method with
    # the project's real public header. Linux supplies no WIC/WinSDK here.
    inc = tmp / "importer"
    (inc / "winsqlite").mkdir(parents=True)
    (inc / "winsqlite/winsqlite3.h").write_text("// Unused in this fixture.\n")
    shutil.copyfile(ROOT / "Sources/CWinNative/include/lumiere_win_native.h", inc / "lumiere_win_native.h")
    (inc / "module.modulemap").write_text('module CWinNative { header "lumiere_win_native.h" export * }\n')
    # Do not resolve swift's symlink to swift-driver before asking for sibling swiftc.
    raw = Path(shutil.which(str(swift)) or str(swift)).absolute()
    swiftc = raw.with_name("swiftc")
    env = swift_env(tmp, raw)
    helper = ROOT / "Sources/LumierePlatform/NativeEncodedImageBytes.swift"
    args = [swiftc, "-swift-version", "6", "-package-name", "LumiereWicFixture",
            "-module-cache-path", tmp / "swift-module-cache", "-I", inc]
    run(*args, "-emit-module", "-module-name", "LumierePlatform", helper, "-emit-module-path",
        inc / "LumierePlatform.swiftmodule", cwd=tmp, env=env)
    source = (ROOT / "Sources/LumiereWindows/WindowsScreenSource.swift").read_text()
    method = source[source.index("    private static func encode(rgba:"):source.index("    /// Paint physical")]
    # Use the actual imported C functions, with a matching test malloc/free
    # pair. The stub returns invented encoded-looking *buffers*, not real images.
    fixtures = ROOT / "scripts/tests/fixtures"
    (inc / "counters.h").write_text("void fixture_set_mode(int); int fixture_allocations(void); int fixture_frees(void);\n")
    with (inc / "module.modulemap").open("a") as mod:
        mod.write('module WicFixtureCounters { header "counters.h" export * }\n')
    driver = (fixtures / "lumiere-wic-bridge-r12.swift.in").read_text()
    assert driver.count("// INJECT_PRODUCTION_ENCODE_METHOD") == 1
    (tmp / "main.swift").write_text(driver.replace("// INJECT_PRODUCTION_ENCODE_METHOD", method))
    run("cc", "-std=c11", "-Wall", "-Wextra", "-Werror", "-I", inc, "-c",
        fixtures / "lumiere-wic-transfer-r12.c", "-o", tmp / "fake.o", cwd=tmp)
    run(*args, helper, tmp / "main.swift", tmp / "fake.o", "-o", tmp / "bridge", cwd=tmp, env=env)
    run(tmp / "bridge", cwd=tmp, env=env)
    run(*args, "-typecheck", ROOT / "Tests/LumiereWindowsTests/WindowsWICOwnershipTests.swift", cwd=tmp, env=env)
    print("C header -> Swift generated-pixel Windows test typechecked; no WinSDK execution.")



def portable(tmp, swift):
    # Small isolated package: the actual package-level source and Swift Testing
    # test file unchanged. Avoid building unrelated modules or running live tests.
    package = tmp / "Portable"
    for folder, filename in [
        ("Sources/LumierePlatform", "NativeEncodedImageBytes.swift"),
        ("Tests/LumierePlatformTests", "NativeEncodedImageBytesTests.swift")
    ]:
        (package / folder).mkdir(parents=True)
        shutil.copyfile(ROOT / folder / filename, package / folder / filename)
    (package / "Package.swift").write_text("""// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "OwnedBytesFixture", targets: [
    .target(name: "LumierePlatform"),
    .testTarget(name: "LumierePlatformTests", dependencies: ["LumierePlatform"])
])
""")
    run(swift, "test", "--cache-path", tmp / "cache", "--config-path", tmp / "config",
        "--security-path", tmp / "security", "--scratch-path", tmp / "scratch", "-j", "1",
        cwd=package, env=swift_env(tmp, swift))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--swift", default="swift")
    parser.add_argument("--cxx", default="c++")
    parser.add_argument("--native-standins-only", action="store_true")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="lumiere-wic-transfer-") as name:
        tmp = Path(name)
        native(tmp, args.cxx)
        if not args.native_standins_only:
            typecheck_bridge(tmp, args.swift)
            portable(tmp, args.swift)
