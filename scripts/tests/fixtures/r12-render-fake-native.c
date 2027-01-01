// The production C declaration is imported unchanged. These functions only
// bridge the synthetic codec fixture; never ship or use in a native build.
#include "lumiere_win_native.h"
extern int32_t r12_fixture_encode(const uint8_t*, int32_t, int32_t, uint8_t**, size_t*);
extern void r12_fixture_release(void*);
int lumiere_win_encode_image(const uint8_t* rgba, int width, int height, int format, float quality,
        uint8_t** out_data, size_t* out_size) {
    (void)format; (void)quality;
    return (int)r12_fixture_encode(rgba,width,height,out_data,out_size);
}
void lumiere_win_free(void* value) { r12_fixture_release(value); }
