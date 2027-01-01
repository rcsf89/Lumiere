/* Fake C encoder used solely to exercise the real imported Swift bridge's
   malloc/free contract. Byte pattern is NOT a PNG/JPEG and is never decoded. */
#include "lumiere_win_native.h"
#include <assert.h>
#include <stdlib.h>
#include <string.h>

static int mode, allocations, frees;
static void *live;

void fixture_set_mode(int value) {
    assert(!live);
    mode=value;
    allocations=0;
    frees=0;
}
int fixture_allocations(void) { return allocations; }
int fixture_frees(void) { return frees; }

int lumiere_win_encode_image(const uint8_t *rgba, int width, int height, int format,
                             float quality, uint8_t **out_data, size_t *out_size) {
    (void)quality;
    assert(rgba && width==1 && height==1 && (format==0 || format==1));
    assert(out_data && out_size && !live);
    *out_data=NULL;
    *out_size=0;
    if (mode==3) { *out_size=17; return 0; } /* nominal success, absent pointer */
    const size_t n = mode==5 ? 7 : 513;
    *out_data=malloc(n+19);
    assert(*out_data);
    live=*out_data;
    ++allocations;
    for (size_t i=0;i<n;++i) (*out_data)[i]=(uint8_t)((i*131)^(i>>5));
    memset(*out_data+n, 0xDE, 19); /* never part of the logical bytes */
    *out_size=mode==2 ? 0 : mode==4 ? (size_t)-1 : n;
    return mode==1 ? 2 : 0;
}
void lumiere_win_free(void *p) {
    assert(p && live==p && !frees);
    ++frees;
    live=NULL;
    free(p);
}
