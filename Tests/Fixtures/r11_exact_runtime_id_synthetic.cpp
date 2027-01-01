// Synthetic COM/SAFEARRAY harness for extracted production helper; no Windows access.
#include <array>
#include <cstdint>
#include <cstring>
#include <string>
#include <cassert>
#include <iostream>
#include <limits>
using LONG = int32_t;
using HRESULT = int32_t;
using VARTYPE = uint16_t;
constexpr HRESULT S_OK=0, S_FALSE=1, E_FAIL=-1;
constexpr VARTYPE VT_EMPTY=0,VT_I4=3,VT_R4=4,VT_UNKNOWN=13,VT_ARRAY=0x2000,VT_BYREF=0x4000;
constexpr int TRUE=1, UIA_RuntimeIdPropertyId=30000;
struct SAFEARRAY {
    unsigned dims=1, elemSize=sizeof(LONG);
    VARTYPE type=VT_I4;
    HRESULT typeResult=S_OK, lowerResult=S_OK, upperResult=S_OK, accessResult=S_OK, unaccessResult=S_OK;
    LONG lower=0, upper=2;
    std::array<LONG,256> data{42,-3,2147483647};
    bool nullData=false;
    unsigned accesses=0, unaccesses=0;
};
struct VARIANT { VARTYPE vt=VT_EMPTY; SAFEARRAY* parray=nullptr; HRESULT clearResult=S_OK; };
static unsigned clears=0;
void VariantInit(VARIANT* v){ *v={}; }
HRESULT VariantClear(VARIANT* v){ ++clears; const auto hr=v->clearResult; *v={}; return hr; }
unsigned SafeArrayGetDim(SAFEARRAY* a){ return a->dims; }
unsigned SafeArrayGetElemsize(SAFEARRAY* a){ return a->elemSize; }
HRESULT SafeArrayGetVartype(SAFEARRAY* a,VARTYPE* type){ *type=a->type;return a->typeResult; }
HRESULT SafeArrayGetLBound(SAFEARRAY* a,unsigned dim,LONG* lower){ assert(dim==1);*lower=a->lower;return a->lowerResult; }
HRESULT SafeArrayGetUBound(SAFEARRAY* a,unsigned dim,LONG* upper){ assert(dim==1);*upper=a->upper;return a->upperResult; }
HRESULT SafeArrayAccessData(SAFEARRAY* a,void** data){ ++a->accesses;*data=a->nullData?nullptr:a->data.data();return a->accessResult; }
HRESULT SafeArrayUnaccessData(SAFEARRAY* a){ ++a->unaccesses;return a->unaccessResult; }
struct IUIAutomationElement {
    HRESULT hr=S_OK; VARTYPE tag=VT_ARRAY|VT_I4; SAFEARRAY arr; bool nullArray=false;
    HRESULT clearResult=S_OK; unsigned calls=0;
    HRESULT GetCurrentPropertyValueEx(int id,int noDefaults,VARIANT* out) {
        assert(id==UIA_RuntimeIdPropertyId && noDefaults==TRUE); ++calls;
        *out={tag,nullArray?nullptr:&arr,clearResult};return hr;
    }
};
#include "exact_runtime_id.inc"
int main(){
    unsigned checks=0;
    auto expect = [&](bool ok){assert(ok);++checks;};
    auto run = [&](IUIAutomationElement element,std::string expected,unsigned accesses,unsigned unaccesses){
        const auto n=clears;
        expect(exactRuntimeIdString(&element)==expected);
        expect(element.calls==1 && clears==n+1);
        expect(element.arr.accesses==accesses && element.arr.unaccesses==unaccesses);
    };
    IUIAutomationElement e;
    run(e,"42,-3,2147483647",1,1);
    e={};e.arr.lower=std::numeric_limits<LONG>::max()-2;e.arr.upper=std::numeric_limits<LONG>::max();run(e,"42,-3,2147483647",1,1);
    e={};e.arr.lower=-10;e.arr.upper=-8;run(e,"42,-3,2147483647",1,1);
    e={};e.hr=S_FALSE;run(e,"",0,0);
    e={};e.hr=E_FAIL;run(e,"",0,0);
    e={};e.tag=VT_EMPTY;run(e,"",0,0);
    e={};e.tag=VT_UNKNOWN;run(e,"",0,0);
    e={};e.tag=VT_ARRAY|VT_R4;run(e,"",0,0);
    e={};e.tag=VT_ARRAY|VT_I4|VT_BYREF;run(e,"",0,0);
    e={};e.nullArray=true;run(e,"",0,0);
    e={};e.arr.dims=0;run(e,"",0,0);
    e={};e.arr.dims=2;run(e,"",0,0);
    e={};e.arr.elemSize=8;run(e,"",0,0);
    e={};e.arr.typeResult=S_FALSE;run(e,"",0,0);
    e={};e.arr.type=VT_R4;run(e,"",0,0);
    e={};e.arr.lowerResult=E_FAIL;run(e,"",0,0);
    e={};e.arr.upperResult=S_FALSE;run(e,"",0,0);
    e={};e.arr.lower=1;e.arr.upper=0;run(e,"",0,0);
    e={};e.arr.lower=std::numeric_limits<LONG>::min();e.arr.upper=std::numeric_limits<LONG>::max();run(e,"",0,0);
    e={};e.arr.upper=256;run(e,"",0,0);
    e={};e.arr.accessResult=S_FALSE;run(e,"",1,0);
    e={};e.arr.nullData=true;run(e,"",1,1);
    e={};e.arr.unaccessResult=E_FAIL;run(e,"",1,1);
    e={};e.clearResult=E_FAIL;run(e,"",1,1);
    const auto n=clears;expect(exactRuntimeIdString(nullptr).empty() && n==clears);
    std::cout << checks << " exact typed runtime-ID assertions passed (fake COM, no Windows access)\n";
}
