// WIC-based PNG/JPEG encoding. Input is always tightly packed RGBA8; the
// pixel buffer is swizzled into the exact format WIC will consume so the
// encoder never has to guess about alpha or stride.

#include "lumiere_win_native.h"
#include "com_ptr.h"
#include "wic_capture_bounds.h"

#include <windows.h>
#include <objbase.h>
#include <ocidl.h>
#include <wincodec.h>

#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <vector>

namespace {

// Balance every successful call (including S_FALSE). A caller that already
// owns a different apartment can use that apartment; do not uninitialize it.
struct WicApartment {
    const HRESULT status = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    WicApartment() = default;
    WicApartment(const WicApartment&) = delete;
    WicApartment& operator=(const WicApartment&) = delete;
    ~WicApartment() { if (SUCCEEDED(status)) CoUninitialize(); }
    bool usable() const { return SUCCEEDED(status) || status == RPC_E_CHANGED_MODE; }
};

// Copy once, while the stream (not Swift) still owns its HGLOBAL.
int exportCommittedStream(IStream* stream, uint8_t** out_data, size_t* out_size) {
    // cbSize is the exact encoded length; GlobalSize reports the padded
    // allocation, which would leak trailing zero bytes into the payload.
    STATSTG stat{};
    if (FAILED(stream->Stat(&stat, STATFLAG_NONAME))) {
        return 2;
    }

    HGLOBAL hGlobal = nullptr;
    if (FAILED(GetHGlobalFromStream(stream, &hGlobal)) || !hGlobal) {
        return 2;
    }
    const size_t byteCount = lumiere_wic::exactLength(stat.cbSize.QuadPart, GlobalSize(hGlobal));
    if (byteCount == 0) return 2;
    const void* locked = GlobalLock(hGlobal);
    if (!locked) {
        return 2;
    }
    uint8_t* copy = static_cast<uint8_t*>(std::malloc(byteCount));
    if (!copy) {
        GlobalUnlock(hGlobal);
        return 2;
    }
    std::memcpy(copy, locked, byteCount);
    GlobalUnlock(hGlobal);

    *out_data = copy;
    *out_size = byteCount;
    return 0;
}

int encodePngOrJpeg(const uint8_t* rgba, int width, int height, int format, float quality,
                    uint8_t** out_data, size_t* out_size) {
    const bool isPng = format == 0;
    const GUID pixelFormat = isPng ? GUID_WICPixelFormat32bppBGRA : GUID_WICPixelFormat24bppBGR;
    const int bytesPerPixel = isPng ? 4 : 3;
    const UINT stride = static_cast<UINT>(width) * static_cast<UINT>(bytesPerPixel);

    // Swizzle RGBA -> BGRA (PNG) or BGR (JPEG), tightly packed.
    std::vector<uint8_t> pixels(static_cast<size_t>(stride) * static_cast<size_t>(height));
    for (int y = 0; y < height; ++y) {
        const uint8_t* src = rgba + static_cast<size_t>(y) * static_cast<size_t>(width) * 4;
        uint8_t* dst = pixels.data() + static_cast<size_t>(y) * stride;
        for (int x = 0; x < width; ++x) {
            dst[x * bytesPerPixel + 0] = src[x * 4 + 2];  // B
            dst[x * bytesPerPixel + 1] = src[x * 4 + 1];  // G
            dst[x * bytesPerPixel + 2] = src[x * 4 + 0];  // R
            if (isPng) dst[x * 4 + 3] = src[x * 4 + 3];   // A
        }
    }

    ComPtr<IWICImagingFactory> factory;
    if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                                IID_IWICImagingFactory, ppv(factory))) || !factory) {
        return 2;
    }

    ComPtr<IWICBitmap> bitmap;
    if (FAILED(factory->CreateBitmapFromMemory(
            static_cast<UINT>(width), static_cast<UINT>(height), pixelFormat,
            stride, static_cast<UINT>(pixels.size()), pixels.data(), bitmap.out())) || !bitmap) {
        return 2;
    }

    ComPtr<IWICBitmapEncoder> encoder;
    const GUID containerFormat = isPng ? GUID_ContainerFormatPng : GUID_ContainerFormatJpeg;
    if (FAILED(factory->CreateEncoder(containerFormat, nullptr, encoder.out())) || !encoder) {
        return 2;
    }

    ComPtr<IStream> stream;
    if (FAILED(CreateStreamOnHGlobal(nullptr, TRUE, stream.out())) || !stream) {
        return 2;
    }

    if (FAILED(encoder->Initialize(stream.get(), WICBitmapEncoderNoCache))) {
        return 2;
    }

    if (!isPng) {
        // JPEG quality lives on the encoder's property bag; clamp to the
        // range the codec accepts.
        ComPtr<IPropertyBag2> options;
        if (SUCCEEDED(encoder->QueryInterface(IID_IPropertyBag2, ppv(options))) && options) {
            PROPBAG2 propBag{};
            propBag.pstrName = const_cast<LPOLESTR>(L"ImageQuality");
            VARIANT value;
            VariantInit(&value);
            value.vt = VT_R4;
            value.fltVal = std::clamp(quality, 0.05f, 1.0f);
            options->Write(1, &propBag, &value);
            VariantClear(&value);
        }
    }

    ComPtr<IWICBitmapFrameEncode> frame;
    if (FAILED(encoder->CreateNewFrame(frame.out(), nullptr)) || !frame) {
        return 2;
    }
    if (FAILED(frame->Initialize(nullptr)) ||
        FAILED(frame->SetSize(static_cast<UINT>(width), static_cast<UINT>(height)))) {
        return 2;
    }
    WICPixelFormatGUID frameFormat = pixelFormat;
    if (FAILED(frame->SetPixelFormat(&frameFormat))) {
        return 2;
    }
    if (FAILED(frame->WriteSource(bitmap.get(), nullptr)) ||
        FAILED(frame->Commit()) ||
        FAILED(encoder->Commit())) {
        return 2;
    }

    return exportCommittedStream(stream.get(), out_data, out_size);
}

} // namespace

extern "C" {

int lumiere_win_encode_image(
    const uint8_t* rgba,
    int width,
    int height,
    int format,
    float quality,
    uint8_t** out_data,
    size_t* out_size) {
    try {
        if (!out_data || !out_size) return 1;
        *out_data = nullptr;
        *out_size = 0;
        if (!rgba || !lumiere_wic::inputFits(width, height) || (format != 0 && format != 1)) return 1;
        const WicApartment apartment;
        if (!apartment.usable()) return 2;
        return encodePngOrJpeg(rgba, width, height, format, quality, out_data, out_size);
    } catch (...) {
        return 2;
    }
}

void lumiere_win_free(void* ptr) {
    std::free(ptr);
}

} // extern "C"
