// Optional, explicitly reviewed dual local STT. Ordinary builds are refusal stubs.
// Separate from legacy transducer and Whisper. No activation by settings/path
// alone. The reviewed build wrapper must pin the manifest, static runtime and
// exact headers, and embed the manifest as a neutral RCDATA resource.
#include "lumiere_win_native.h"

#if defined(LUMIERE_WITH_REVIEWED_DUAL_ONNX)

#include <lumiere_reviewed_dual_onnx_pins.h>
#if !defined(LUMIERE_DUAL_ONNX_MANIFEST_SHA256) || !defined(LUMIERE_DUAL_ONNX_MANIFEST_BYTES) || \
    !defined(LUMIERE_DUAL_ONNX_BUNDLE_ROOT) || !defined(LUMIERE_DUAL_ONNX_RUNTIME_COMMIT) || \
    !defined(LUMIERE_DUAL_ONNX_RUNTIME_VERSION) || !defined(LUMIERE_DUAL_ONNX_RUNTIME_GETTER_SHA)
#error "Reviewed dual ONNX build requires exact manifest, fixed model root and runtime identity pins."
#endif
#if !defined(_WIN64) || (!defined(_M_X64) && !defined(__x86_64__)) || defined(SHERPA_ONNX_BUILD_SHARED_LIBS)
#error "Dual ONNX requires reviewed Windows x64, CPU-only, all-static runtime."
#endif

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <bcrypt.h>
#include <sherpa-onnx/c-api/c-api.h>
#include "lumiere_speech_signal.hpp"
#include <array>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <string_view>
#include <vector>
#pragma comment(lib, "bcrypt.lib")

namespace {
constexpr std::string_view kManifestSha = LUMIERE_DUAL_ONNX_MANIFEST_SHA256;
constexpr size_t kManifestBytes = LUMIERE_DUAL_ONNX_MANIFEST_BYTES;
constexpr std::wstring_view kBundleRoot = LUMIERE_DUAL_ONNX_BUNDLE_ROOT;
constexpr std::string_view kRuntimeCommit = LUMIERE_DUAL_ONNX_RUNTIME_COMMIT;
constexpr std::string_view kRuntimeVersion = LUMIERE_DUAL_ONNX_RUNTIME_VERSION;
constexpr std::string_view kRuntimeGetterSha = LUMIERE_DUAL_ONNX_RUNTIME_GETTER_SHA;
constexpr size_t kMaxAudio = 30u * 16000u * 2u; // PCM16 LE, mono, 16 kHz.
constexpr size_t kMaxText = 16384u;
constexpr int kThreads = 4;
constexpr std::array<std::string_view,7> kLocales{
    "pt-PT", "en-US", "es-ES", "fr-FR", "de-DE", "ja-JP", "zh-CN"
};

constexpr bool validHex(std::string_view value, size_t count) {
    if (value.size() != count) return false;
    bool nonzero = false;
    for (char c : value) {
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return false;
        nonzero |= c != '0';
    }
    return nonzero;
}
static_assert(validHex(kManifestSha, 64));
static_assert(kManifestBytes > 0 && kManifestBytes <= 65536);
// The independently reviewed source is exactly this commit. Its tracked
// version.cc has the historical, stale values below. The manifest binds the
// real source tree and static archives. These strings are consistency checks
// only, not provenance or permission to link a different build.
static_assert(kRuntimeCommit == "8af2b17192c6b4b39eb69d047904b4888415f0bc");
static_assert(kRuntimeVersion == "2.0.4");
static_assert(kRuntimeGetterSha == "a6201488");

int localeIndex(const char* locale) {
    if (!locale) return -1;
    const auto len = strnlen_s(locale, 16);
    if (!len || len == 16) return -1;
    const std::string_view requested(locale, len);
    for (size_t i = 0; i < kLocales.size(); ++i)
        if (requested == kLocales[i]) return static_cast<int>(i);
    return -1;
}

struct Pin { const wchar_t* name; uint64_t bytes; std::string_view sha; };
// Exact runtime-required artifacts of the tested December 25 model variant.
// Its encoder refers to the adjacent, independently pinned weights sidecar.
// These are independent of the manifest's approval flag. A new model or
// sidecar requires a separately reviewed source and manifest update.
constexpr std::wstring_view kParakeetDir = L"sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8";
constexpr std::wstring_view kCohereDir = L"sherpa-onnx-cohere-transcribe-2.0-nano-int8";
constexpr Pin kParakeet[] = {
    {L"encoder.int8.onnx", 42455691, "d3b34b1c10a55f1346d8d7d9ab20e162ecda65dc128c3eb46cc80580d5e126ec"},
    {L"encoder.int8.weights", 610897920, "20ae5418d9d0a91e0ebe711d1c308dc01b63995aa7e46da42ab2b4e53106e98f"},
    {L"decoder.int8.onnx", 11845274, "0222a86147299d4dee90edf95b6d13827edb42ad8b7c9cf0b2582f030937c0b5"},
    {L"joiner.int8.onnx", 6355277, "cbd02f3696e9944970111fb439d9c3fd365a80374565f13f2b9c7007d253fc98"},
    {L"tokens.txt", 93939, "d58544679ea4bc6ac563d1f545eb7d474bd6cfa467f0a6e2c1dc1c7d37e3c35d"},
    {L"bpe.vocab", 117408, "41d5e71b3591642eff088151efd7acd4e750124cc0054c8ba9fa3245187a4804"},
    {L"ort.config", 43, "50e7833bd35c72db4196a611dfa432ad0446a7c2fa06dbaa93b6d4ae2c864b14"}
};
constexpr Pin kCohere[] = {
    {L"cohere-encoder.int8.onnx", 754558826, "7625f9d004119645e2060e4838ac89eeece62b7908d69b210a4d33af56723104"},
    {L"cohere-decoder.int8.onnx", 199935724, "2cf352c3c11f894d5bee528a5adbaa66751dd541655996085e3fb0d7a52ed706"},
    {L"tokens.txt", 207432, "21ab6cd6f8e45f78021764f2e904e66434ff3a82508463a7f0a218eada320899"}
};
template<size_t N> constexpr bool validPins(const Pin (&pins)[N]) {
    for (const Pin& p : pins) {
        if (!p.name || !*p.name || !p.bytes || !validHex(p.sha,64)) return false;
    }
    return true;
}
static_assert(validPins(kParakeet) && validPins(kCohere));

struct Hash {
    BCRYPT_ALG_HANDLE alg = nullptr;
    BCRYPT_HASH_HANDLE hash = nullptr;
    ~Hash() {
        if (hash) BCryptDestroyHash(hash);
        if (alg) BCryptCloseAlgorithmProvider(alg,0);
    }
    bool begin() {
        return BCryptOpenAlgorithmProvider(&alg,BCRYPT_SHA256_ALGORITHM,nullptr,0)==0 &&
               BCryptCreateHash(alg,&hash,nullptr,0,nullptr,0,0)==0;
    }
    bool append(const uint8_t* bytes, ULONG count) {
        return BCryptHashData(hash,const_cast<PUCHAR>(bytes),count,0)==0;
    }
    bool matches(std::string_view expected) {
        if (!validHex(expected,64)) return false;
        std::array<uint8_t,32> digest{};
        if (BCryptFinishHash(hash,digest.data(),static_cast<ULONG>(digest.size()),0)!=0)
            return false;
        constexpr char hex[] = "0123456789abcdef";
        unsigned diff = 0;
        for (size_t i=0;i<digest.size();++i) {
            diff |= static_cast<unsigned>(expected[2*i] ^ hex[digest[i] >> 4]);
            diff |= static_cast<unsigned>(expected[2*i+1] ^ hex[digest[i] & 15]);
        }
        return diff == 0;
    }
};

bool approvedManifest() {
    // Read only the resource in the already-loaded executable; no adjacent
    // user-supplied manifest, environment variables or paths at runtime.
    HMODULE module = GetModuleHandleW(nullptr);
    if (!module) return false;
    HRSRC res = FindResourceExW(module, MAKEINTRESOURCEW(10),
        L"LUMIERE_DUAL_ONNX_APPROVAL_V1", MAKELANGID(LANG_NEUTRAL,SUBLANG_NEUTRAL));
    if (!res || SizeofResource(module,res) != kManifestBytes) return false;
    HGLOBAL memory = LoadResource(module,res);
    const auto* bytes = memory ? static_cast<const uint8_t*>(LockResource(memory)) : nullptr;
    Hash hash;
    return bytes && hash.begin() &&
        hash.append(bytes, static_cast<ULONG>(kManifestBytes)) && hash.matches(kManifestSha);
}

bool knownRuntime() {
    // Exact documented getter values from the reviewed source's tracked
    // version.cc. Do not equate the stale short SHA with the actual 8af2
    // commit: only the approved manifest's source tree and static-library
    // hashes establish what the build wrapper verified and linked.
    const char* sha = SherpaOnnxGetGitSha1();
    const char* version = SherpaOnnxGetVersionStr();
    if (!sha || !version) return false;
    const size_t n = strnlen_s(sha,41);
    const size_t v = strnlen_s(version,65);
    return n == kRuntimeGetterSha.size() && v == kRuntimeVersion.size() &&
        kRuntimeGetterSha == std::string_view(sha,n) &&
        kRuntimeVersion == std::string_view(version,v);
}

struct CloseHandleDeleter {
    void operator()(void* h) const {
        if (h && h != INVALID_HANDLE_VALUE) CloseHandle(h);
    }
};
using Held = std::unique_ptr<void,CloseHandleDeleter>;

struct Model {
    // Retain every parent directory and every model file for the recognizer's
    // lifetime. Share read only: deny writes, renames/deletion and substitution.
    std::vector<Held> locks;
    std::string encoder, decoder, joiner, tokens, provider, language;
    const SherpaOnnxOfflineRecognizer* recognizer = nullptr;
    std::mutex inference;
    ~Model() { if (recognizer) SherpaOnnxDestroyOfflineRecognizer(recognizer); }
};

bool fileDigest(HANDLE h, const Pin& pin) {
    Hash hash;
    if (!hash.begin()) return false;
    std::array<uint8_t,65536> buffer{};
    uint64_t total = 0;
    for (;;) {
        DWORD n = 0;
        if (!ReadFile(h,buffer.data(),static_cast<DWORD>(buffer.size()),&n,nullptr))
            return false;
        if (!n) break;
        if ((total += n) > pin.bytes || !hash.append(buffer.data(),n)) return false;
    }
    return total == pin.bytes && hash.matches(pin.sha);
}

bool holdPath(Model& m, const std::wstring& path, const Pin* pin = nullptr,
              bool verifyBytes = false) {
    const bool directory = !pin;
    Held h(CreateFileW(path.c_str(),directory ? FILE_READ_ATTRIBUTES : GENERIC_READ,
        FILE_SHARE_READ,nullptr,OPEN_EXISTING,
        FILE_FLAG_OPEN_REPARSE_POINT |
            (directory ? FILE_FLAG_BACKUP_SEMANTICS : FILE_FLAG_SEQUENTIAL_SCAN),nullptr));
    BY_HANDLE_FILE_INFORMATION info{};
    if (h.get() == INVALID_HANDLE_VALUE || GetFileType(h.get()) != FILE_TYPE_DISK ||
        !GetFileInformationByHandle(h.get(),&info) ||
        bool(info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != directory ||
        (info.dwFileAttributes & (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DEVICE)))
        return false;
    if (!directory) {
        LARGE_INTEGER size{};
        if (info.nNumberOfLinks != 1 || !GetFileSizeEx(h.get(),&size) ||
            size.QuadPart != static_cast<LONGLONG>(pin->bytes) ||
            (verifyBytes && !fileDigest(h.get(),*pin))) return false;
    }
    m.locks.push_back(std::move(h));
    return true;
}

bool holdBundleRoot(Model& m) {
    // Compile-time fixed ASCII absolute root on the user's approved I drive.
    // No UNC, arbitrary path, alternate data streams, reparse points, or
    // lossy ANSI conversions for this path-based engine.
    const std::wstring root(kBundleRoot);
    if (root.size() < 4 || (root[0] != L'I' && root[0] != L'i') ||
        root[1] != L':' || root[2] != L'\\' ||
        root.find(L':',2) != std::wstring::npos ||
        root.find_first_not_of(L"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789\\: _.-()") != std::wstring::npos ||
        root.back() == L'\\' || GetDriveTypeW(root.substr(0,3).c_str()) != DRIVE_FIXED)
        return false;
    if (!holdPath(m,root.substr(0,3))) return false;
    for (size_t pos=3; pos < root.size();) {
        const auto sep = root.find(L'\\',pos);
        const auto part = root.substr(pos,sep==std::wstring::npos ? std::wstring::npos : sep-pos);
        if (part.empty() || part==L"." || part==L".." ||
            part.back()==L'.' || part.back()==L' ' ||
            !holdPath(m,root.substr(0,sep))) return false;
        if (sep==std::wstring::npos) break;
        pos=sep+1;
    }
    return true;
}

std::wstring modelFolder(bool parakeet) {
    return std::wstring(kBundleRoot) + L"\\" + std::wstring(parakeet?kParakeetDir:kCohereDir);
}

bool holdModel(Model& m, bool parakeet, bool verifyBytes) {
    const std::wstring folder = modelFolder(parakeet);
    if (!holdPath(m,folder)) return false;
    const Pin* pins = parakeet?kParakeet:kCohere;
    const size_t count = parakeet?sizeof(kParakeet)/sizeof(Pin):sizeof(kCohere)/sizeof(Pin);
    for (size_t i=0;i<count;++i)
        if (!holdPath(m,folder+L"\\"+pins[i].name,&pins[i],verifyBytes)) return false;
    return true;
}

bool admitted() { return approvedManifest() && knownRuntime(); }

std::unique_ptr<Model> openModel(int index) {
    if (index < 0 || static_cast<size_t>(index) >= kLocales.size() || !admitted())
        return {};
    const bool parakeet = index < 5;
    auto model = std::make_unique<Model>();
    if (!holdBundleRoot(*model) || !holdModel(*model,parakeet,true)) return {};
    const auto wide = modelFolder(parakeet);
    const std::string folder(wide.begin(),wide.end()); // After strict ASCII/path validation.
    model->encoder = folder + (parakeet?"\\encoder.int8.onnx":"\\cohere-encoder.int8.onnx");
    model->decoder = folder + (parakeet?"\\decoder.int8.onnx":"\\cohere-decoder.int8.onnx");
    model->tokens = folder + "\\tokens.txt";
    model->provider = parakeet?"cpu:"+folder+"\\ort.config":"cpu";
    model->language = index==5?"ja":index==6?"zh":"";
    SherpaOnnxOfflineRecognizerConfig config{};
    config.feat_config.sample_rate = 16000;
    // Match the exact isolated QA invocation. The reviewed Cohere v2 frontend
    // sets 128 dimensions internally even with generic feature_dim=80.
    // Parakeet TDT explicitly needs 128 from the model metadata.
    config.feat_config.feature_dim = parakeet?128:80;
    config.model_config.tokens = model->tokens.c_str();
    config.model_config.num_threads = kThreads;
    config.model_config.provider = model->provider.c_str();
    config.decoding_method = "greedy_search";
    if (parakeet) {
        model->joiner = folder+"\\joiner.int8.onnx";
        config.model_config.transducer.encoder = model->encoder.c_str();
        config.model_config.transducer.decoder = model->decoder.c_str();
        config.model_config.transducer.joiner = model->joiner.c_str();
        config.model_config.model_type = "nemo_transducer";
        // Parakeet's multilingual TDT does not accept a forced speech locale.
        // Locale selection chooses this model, not an asserted language ID.
    } else {
        config.model_config.cohere_transcribe.encoder = model->encoder.c_str();
        config.model_config.cohere_transcribe.decoder = model->decoder.c_str();
        config.model_config.cohere_transcribe.language = model->language.c_str();
    }
    model->recognizer = SherpaOnnxCreateOfflineRecognizer(&config);
    if (!model->recognizer) return {};
    return model;
}

bool validText(const char* text, size_t& n) {
    if (!text) return false;
    n = strnlen_s(text,kMaxText+1);
    if (!n || n > kMaxText) return false;
    bool nonspace = false;
    for (size_t i=0;i<n;++i) {
        const auto c=static_cast<unsigned char>(text[i]);
        if ((c<32 && c!='\t' && c!='\r' && c!='\n') || c==127) return false;
        if (c!=' ' && c!='\t' && c!='\r' && c!='\n') nonspace=true;
    }
    return nonspace && MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,text,
        static_cast<int>(n),nullptr,0)>0;
}
} // namespace

// Required by the reviewed linker; a cached default refusal stub lacks it.
extern "C" void lumiere_reviewed_dual_onnx_v1_link_guard(void) {}
extern "C" int lumiere_stt_dual_available(void) {
    // No inference, model byte hashing or audio here: test approval and current
    // bundle metadata only. open() rechecks all selected model bytes and holds
    // the verified handles before the caller may start microphone capture.
    try {
        Model probe;
        return admitted() && holdBundleRoot(probe) &&
            holdModel(probe,true,false) && holdModel(probe,false,false) ? 1 : 0;
    } catch (...) { return 0; }
}
extern "C" void* lumiere_stt_dual_open(const char* locale) {
    try { return openModel(localeIndex(locale)).release(); }
    catch (...) { return nullptr; }
}
extern "C" char* lumiere_stt_dual_decode(void* handle, const uint8_t* pcm, size_t size) {
    if (!handle || !pcm || size==0 || size>kMaxAudio || size%2) return nullptr;
    try {
        auto* model=static_cast<Model*>(handle);
        std::unique_lock<std::mutex> lock(model->inference,std::try_to_lock);
        if (!lock.owns_lock()) return nullptr;
        std::vector<float> samples(size/2);
        for (size_t i=0;i<samples.size();++i) {
            const unsigned bits=static_cast<unsigned>(pcm[2*i])|
                (static_cast<unsigned>(pcm[2*i+1])<<8);
            const int sample=bits<32768?static_cast<int>(bits):static_cast<int>(bits)-65536;
            samples[i]=static_cast<float>(sample)/32768.0f;
        }
        if (!lumiere_has_signal(samples.data(),samples.size())) return nullptr;
        // A fresh stream per utterance. No cross-request context, no implicit
        // alternative model or provider. These engines' output is a raw draft,
        // not an authorization or a calibrated confidence result.
        using Stream = std::unique_ptr<const SherpaOnnxOfflineStream,decltype(&SherpaOnnxDestroyOfflineStream)>;
        using Result = std::unique_ptr<const SherpaOnnxOfflineRecognizerResult,decltype(&SherpaOnnxDestroyOfflineRecognizerResult)>;
        Stream stream(SherpaOnnxCreateOfflineStream(model->recognizer),SherpaOnnxDestroyOfflineStream);
        if (!stream) return nullptr;
        SherpaOnnxAcceptWaveformOffline(stream.get(),16000,samples.data(),static_cast<int32_t>(samples.size()));
        SherpaOnnxDecodeOfflineStream(model->recognizer,stream.get());
        Result result(SherpaOnnxGetOfflineStreamResult(stream.get()),SherpaOnnxDestroyOfflineRecognizerResult);
        size_t n=0;
        if (!result || !validText(result->text,n)) return nullptr;
        auto* out=static_cast<char*>(std::malloc(n+1));
        if (!out) return nullptr;
        std::memcpy(out,result->text,n);
        out[n]='\0';
        return out;
    } catch (...) { return nullptr; }
}
extern "C" void lumiere_stt_dual_close(void* handle) {
    // Caller owns the handle and must logically cancel/fence and drain a
    // decode before closing. The underlying offline API has no cooperative
    // cancellation or guaranteed time budget; never claim it does.
    delete static_cast<Model*>(handle);
}

#else
extern "C" int lumiere_stt_dual_available(void) { return 0; }
extern "C" void* lumiere_stt_dual_open(const char*) { return nullptr; }
extern "C" char* lumiere_stt_dual_decode(void*, const uint8_t*, size_t) { return nullptr; }
extern "C" void lumiere_stt_dual_close(void*) {}
#endif
