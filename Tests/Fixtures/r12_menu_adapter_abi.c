// Test-only C ABI peer for the production Swift wrapper. No native OS calls,
// AX tree, input, external processes or I/O. Native implementations are
// tested separately by the fake-COM C++ harness.
#include "lumiere_uia.h"
#include <stdlib.h>
#include <stdatomic.h>
static atomic_int state, reads, sends, mode, bindings;
void menu_fixture_reset(int initial, int how) { state=initial; reads=0; sends=0; bindings=0; mode=how; }
int menu_fixture_reads(void) { return reads; }
int menu_fixture_bindings(void) { return bindings; }
int menu_fixture_sends(void) { return sends; }
int lumiere_uia_menu_read(const char* item,const char* root,uintptr_t window,int32_t pid,
    const lumiere_uia_menu_identity* approved,lumiere_uia_menu_state* out) {
    ++reads;
    if(!item||!root||!approved||!out||window!=71||pid!=42) return -1;
    if(approved->kind!=0||approved->name_length!=4||approved->left!=10||approved->right!=30) abort();
    if(mode==2) return -1;
    *out=(lumiere_uia_menu_state){state,11,(mode==3 && reads>1)?8:7}; return 0;
}
int lumiere_uia_menu_set_checked(const char* item,const char* root,uintptr_t window,int32_t pid,
    const lumiere_uia_menu_identity* approved, const lumiere_uia_menu_state* before,int expanded,
    lumiere_uia_mutation_check check,lumiere_uia_mutation_check commit,void* context) {
    if(!item||!root||!approved||!before||!check||!commit||window!=71||pid!=42) abort();
    if(!check(context)) return 4;
    if(mode==7) return 0; /* bogus success without commit */
    if(before->expanded!=state||before->generation!=11||before->root_generation!=7||mode==4) return 2;
    if(!commit(context)) return 4;
    ++sends;
    if(mode==5) return 3;
    if(mode==6) return 2; /* contradictory refusal after the witnessed call */
    if(mode!=1) state=expanded;
    return 0;
}
int lumiere_uia_menu_child_read(const char* item,const lumiere_uia_menu_identity* i,const char* parent,
    const lumiere_uia_menu_identity* p,const char* root,uintptr_t w,int32_t pid,lumiere_uia_menu_child_binding* out) {
    if(!item||!i||!parent||!p||!root||!out||w!=71||pid!=42)abort();
    ++bindings; if(mode==8) return -1;
    *out=(lumiere_uia_menu_child_binding){17,11,7}; return 0;
}
int lumiere_uia_menu_child_invoke_checked(const char* item,const lumiere_uia_menu_identity* i,const char* parent,
    const lumiere_uia_menu_identity* p,const char* root,uintptr_t w,int32_t pid,const lumiere_uia_menu_child_binding* prior,
    lumiere_uia_mutation_check check,lumiere_uia_mutation_check commit,void* context) {
    if(!item||!i||!parent||!p||!root||!prior||w!=71||pid!=42)abort();
    if(prior->item_generation!=17||prior->parent_generation!=11||prior->root_generation!=7)return 2;
    if(!check(context)||mode==9||!commit(context))return 4;
    ++sends;return mode==10?3:0;
}
