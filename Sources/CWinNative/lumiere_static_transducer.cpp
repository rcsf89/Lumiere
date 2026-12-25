// Optional, statically linked Windows speech backend. Default builds contain refusal stubs.
// Catalogue adapted from the upstream Windows implementation (Apache-2.0); see NOTICE. Nothing is downloaded.
#include "lumiere_win_native.h"
#if defined(LUMIERE_WITH_REVIEWED_TRANSDUCER)
#if !defined(_WIN64) || (!defined(_M_X64) && !defined(__x86_64__)) || defined(SHERPA_ONNX_BUILD_SHARED_LIBS)
#error "This adapter is for an approved Windows x64, CPU-only, all-static engine."
#endif
#define NOMINMAX
#include <windows.h>
#include <shlobj.h>
#include <bcrypt.h>
#include <sherpa-onnx/c-api/c-api.h>
#include <array>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <string>
#include <string_view>
#include <vector>
#pragma comment(lib,"bcrypt.lib")

namespace {
// Source identity pinned to the signed upstream release commit. The build wrapper
// separately checks exact reviewed hashes of every header and static archive.
constexpr std::string_view approved = "932f9164ec942b0dc7599cc2aa11499b76cf74bd";
constexpr bool commitOK() {
    if (approved.size() != 40) return false;
    bool nonzero = false;
    for (auto c : approved) {
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return false;
        nonzero |= c != '0';
    }
    return nonzero;
}
static_assert(commitOK(), "Invalid source pin");
bool knownBuild() {
    auto sha = SherpaOnnxGetGitSha1();
    auto ver = SherpaOnnxGetVersionStr();
    // Upstream reports an abbreviated Git ID. This is a consistency check,
    // NOT artifact approval: trust comes from the full source pin and reviewed
    // dependency manifest used by the offline build wrapper.
    if (!sha || !ver || std::strcmp(ver, "1.12.37") != 0) return false;
    const auto length = strnlen_s(sha, 41);
    return length >= 7 && length <= approved.size() &&
           approved.substr(0, length) == std::string_view(sha, length);
}
struct Pin { const char *name; uint64_t bytes; const char *sha; };
constexpr Pin para[] = {
    {"tokens.txt",93939,"d58544679ea4bc6ac563d1f545eb7d474bd6cfa467f0a6e2c1dc1c7d37e3c35d"},
    {"joiner.int8.onnx",6355277,"cbd02f3696e9944970111fb439d9c3fd365a80374565f13f2b9c7007d253fc98"},
    {"decoder.int8.onnx",11845274,"0222a86147299d4dee90edf95b6d13827edb42ad8b7c9cf0b2582f030937c0b5"},
    {"encoder.int8.onnx",653312901,"269c3819b33395c9a85b68afa6378d76cb52ccb2f38cb9e657285c23e0a1ebe8"}
};
constexpr Pin fluid[] = {
    {"tokens.txt",93939,"d58544679ea4bc6ac563d1f545eb7d474bd6cfa467f0a6e2c1dc1c7d37e3c35d"},
    {"joiner.int8.onnx.data",6564352,"7473427ab99417fae8cf7025ba11507cb5dcc223194bae2f79064dde0936d0af"},
    {"joiner.int8.onnx",2754,"c0e995b659ed5e15fc0c38408ee56cd9a03e6d3329f304c32b9d5017c8cdd381"},
    {"decoder.int8.onnx.data",47251456,"632c3cbf59d3e52d2f7f4dda3bf8e28c045f7a3bb3dbef0f44529ba63926efaa"},
    {"decoder.int8.onnx",4797,"0bd3e225124a8a90373e500f62516270fd85fdf42237aa569489b232d21cac08"},
    {"encoder-model.int8.onnx.data",745971712,"d2f8bfbb1fa399f207cde85aa3fabee0d67f6730cb31cbf31832c10de69f9c3c"},
    {"encoder.int8.onnx",955592,"07ad77459bd3bb165c2c53e978ed1dfd64c6e129b18af2ec5ee38343be1d4451"}
};
struct Close { void operator()(void* h) const { if (h && h != INVALID_HANDLE_VALUE) CloseHandle(h); } };
using Held = std::unique_ptr<void, Close>;
struct Model {
    std::vector<Held> locks;
    const SherpaOnnxOfflineRecognizer* recognizer = nullptr;
    ~Model() { if (recognizer) SherpaOnnxDestroyOfflineRecognizer(recognizer); }
};
bool verify(HANDLE h, const Pin& pin) {
    LARGE_INTEGER size{};
    if (!GetFileSizeEx(h, &size) || size.QuadPart != static_cast<LONGLONG>(pin.bytes)) return false;
    struct Hash {
        BCRYPT_ALG_HANDLE alg{}; BCRYPT_HASH_HANDLE hash{};
        ~Hash() { if(hash) BCryptDestroyHash(hash); if(alg) BCryptCloseAlgorithmProvider(alg,0); }
    } state;
    if (BCryptOpenAlgorithmProvider(&state.alg,BCRYPT_SHA256_ALGORITHM,nullptr,0) != 0 ||
        BCryptCreateHash(state.alg,&state.hash,nullptr,0,nullptr,0,0) != 0) return false;
    std::array<unsigned char,65536> buf{};
    uint64_t total = 0;
    for (;;) {
        DWORD n = 0;
        if (!ReadFile(h,buf.data(),static_cast<DWORD>(buf.size()),&n,nullptr)) return false;
        if (!n) break;
        if ((total += n) > pin.bytes || BCryptHashData(state.hash,buf.data(),n,0) != 0) return false;
    }
    std::array<unsigned char,32> digest{};
    if (total != pin.bytes || BCryptFinishHash(state.hash,digest.data(),32,0) != 0) return false;
    const char* digits = "0123456789abcdef";
    for (size_t i=0; i<digest.size(); ++i)
        if (pin.sha[i*2] != digits[digest[i] >> 4] || pin.sha[i*2+1] != digits[digest[i] & 15]) return false;
    return true;
}
bool lockPath(Model& m, const std::wstring& path, const Pin* pin = nullptr) {
    const bool dir = !pin;
    Held h(CreateFileW(path.c_str(),dir ? FILE_READ_ATTRIBUTES : GENERIC_READ,FILE_SHARE_READ,nullptr,
        OPEN_EXISTING,FILE_FLAG_OPEN_REPARSE_POINT | (dir? FILE_FLAG_BACKUP_SEMANTICS : FILE_FLAG_SEQUENTIAL_SCAN),nullptr));
    BY_HANDLE_FILE_INFORMATION info{};
    if (h.get() == INVALID_HANDLE_VALUE || GetFileType(h.get()) != FILE_TYPE_DISK ||
        !GetFileInformationByHandle(h.get(), &info) || bool(info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != dir ||
        (info.dwFileAttributes & (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DEVICE)) ||
        (!dir && (info.nNumberOfLinks != 1 || !verify(h.get(), *pin)))) return false;
    m.locks.push_back(std::move(h)); // Reject changes, replace-by-rename and delete throughout the recognizer lifetime.
    return true;
}
std::unique_ptr<Model> openModel(int id) {
    if ((id != 1 && id != 2) || !knownBuild()) return {};
    PWSTR local = nullptr;
    if (FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppData,KF_FLAG_DONT_VERIFY,nullptr,&local)) || !local) return {};
    std::unique_ptr<wchar_t, decltype(&CoTaskMemFree)> known(local, CoTaskMemFree);
    std::wstring folder(local);
    folder += L"\\Lumiere\\VoiceModels\\";
    folder += id == 1 ? L"parakeet-v3" : L"fluid-speech-pro";
    // sherpa 1.12.37 may open model files via ANSI. Never change the process's cwd or
    // let it silently resolve a different file for a name not representable without loss.
    const std::string narrow(folder.begin(), folder.end());
    if (folder.size() < 4 || !(folder[0] >= L'A' && folder[0] <= L'Z' || folder[0] >= L'a' && folder[0] <= L'z') ||
        folder[1] != L':' || folder[2] != L'\\' || folder.find(L':',2) != std::wstring::npos ||
        folder.find_first_not_of(L"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789\\: _.-()") != std::wstring::npos ||
        GetDriveTypeW(folder.substr(0,3).c_str()) != DRIVE_FIXED) return {};
    auto m = std::make_unique<Model>();
    if (!lockPath(*m,folder.substr(0,3))) return {};
    for (size_t pos=3; pos < folder.size();) {
        auto sep = folder.find(L'\\',pos);
        const auto part = folder.substr(pos,sep==std::wstring::npos? std::wstring::npos : sep-pos);
        if (part.empty() || part == L"." || part == L".." || part.back() == L'.' || part.back() == L' ' ||
            !lockPath(*m,folder.substr(0,sep))) return {};
        if (sep == std::wstring::npos) break;
        pos = sep+1;
    }
    const Pin* pins = id==1?para:fluid;
    const size_t count = id==1?sizeof(para)/sizeof(*para):sizeof(fluid)/sizeof(*fluid);
    for (size_t i=0;i<count;++i) {
        const std::string name(pins[i].name);
        if (!lockPath(*m, folder+L"\\"+std::wstring(name.begin(),name.end()), &pins[i])) return {};
    }
    // Only the pinned graphs, tokens and sidecars are referenced. No runtime library is read here.
    std::string enc=narrow+"\\encoder.int8.onnx", dec=narrow+"\\decoder.int8.onnx",
        join=narrow+"\\joiner.int8.onnx", tokens=narrow+"\\tokens.txt";
    SherpaOnnxOfflineRecognizerConfig cfg{};
    cfg.feat_config.sample_rate=16000; cfg.feat_config.feature_dim=80;
    cfg.model_config.transducer.encoder=enc.c_str(); cfg.model_config.transducer.decoder=dec.c_str();
    cfg.model_config.transducer.joiner=join.c_str(); cfg.model_config.tokens=tokens.c_str();
    cfg.model_config.provider="cpu"; cfg.model_config.model_type="nemo_transducer"; cfg.model_config.num_threads=2;
    cfg.decoding_method="greedy_search";
    m->recognizer=SherpaOnnxCreateOfflineRecognizer(&cfg);
    if (!m->recognizer) return {};
    return m;
}
} // namespace
extern "C" int lumiere_stt_static_available(void) { return knownBuild()?1:0; }
extern "C" void* lumiere_stt_static_open(int id) {
    try { return openModel(id).release(); } catch (...) { return nullptr; }
}
extern "C" char* lumiere_stt_static_decode(void* handle, const uint8_t* pcm, size_t size) {
    if (!handle || !pcm || size == 0 || size > 960000 || size%2) return nullptr;
    try {
        auto* m=static_cast<Model*>(handle);
        std::vector<float> samples(size/2);
        for (size_t i=0; i<samples.size(); ++i) {
            unsigned bits=static_cast<unsigned>(pcm[2*i]) | (static_cast<unsigned>(pcm[2*i+1])<<8);
            int value=bits<32768?static_cast<int>(bits):static_cast<int>(bits)-65536;
            samples[i]=static_cast<float>(value)/32768.0f;
        }
        auto stream=std::unique_ptr<const SherpaOnnxOfflineStream,decltype(&SherpaOnnxDestroyOfflineStream)>(
            SherpaOnnxCreateOfflineStream(m->recognizer),SherpaOnnxDestroyOfflineStream);
        if (!stream) return nullptr;
        SherpaOnnxAcceptWaveformOffline(stream.get(),16000,samples.data(),static_cast<int>(samples.size()));
        SherpaOnnxDecodeOfflineStream(m->recognizer,stream.get());
        auto result=std::unique_ptr<const SherpaOnnxOfflineRecognizerResult,decltype(&SherpaOnnxDestroyOfflineRecognizerResult)>(
            SherpaOnnxGetOfflineStreamResult(stream.get()),SherpaOnnxDestroyOfflineRecognizerResult);
        if (!result || !result->text || strnlen_s(result->text,16385) > 16384) return nullptr;
        return _strdup(result->text);
    } catch (...) { return nullptr; }
}
extern "C" void lumiere_stt_static_close(void* p) { delete static_cast<Model*>(p); }
#else
extern "C" int lumiere_stt_static_available(void) { return 0; }
extern "C" void* lumiere_stt_static_open(int) { return nullptr; }
extern "C" char* lumiere_stt_static_decode(void*, const uint8_t*, size_t) { return nullptr; }
extern "C" void lumiere_stt_static_close(void*) {}
#endif
