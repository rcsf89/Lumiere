#include <cassert>
#include <array>
#include <charconv>
#include <cstring>
#include <cstdint>
#include <iostream>
#include <functional>
#include <list>
#include <mutex>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>
#include "../../Sources/CWinUIA/uia_field_privacy.h"
#include "../../Sources/CWinUIA/uia_privacy_bounds.h"
#include "../../Sources/CWinUIA/include/lumiere_uia.h"
#ifdef LUMIERE_TEST_MEDIA
#include "../../Sources/CWinUIA/uia_media_slider_receipt.h"
#endif
using DWORD=uint32_t;
using HWND=void*; using UIA_HWND=void*;
using BOOL=int; using CONTROLTYPEID=int; using HRESULT=int; using PROPERTYID=int;
using OLECHAR=char16_t; using UINT=unsigned; using BSTR=OLECHAR*;
using LONG=int32_t; using VARTYPE=uint16_t;
struct RECT { int32_t left,top,right,bottom; };
constexpr int VT_EMPTY=0,VT_I4=3,VT_R8=5,VT_BSTR=8,VT_BOOL=11,VT_ARRAY=0x2000;
struct SAFEARRAY { std::vector<LONG> values; };
struct VARIANT { int vt=VT_EMPTY; BSTR bstrVal=nullptr; long lVal=0; int boolVal=0; double dblVal=0; SAFEARRAY* parray=nullptr; };
static unsigned SafeArrayGetDim(SAFEARRAY*){return 1;}
static unsigned SafeArrayGetElemsize(SAFEARRAY*){return sizeof(LONG);}
static HRESULT SafeArrayGetVartype(SAFEARRAY*,VARTYPE* type){*type=VT_I4;return 0;}
static HRESULT SafeArrayGetLBound(SAFEARRAY*,unsigned dim,LONG* lower){assert(dim==1);*lower=0;return 0;}
static HRESULT SafeArrayGetUBound(SAFEARRAY* array,unsigned dim,LONG* upper){assert(dim==1);*upper=array->values.empty()?-1:static_cast<LONG>(array->values.size()-1);return 0;}
static HRESULT SafeArrayAccessData(SAFEARRAY* array,void** data){*data=array->values.data();return 0;}
static HRESULT SafeArrayUnaccessData(SAFEARRAY*){return 0;}
static BSTR SysAllocStringLen(const OLECHAR* text,UINT len) {
    auto* storage = new OLECHAR[size_t(len)+3];
    storage[0]=static_cast<OLECHAR>(len&0xffff);storage[1]=static_cast<OLECHAR>(len>>16);
    for(UINT i=0;i<len;++i)storage[i+2]=text?text[i]:0;
    storage[len+2]=0;return storage+2;
}
static UINT SysStringLen(BSTR value){return UINT(value[-2])|(UINT(value[-1])<<16);}
static void SysFreeString(BSTR value){if(value)delete[] (value-2);}
static void VariantInit(VARIANT* v){*v=VARIANT{};}
static HRESULT VariantClear(VARIANT* v){if(v->vt==VT_BSTR)SysFreeString(v->bstrVal);if(v->vt==(VT_ARRAY|VT_I4))delete v->parray;*v=VARIANT{};return 0;}

constexpr BOOL FALSE=0,TRUE=1;
constexpr int UIA_CheckBoxControlTypeId=1, UIA_TogglePatternId=2, GA_ROOT=3;
constexpr int UIA_ListItemControlTypeId=11, UIA_DataItemControlTypeId=12, UIA_TreeItemControlTypeId=13,
    UIA_HeaderItemControlTypeId=14, UIA_TabItemControlTypeId=15, UIA_HeaderControlTypeId=16,
    UIA_RadioButtonControlTypeId=17, UIA_SelectionItemPatternId=18;
constexpr int UIA_IsEnabledPropertyId=21, UIA_IsOffscreenPropertyId=22, UIA_IsPasswordPropertyId=23,
    UIA_EditControlTypeId=24, UIA_DocumentControlTypeId=25, UIA_ValuePatternId=26,
    UIA_ValueValuePropertyId=27, UIA_ValueIsReadOnlyPropertyId=28,
    UIA_ToggleToggleStatePropertyId=29, UIA_SelectionItemIsSelectedPropertyId=30,
    UIA_NamePropertyId=31, UIA_HelpTextPropertyId=32, UIA_IsDialogPropertyId=33,
    UIA_WindowIsModalPropertyId=34, UIA_ClassNamePropertyId=35,
    UIA_SliderControlTypeId=36, UIA_RangeValuePatternId=37, UIA_RangeValueIsReadOnlyPropertyId=38,
    UIA_RangeValueValuePropertyId=39, UIA_RangeValueMinimumPropertyId=40, UIA_RangeValueMaximumPropertyId=41,
    UIA_RangeValueSmallChangePropertyId=42, UIA_RuntimeIdPropertyId=46,
    UIA_AriaPropertiesPropertyId=50, UIA_FrameworkIdPropertyId=51,
    UIA_IsTogglePatternAvailablePropertyId=52, UIA_IsValuePatternAvailablePropertyId=53;
constexpr int UIA_MenuControlTypeId=54, UIA_MenuItemControlTypeId=55, UIA_ExpandCollapsePatternId=56,
    UIA_ExpandCollapseExpandCollapseStatePropertyId=57, UIA_IsExpandCollapsePatternAvailablePropertyId=58,
    UIA_InvokePatternId=59, UIA_IsInvokePatternAvailablePropertyId=60;
enum ExpandCollapseState {ExpandCollapseState_Collapsed, ExpandCollapseState_Expanded,
    ExpandCollapseState_PartiallyExpanded, ExpandCollapseState_LeafNode};
constexpr HRESULT S_OK=0, S_FALSE=1, UIA_E_NOTSUPPORTED=-5, E_FAIL=-1, UIA_E_ELEMENTNOTAVAILABLE=-6;
#define FAILED(x) ((x)<0)
#define SUCCEEDED(x) ((x)>=0)
#define __uuidof(x) 1
struct RefCounter { int refs=1; void AddRef(){++refs;} void Release(){assert(refs>0);--refs;} };
enum ToggleState {ToggleState_Off, ToggleState_On, ToggleState_Indeterminate};
struct IUIAutomationTogglePattern: RefCounter {
    ToggleState state=ToggleState_Off; bool readable=true, dispatchable=true, effect=true; int sends=0;
    bool defaultMissing=false, wrongType=false; HRESULT readStatus=S_OK, dispatchStatus=S_OK;
    int get_CurrentToggleState(ToggleState* v){*v=state;return readable?0:-1;}
    int Toggle(){++sends;if(effect)state=state==ToggleState_Off?ToggleState_On:ToggleState_Off;return dispatchable?dispatchStatus:E_FAIL;}
};
struct IUIAutomationExpandCollapsePattern: RefCounter {
    int state=ExpandCollapseState_Collapsed, expanded=0, collapsed=0;
    bool effect=true, wrongType=false; HRESULT readStatus=S_OK, sendStatus=S_OK;
    int Expand(){++expanded;if(effect)state=ExpandCollapseState_Expanded;return sendStatus;}
    int Collapse(){++collapsed;if(effect)state=ExpandCollapseState_Collapsed;return sendStatus;}
};
struct IUIAutomationInvokePattern: RefCounter {
    int sends=0; HRESULT status=S_OK; HRESULT Invoke(){++sends;return status;}
};
struct IUIAutomationSelectionItemPattern: RefCounter {
    bool selected=false, readable=true, effect=true, dispatchable=true;
    bool defaultMissing=false, malformedBool=false; HRESULT readStatus=S_OK, dispatchStatus=S_OK;
    int sends=0;
    int get_CurrentIsSelected(BOOL* out){*out=selected;return readable?0:E_FAIL;}
    int Select(){++sends;if(effect)selected=true;return dispatchable?dispatchStatus:E_FAIL;}
};
struct IUIAutomationValuePattern: RefCounter {
    std::u16string* stored=nullptr;
    bool effect=true, dispatchable=true;
    HRESULT dispatchStatus=S_OK;
    int sends=0;
    int SetValue(BSTR desired){
        ++sends;
        if(effect)stored->assign(desired,SysStringLen(desired));
        return dispatchable?dispatchStatus:E_FAIL;
    }
};
struct IUIAutomationRangeValuePattern: RefCounter {
    double value=60,minimum=0,maximum=300,small=5;
    bool effect=true,readOnly=false,wrongType=false;
    HRESULT valueStatus=S_OK,dispatchStatus=S_OK;
    int sends=0;
    std::function<void()> afterSet;
    HRESULT SetValue(double desired){++sends;if(effect)value=desired;if(afterSet)afterSet();return dispatchStatus;}
};
static HWND foreground=reinterpret_cast<HWND>(1);
struct IUIAutomationElement: RefCounter {
    std::string id="100,1"; int role=UIA_CheckBoxControlTypeId,pid=11;
    bool enabled=true,visible=true,isPassword=false,hasPattern=true;
    int missingProperty=0;
    HRESULT typeStatus=S_OK, hwndStatus=S_OK, togglePatternStatus=S_OK, valueStatus=S_OK;
    HWND handle=foreground;
    IUIAutomationElement* parent=nullptr;
    IUIAutomationTogglePattern toggle;
    IUIAutomationExpandCollapsePattern expansion;
    IUIAutomationInvokePattern invoke;
    bool hasExpand=false, hasInvoke=false;
    IUIAutomationSelectionItemPattern selection;
    HRESULT selectionLookup=S_OK; bool hasSelectionPattern=true;
    std::u16string text, name=u"Item", help, className, aria, framework=u"Fixture";
    bool dialog=false, modal=false;
    RECT rect{10,10,110,35}; HRESULT rectStatus=S_OK, nameStatus=S_OK, helpStatus=S_OK, runtimeStatus=S_OK;
    bool nameNull=false, helpNull=false, hasRangePattern=true;
    HRESULT rangePatternStatus=S_OK;
    IUIAutomationRangeValuePattern range;
    int nameReads=0, helpReads=0;
    std::function<void()> afterName, afterValueRead;
    bool malformedAvailability=false;
    IUIAutomationValuePattern value;
    bool hasValuePattern=true, readOnly=false, valueReadable=true, valueNull=false, valueMissing=false;
    int valueReads=0;
    IUIAutomationElement(){value.stored=&text;}
    HRESULT GetCurrentPropertyValueEx(PROPERTYID property,BOOL ignoreDefaults,VARIANT* out) {
        assert(ignoreDefaults==TRUE || property==UIA_IsDialogPropertyId || property==UIA_WindowIsModalPropertyId || property==UIA_ClassNamePropertyId || property==UIA_AriaPropertiesPropertyId);
        if(missingProperty==property)return S_OK;
        auto string=[&](const std::u16string& text){out->vt=VT_BSTR;out->bstrVal=SysAllocStringLen(text.data(),static_cast<UINT>(text.size()));return S_OK;};
        auto boolean=[&](bool known){out->vt=VT_BOOL;out->boolVal=known?-1:0;return S_OK;};
        switch(property){
            case UIA_RuntimeIdPropertyId: {
                // The fake behaves like native Win32 SAFEARRAY, not an id-string
                // shortcut, so all scoped receipts exercise the strict helper.
                std::vector<LONG> values;
                size_t start=0;
                while(start<id.size()){
                    const size_t comma=id.find(',',start), end=comma==std::string::npos?id.size():comma;
                    LONG value=0;const auto parsed=std::from_chars(id.data()+start,id.data()+end,value);
                    if(parsed.ec!=std::errc{}||parsed.ptr!=id.data()+end)return E_FAIL;
                    values.push_back(value);start=end+1;
                }
                out->vt=VT_ARRAY|VT_I4;out->parray=new SAFEARRAY{std::move(values)};return runtimeStatus;
            }
            case UIA_NamePropertyId:++nameReads;if(nameNull)out->vt=VT_BSTR;else string(name);if(afterName)afterName();return nameStatus;
            case UIA_HelpTextPropertyId:++helpReads;if(helpNull)out->vt=VT_BSTR;else string(help);return helpStatus;
            case UIA_IsDialogPropertyId:return boolean(dialog);
            case UIA_WindowIsModalPropertyId:return boolean(modal);
            case UIA_ClassNamePropertyId:return string(className);
            case UIA_AriaPropertiesPropertyId:return string(aria);
            case UIA_FrameworkIdPropertyId:return string(framework);
            case UIA_IsEnabledPropertyId:return boolean(enabled);
            case UIA_IsOffscreenPropertyId:return boolean(!visible);
            case UIA_IsPasswordPropertyId:return boolean(isPassword);
            case UIA_ValueIsReadOnlyPropertyId:return boolean(readOnly);
            case UIA_IsTogglePatternAvailablePropertyId:
                boolean(hasPattern);if(malformedAvailability)out->boolVal=1;return S_OK;
            case UIA_IsValuePatternAvailablePropertyId:
                boolean(hasValuePattern);if(malformedAvailability)out->boolVal=1;return S_OK;
            case UIA_RangeValueIsReadOnlyPropertyId:return boolean(range.readOnly);
            case UIA_RangeValueMinimumPropertyId:out->vt=VT_R8;out->dblVal=range.minimum;return S_OK;
            case UIA_RangeValueMaximumPropertyId:out->vt=VT_R8;out->dblVal=range.maximum;return S_OK;
            case UIA_RangeValueSmallChangePropertyId:out->vt=VT_R8;out->dblVal=range.small;return S_OK;
            case UIA_RangeValueValuePropertyId:out->vt=range.wrongType?VT_I4:VT_R8;out->dblVal=range.value;return range.valueStatus;
            case UIA_SelectionItemIsSelectedPropertyId:
                if(!selection.readable)return E_FAIL;
                if(selection.defaultMissing)return S_OK;
                boolean(selection.selected);
                if(selection.malformedBool)out->boolVal=1;
                return selection.readStatus;
            case UIA_IsExpandCollapsePatternAvailablePropertyId:
                boolean(hasExpand);if(malformedAvailability)out->boolVal=1;return S_OK;
            case UIA_IsInvokePatternAvailablePropertyId:
                boolean(hasInvoke);if(malformedAvailability)out->boolVal=1;return S_OK;
            case UIA_ExpandCollapseExpandCollapseStatePropertyId:
                out->vt=expansion.wrongType?VT_BOOL:VT_I4;out->lVal=expansion.state;return expansion.readStatus;
            case UIA_ToggleToggleStatePropertyId:
                if(!toggle.readable)return E_FAIL;
                if(toggle.defaultMissing)return S_OK;
                out->vt=toggle.wrongType?VT_BOOL:VT_I4;out->lVal=toggle.state;
                return toggle.readStatus;
            case UIA_ValueValuePropertyId:
                ++valueReads;
                if(!valueReadable)return E_FAIL;
                if(valueMissing)return S_OK;
                out->vt=VT_BSTR;
                if(!valueNull)out->bstrVal=SysAllocStringLen(text.data(),static_cast<UINT>(text.size()));
                if(afterValueRead)afterValueRead();
                return valueStatus;
            default:return E_FAIL;
        }
    }
    HRESULT GetCachedPropertyValueEx(PROPERTYID property,BOOL ignoreDefaults,VARIANT* out) {
        return GetCurrentPropertyValueEx(property,ignoreDefaults,out);
    }
    int get_CurrentBoundingRectangle(RECT* out){*out=rect;return rectStatus;}
    int get_CurrentControlType(CONTROLTYPEID* out){*out=role;return typeStatus;}
    int get_CurrentProcessId(int* out){*out=pid;return 0;}
    int get_CurrentIsEnabled(BOOL* out){*out=enabled;return 0;}
    int get_CurrentIsOffscreen(BOOL* out){*out=!visible;return 0;}
    int get_CurrentIsPassword(BOOL* out){*out=isPassword;return 0;}
    int get_CurrentNativeWindowHandle(UIA_HWND* out){*out=handle;return hwndStatus;}
    int GetCurrentPatternAs(int pattern,int,void** out){
        if(pattern==UIA_ExpandCollapsePatternId){
            if(!hasExpand)return UIA_E_NOTSUPPORTED;
            expansion.AddRef();*out=&expansion;return S_OK;
        }
        if(pattern==UIA_InvokePatternId){
            if(!hasInvoke)return UIA_E_NOTSUPPORTED;
            invoke.AddRef();*out=&invoke;return S_OK;
        }
        if(pattern==UIA_RangeValuePatternId){
            if(!hasRangePattern)return UIA_E_NOTSUPPORTED;
            range.AddRef();*out=&range;return rangePatternStatus;
        }
        if(pattern==UIA_ValuePatternId){
            if(!hasValuePattern)return UIA_E_NOTSUPPORTED;
            value.AddRef();*out=&value;return S_OK;
        }
        if(pattern==UIA_SelectionItemPatternId){
            if(!hasSelectionPattern)return selectionLookup;
            selection.AddRef();*out=&selection;return selectionLookup;
        }
        if(!hasPattern)return -1;
        toggle.AddRef();*out=&toggle;return togglePatternStatus;
    }
};
struct IUIAutomationTreeWalker: RefCounter {
    int GetParentElement(IUIAutomationElement* from,IUIAutomationElement** out){
        *out=from->parent;if(*out)(*out)->AddRef();return 0;
    }
};
struct IUIAutomation { IUIAutomationTreeWalker walker;
    HRESULT CompareElements(IUIAutomationElement* a,IUIAutomationElement* b,BOOL* same){
        *same=a && b && a==b ? TRUE:FALSE;return S_OK;
    }
    int get_ControlViewWalker(IUIAutomationTreeWalker** out){walker.AddRef();*out=&walker;return 0;}
};
static IUIAutomation fakeUia;
static IUIAutomation* sharedUIA(){return &fakeUia;}
static HWND GetForegroundWindow(){return foreground;}
static bool IsIconic(HWND){return false;}
static bool IsWindowVisible(HWND h){return h!=nullptr;}
static DWORD GetWindowThreadProcessId(HWND h,DWORD* p){*p=11;return h?1:0;}
static HWND GetAncestor(HWND h,int){return h;}
static void ensureThreadCOM(){}
#include "production.inc"
#ifdef LUMIERE_TEST_MENU
#include "r12_menu_synthetic_cases.inc"
#endif
int main(){
#ifdef LUMIERE_TEST_MENU
    runMenuCases();
#endif
    size_t checks=0;
    auto expect=[&](bool condition){assert(condition);++checks;};
    IUIAutomationElement target;
    auto win=reinterpret_cast<uintptr_t>(foreground);
    uint64_t gen=0;
    auto state=[&](){return lumiere_uia_checkbox_state("100,1",win,11,&gen);};
    bool allowed=true;
    auto check=[](void* context){return int(*static_cast<bool*>(context));};
    auto toggle=[&](int before,uint64_t generation){return lumiere_uia_checkbox_toggle_checked("100,1",win,11,before,generation,check,&allowed);};

    expect(state()==-1 && gen==0); // never walk on cache miss
    elementHandleCache().put(target.id,&target);
    expect(state()==0 && gen!=0);
    uint64_t original=gen;
    for(int k=0;k<8;++k){
        target.role=k==0?99:UIA_CheckBoxControlTypeId;target.pid=k==1?12:11;
        target.enabled=k!=2;target.visible=k!=3;target.isPassword=k==4;
        target.hasPattern=k!=5;target.handle=k==6?reinterpret_cast<HWND>(2):foreground;
        target.id=k==7?"100,2":"100,1";
        expect(state()==-1 && gen==0);
        expect(toggle(0,original)==2 && target.toggle.sends==0);
    }
    target.id="100,1";
    expect(state()==0 && gen==original);
    target.toggle.defaultMissing=true;expect(state()==-1 && toggle(0,original)==2);
    target.toggle.defaultMissing=false;target.toggle.wrongType=true;expect(state()==-1 && toggle(0,original)==2);
    target.toggle.wrongType=false;target.toggle.readStatus=S_FALSE;expect(state()==-1 && toggle(0,original)==2);
    target.toggle.readStatus=S_OK;target.togglePatternStatus=S_FALSE;expect(state()==-1 && toggle(0,original)==2);
    target.togglePatternStatus=S_OK;target.typeStatus=S_FALSE;expect(state()==-1 && toggle(0,original)==2);
    target.typeStatus=S_OK;target.hwndStatus=S_FALSE;expect(state()==-1 && toggle(0,original)==2 && target.toggle.sends==0);
    target.hwndStatus=S_OK;
    target.runtimeStatus=S_FALSE;expect(state()==-1 && gen==0 && toggle(0,original)==2);
    target.runtimeStatus=S_OK;
    for(int property:{UIA_IsEnabledPropertyId,UIA_IsOffscreenPropertyId,UIA_IsPasswordPropertyId,UIA_RuntimeIdPropertyId}){
        target.missingProperty=property;
        expect(state()==-1 && gen==0 && toggle(0,original)==2);
    }
    target.missingProperty=0;
    target.toggle.readable=false;
    expect(state()==-1 && toggle(0,original)==2);
    target.toggle.readable=true;target.toggle.state=ToggleState_Indeterminate;
    expect(state()==-1 && toggle(0,original)==2);
    target.toggle.state=ToggleState_Off;
    expect(toggle(1,original)==2);
    allowed=false;expect(toggle(0,original)==4 && target.toggle.sends==0);
    allowed=true;expect(toggle(0,original)==0 && target.toggle.sends==1);
    expect(state()==1 && gen==original);
    expect(toggle(0,original)==2 && target.toggle.sends==1);
    target.toggle.effect=false; target.toggle.dispatchable=false;
    expect(toggle(1,original)==3 && target.toggle.sends==2);
    expect(state()==1);
    target.toggle.dispatchStatus=S_FALSE;target.toggle.dispatchable=true;target.toggle.effect=true;
    expect(toggle(1,original)==3 && state()==0 && target.toggle.sends==3);
    // Retired handle even with an identical runtime ID/state must not receive the old toggle.
    elementHandleCache().remove(target.id);
    expect(state()==-1);
    IUIAutomationElement replacement;replacement.toggle.state=ToggleState_On;
    elementHandleCache().put(replacement.id,&replacement);
    expect(state()==1 && gen!=0 && gen!=original);
    expect(toggle(1,original)==2 && replacement.toggle.sends==0);
    elementHandleCache().remove(replacement.id);
    expect(target.refs==1 && replacement.refs==1);
    std::cout<<checks<<" native checkbox assertions passed against fake COM; no Windows access.\n";
    checks=0;
    IUIAutomationElement logicalCheck;logicalCheck.id="100,8";logicalCheck.name=u"Choice";logicalCheck.text=u"Never read checkbox Value";
    lumiere_uia_checkbox_identity checkboxProofIdentity{};
    const auto countedIdentity=[](const std::u16string& s){return reinterpret_cast<const uint16_t*>(s.data());};
    auto boxProof=[&](uint64_t token,int wasOn,const std::u16string& name=u"Choice",const std::u16string& help=u"",bool compareHelp=false){
        return lumiere_uia_checkbox_confirm_toggled("100,8",win,11,wasOn,token,countedIdentity(name),name.size(),compareHelp?1:0,
            countedIdentity(help),help.size(),&checkboxProofIdentity);
    };
    expect(boxProof(1,0)==-1 && logicalCheck.nameReads==0);
    elementHandleCache().put(logicalCheck.id,&logicalCheck);
    expect(lumiere_uia_checkbox_state("100,8",win,11,&gen)==0 && gen!=0);
    const auto checkGeneration=gen;
    expect(boxProof(checkGeneration,0)==-1 && logicalCheck.toggle.sends==0);
    expect(lumiere_uia_checkbox_toggle_checked("100,8",win,11,0,checkGeneration,check,&allowed)==0);
    expect(boxProof(checkGeneration,0)==0 && checkboxProofIdentity.right==110 && logicalCheck.toggle.sends==1);
    // M's plain state check incorrectly credits this changed logical target.
    logicalCheck.name=u"Different checkbox";
    expect(lumiere_uia_checkbox_state("100,8",win,11,&gen)==1 && gen==checkGeneration);
    expect(boxProof(checkGeneration,0)==-1 && logicalCheck.toggle.sends==1 && checkboxProofIdentity.right==0);
    logicalCheck.name=u"Choice";expect(boxProof(checkGeneration,1)==-1);
    expect(boxProof(checkGeneration+1,0)==-1);
    logicalCheck.toggle.defaultMissing=true;expect(boxProof(checkGeneration,0)==-1);logicalCheck.toggle.defaultMissing=false;
    logicalCheck.toggle.wrongType=true;expect(boxProof(checkGeneration,0)==-1);logicalCheck.toggle.wrongType=false;
    logicalCheck.toggle.state=ToggleState_Indeterminate;expect(boxProof(checkGeneration,0)==-1);logicalCheck.toggle.state=ToggleState_On;
    logicalCheck.name=u"";logicalCheck.help=u"Description A";
    expect(boxProof(checkGeneration,0,u"",u"Description A",true)==0);
    logicalCheck.help=u"Description B";expect(boxProof(checkGeneration,0,u"",u"Description A",true)==-1);
    expect(boxProof(checkGeneration,0,u"",u"",true)==-1);
    logicalCheck.name=u"Choice";logicalCheck.rect={10,10,0,0};expect(boxProof(checkGeneration,0)==-1);logicalCheck.rect={10,10,110,35};
    logicalCheck.dialog=true;expect(boxProof(checkGeneration,0)==0 && checkboxProofIdentity.subrole==2);logicalCheck.dialog=false;
    logicalCheck.isPassword=true;expect(boxProof(checkGeneration,0)==-1);logicalCheck.isPassword=false;
    logicalCheck.afterName=[&]{logicalCheck.toggle.state=ToggleState_Off;};expect(boxProof(checkGeneration,0)==-1);logicalCheck.afterName={};logicalCheck.toggle.state=ToggleState_On;
    logicalCheck.afterName=[&]{logicalCheck.handle=reinterpret_cast<HWND>(2);};expect(boxProof(checkGeneration,0)==-1);logicalCheck.afterName={};logicalCheck.handle=foreground;
    expect(lumiere_uia_checkbox_toggle_checked("100,8",win,11,1,checkGeneration,check,&allowed)==0);
    expect(boxProof(checkGeneration,1)==0 && logicalCheck.toggle.sends==2 && logicalCheck.valueReads==0);
    elementHandleCache().remove(logicalCheck.id);
    IUIAutomationElement replacementCheck;replacementCheck.id=logicalCheck.id;replacementCheck.name=u"Choice";
    elementHandleCache().put(replacementCheck.id,&replacementCheck);
    expect(boxProof(checkGeneration,1)==-1 && replacementCheck.nameReads==0 && replacementCheck.toggle.sends==0);
    elementHandleCache().remove(replacementCheck.id);
    expect(logicalCheck.refs==1 && replacementCheck.refs==1);
    std::cout<<checks<<" native checkbox post-effect identity assertions passed; fake COM only.\n";
    checks=0;
    IUIAutomationElement item; item.id="100,3"; item.role=UIA_ListItemControlTypeId;
    int32_t type=0;
    auto readSelection=[&](int kind=0){return lumiere_uia_selection_state("100,3",win,11,kind,&gen,&type);};
    auto select=[&](uint64_t token,int32_t expected,int kind=0){
        return lumiere_uia_selection_select_checked("100,3",win,11,kind,token,expected,check,&allowed);
    };
    expect(readSelection()==-1 && gen==0 && type==0);
    elementHandleCache().put(item.id,&item);
    expect(readSelection()==0 && gen!=0 && type==UIA_ListItemControlTypeId);
    original=gen;
    item.selection.defaultMissing=true;expect(readSelection()==-1 && select(original,item.role)==2);
    item.selection.defaultMissing=false;item.selection.malformedBool=true;expect(readSelection()==-1 && select(original,item.role)==2);
    item.selection.malformedBool=false;item.selection.readStatus=S_FALSE;expect(readSelection()==-1 && select(original,item.role)==2);
    item.selection.readStatus=S_OK;item.typeStatus=S_FALSE;expect(readSelection()==-1 && select(original,item.role)==2);
    item.typeStatus=S_OK;item.hwndStatus=S_FALSE;expect(readSelection()==-1 && select(original,item.role)==2 && item.selection.sends==0);
    item.hwndStatus=S_OK;
    for(int kind:{1,2,3,99}) expect(readSelection(kind)==-1 && gen==0 && select(original,item.role,kind)==2);
    item.hasSelectionPattern=false;item.selectionLookup=UIA_E_NOTSUPPORTED;
    expect(readSelection()==-2 && gen==0 && select(original,item.role)==2);
    item.selectionLookup=E_FAIL;expect(readSelection()==-1 && gen==0 && item.selection.sends==0);
    item.hasSelectionPattern=true;item.selectionLookup=S_OK;item.selection.readable=false;
    expect(readSelection()==-1 && select(original,item.role)==2);
    item.selection.readable=true;
    for(int property:{UIA_IsEnabledPropertyId,UIA_IsOffscreenPropertyId,UIA_IsPasswordPropertyId}){
        item.missingProperty=property;
        expect(readSelection()==-1 && gen==0 && select(original,item.role)==2);
    }
    item.missingProperty=0;item.handle=reinterpret_cast<HWND>(2);
    expect(readSelection()==-1 && select(original,item.role)==2);
    item.handle=foreground;
    auto oldForeground=foreground; foreground=reinterpret_cast<HWND>(2);
    expect(readSelection()==-1 && select(original,item.role)==2);
    foreground=oldForeground;
    item.selection.selected=true;
    expect(readSelection()==1 && select(original,item.role)==2 && item.selection.sends==0);
    item.selection.selected=false;allowed=false;
    expect(select(original,item.role)==4 && item.selection.sends==0);
    allowed=true;
    expect(select(original,UIA_TreeItemControlTypeId)==2 && item.selection.sends==0);
    expect(select(original,item.role)==0 && item.selection.sends==1);
    expect(readSelection()==1 && gen==original);
    expect(select(original,item.role)==2 && item.selection.sends==1);
    item.selection.selected=false;item.selection.effect=false;item.selection.dispatchable=true;
    expect(select(original,item.role)==0 && readSelection()==0); // acceptance without effect
    item.selection.dispatchable=false;
    expect(select(original,item.role)==3 && item.selection.sends==3);
    item.selection.dispatchable=true;item.selection.effect=true;item.selection.dispatchStatus=S_FALSE;
    expect(select(original,item.role)==3 && readSelection()==1 && item.selection.sends==4);
    elementHandleCache().remove(item.id);
    IUIAutomationElement next;next.id=item.id;next.role=item.role;
    elementHandleCache().put(next.id,&next);
    expect(readSelection()==0 && gen!=original && select(original,item.role)==2 && next.selection.sends==0);
    elementHandleCache().remove(next.id);
    expect(item.refs==1 && next.refs==1);
    std::cout<<checks<<" native selection assertions passed against fake COM; no Windows access.\n";
    checks=0;
    IUIAutomationElement chosen;chosen.id="100,4";chosen.role=UIA_HeaderControlTypeId;
    chosen.selection.selected=true;chosen.name=u"";chosen.help=u"";chosen.text=u"A";chosen.hasPattern=false;
    const auto counted=[](const std::u16string& s){return reinterpret_cast<const uint16_t*>(s.data());};
    lumiere_uia_selected_identity receipt{};
    auto selectedProof=[&](uint64_t token, int type, int kind, const std::u16string& name, const std::u16string& help,
                           const std::u16string& value, bool compareHelp=true, bool compareValue=true){
        return lumiere_uia_selection_confirm_selected("100,4",win,11,kind,token,type,counted(name),name.size(),
                compareHelp?1:0,counted(help),help.size(),compareValue?1:0,counted(value),value.size(),&receipt);
    };
    auto cellProof=[&](uint64_t token, const std::u16string& value=u"A"){
        return selectedProof(token,UIA_HeaderControlTypeId,2,u"",u"",value);
    };
    expect(cellProof(1)==-1 && chosen.nameReads==0 && chosen.valueReads==0);
    elementHandleCache().put(chosen.id,&chosen);
    expect(lumiere_uia_selection_state("100,4",win,11,2,&gen,&type)==1 && gen!=0);
    const auto chosenGeneration=gen;
    expect(cellProof(chosenGeneration)==0 && receipt.raw_role==1 && receipt.subrole==0 && receipt.right==110);
    expect(chosen.selection.sends==0 && chosen.nameReads==1 && chosen.valueReads==1);
    // K accepted this exact case even though the generic projected identity
    // changes from ToggleState 0 to 1 while the Value property stays "0".
    chosen.text=u"0";chosen.hasPattern=true;chosen.toggle.state=ToggleState_On;
    int projectionReads=chosen.valueReads;
    expect(cellProof(chosenGeneration,u"0")==-1 && chosen.valueReads==projectionReads && chosen.selection.sends==0);
    chosen.hasPattern=false;
    expect(cellProof(chosenGeneration,u"0")==0); // genuine Value-only projection
    projectionReads=chosen.valueReads;chosen.hasValuePattern=false;
    expect(cellProof(chosenGeneration,u"0")==-1 && chosen.valueReads==projectionReads);
    chosen.hasValuePattern=true;chosen.malformedAvailability=true;
    expect(cellProof(chosenGeneration,u"0")==-1 && chosen.valueReads==projectionReads);
    chosen.malformedAvailability=false;
    for (int property:{UIA_IsTogglePatternAvailablePropertyId,UIA_IsValuePatternAvailablePropertyId}) {
        chosen.missingProperty=property;
        expect(cellProof(chosenGeneration,u"0")==-1 && chosen.valueReads==projectionReads);
    }
    chosen.missingProperty=0;chosen.afterValueRead=[&]{chosen.hasPattern=true;};
    expect(cellProof(chosenGeneration,u"0")==-1 && chosen.valueReads==projectionReads+1);
    chosen.afterValueRead={};chosen.hasPattern=false;chosen.toggle.state=ToggleState_Off;chosen.text=u"A";
    chosen.text=u"B";expect(cellProof(chosenGeneration)==-1 && chosen.selection.sends==0 && receipt.right==0);
    expect(cellProof(chosenGeneration,u"B")==0);
    chosen.text=u"A";
    expect(cellProof(chosenGeneration+1)==-1);
    expect(selectedProof(chosenGeneration,UIA_RadioButtonControlTypeId,2,u"",u"",u"A")==-1);
    const int readsBefore=chosen.valueReads;
    chosen.selection.selected=false;expect(cellProof(chosenGeneration)==-1 && chosen.valueReads==readsBefore);
    chosen.selection.selected=true;chosen.selection.malformedBool=true;expect(cellProof(chosenGeneration)==-1);
    chosen.selection.malformedBool=false;chosen.missingProperty=UIA_IsPasswordPropertyId;
    expect(cellProof(chosenGeneration)==-1 && chosen.valueReads==readsBefore);
    chosen.missingProperty=0;chosen.isPassword=true;expect(cellProof(chosenGeneration)==-1 && chosen.valueReads==readsBefore);
    chosen.isPassword=false;chosen.afterName=[&]{chosen.selection.selected=false;};
    expect(cellProof(chosenGeneration)==-1);
    chosen.afterName={};chosen.selection.selected=true;
    chosen.nameStatus=S_FALSE;expect(cellProof(chosenGeneration)==-1);chosen.nameStatus=S_OK;
    chosen.valueMissing=true;expect(cellProof(chosenGeneration)==-1);chosen.valueMissing=false;
    chosen.text=std::u16string{u'A',0,u'B'};expect(cellProof(chosenGeneration)==-1);
    expect(cellProof(chosenGeneration,chosen.text)==-1);
    chosen.text=u"\U0001F600";expect(cellProof(chosenGeneration,chosen.text)==0);
    chosen.text=std::u16string(497,u'a');expect(cellProof(chosenGeneration,chosen.text)==-1);
    chosen.text=std::u16string{char16_t(0xd800)};expect(cellProof(chosenGeneration,chosen.text)==-1);
    chosen.text=u"A";
    chosen.rectStatus=S_FALSE;expect(cellProof(chosenGeneration)==-1);chosen.rectStatus=S_OK;
    chosen.rect={10,10,0,0};expect(cellProof(chosenGeneration)==-1);chosen.rect={10,10,110,35};
    chosen.dialog=true;expect(cellProof(chosenGeneration)==0 && receipt.subrole==2);chosen.dialog=false;
    chosen.className=u"#32770";expect(cellProof(chosenGeneration)==0 && receipt.subrole==2);chosen.className=u"";
    chosen.name=u"Named";chosen.hasPattern=true;chosen.hasValuePattern=false;
    const int namedReads=chosen.valueReads, helpReads=chosen.helpReads;
    expect(selectedProof(chosenGeneration,chosen.role,2,u"Named",u"",u"",false,false)==0);
    expect(chosen.valueReads==namedReads && chosen.helpReads==helpReads);
    chosen.name=u"Other";expect(selectedProof(chosenGeneration,chosen.role,2,u"Named",u"",u"",false,false)==-1);
    chosen.name=u"";chosen.hasPattern=false;chosen.hasValuePattern=true;
    chosen.afterName=[&]{chosen.handle=reinterpret_cast<HWND>(2);};
    expect(cellProof(chosenGeneration)==-1);chosen.handle=foreground;
    chosen.afterName=[&]{elementHandleCache().remove(chosen.id);};
    expect(cellProof(chosenGeneration)==-1 && chosen.selection.sends==0);
    chosen.afterName={};
    IUIAutomationElement replacementChosen;replacementChosen.id=chosen.id;replacementChosen.role=chosen.role;
    replacementChosen.selection.selected=true;replacementChosen.name=u"";replacementChosen.text=u"A";replacementChosen.hasPattern=false;
    elementHandleCache().put(replacementChosen.id,&replacementChosen);
    expect(cellProof(chosenGeneration)==-1 && replacementChosen.nameReads==0);
    expect(lumiere_uia_selection_state("100,4",win,11,2,&gen,&type)==1 && gen!=chosenGeneration);
    expect(cellProof(gen)==0 && replacementChosen.selection.sends==0);
    elementHandleCache().remove(replacementChosen.id);
    expect(chosen.refs==1 && replacementChosen.refs==1);
    std::cout<<checks<<" native already-selected retained identity assertions passed; fake COM only.\n";
    checks=0;
    IUIAutomationElement field;field.id="100,5";field.role=UIA_EditControlTypeId;
    field.text=u"existing suffix";
    auto units=[](const std::u16string& text){return reinterpret_cast<const uint16_t*>(text.data());};
    auto compare=[&](const std::u16string& expected,int kind=0){
        return lumiere_uia_whole_value_compare("100,5",win,11,kind,units(expected),expected.size(),&gen,&type);
    };
    auto write=[&](const std::u16string& before,const std::u16string& desired,uint64_t token,int32_t expected,int kind=0){
        return lumiere_uia_whole_value_set_checked("100,5",win,11,kind,units(before),before.size(),
                                                  units(desired),desired.size(),token,expected,check,&allowed);
    };
    const std::u16string old=u"existing suffix", desired=u"new \U0001F600";
    expect(compare(old)==-1 && field.valueReads==0);
    elementHandleCache().put(field.id,&field);
    expect(compare(old)==1 && gen!=0 && type==field.role); original=gen;
    expect(compare(u"existing")==0 && gen==original);
    expect(write(u"existing",desired,original,field.role)==2 && field.value.sends==0 && field.text==old);
    expect(write(old,old,original,field.role)==2 && field.value.sends==0);
    field.readOnly=true;
    int count=field.valueReads;expect(compare(old)==-1 && field.valueReads==count && write(old,desired,original,field.role)==2);
    field.readOnly=false;
    for(int property:{UIA_IsEnabledPropertyId,UIA_IsOffscreenPropertyId,UIA_IsPasswordPropertyId,UIA_ValueIsReadOnlyPropertyId}){
        field.missingProperty=property;
        count=field.valueReads;expect(compare(old)==-1 && field.valueReads==count && write(old,desired,original,field.role)==2);
    }
    field.missingProperty=0;field.isPassword=true;
    count=field.valueReads;expect(compare(old)==-1 && field.valueReads==count);
    field.isPassword=false;
    field.valueMissing=true;expect(compare(u"")==-1);
    field.valueMissing=false;field.valueNull=true;expect(compare(u"")==-1);
    field.valueNull=false;field.valueStatus=S_FALSE;expect(compare(old)==-1 && write(old,desired,original,field.role)==2);
    field.valueStatus=S_OK;field.valueReadable=false;expect(compare(old)==-1);
    field.valueReadable=true;field.hasValuePattern=false;expect(compare(old)==-1);
    field.hasValuePattern=true;
    field.text=u"***";expect(compare(u"***")==-1);
    field.text.clear();expect(compare(u"")==1);
    field.text=std::u16string({u'A',0,u'B'});
    expect(compare(field.text)==1 && compare(u"A")==0);
    field.text=u"\u00e9";expect(compare(u"e\u0301")==0);
    field.text=old;
    allowed=false;expect(write(old,desired,original,field.role)==4 && field.value.sends==0);
    allowed=true;
    expect(write(old,std::u16string({u'A',0,u'B'}),original,field.role)==2);
    expect(write(old,std::u16string(65537,u'x'),original,field.role)==2);
    field.text=u"changed";expect(write(old,desired,original,field.role)==2 && field.value.sends==0);
    field.text=old;expect(write(old,desired,original,field.role)==0 && field.value.sends==1);
    expect(compare(desired)==1 && gen==original && type==UIA_EditControlTypeId);
    // One SetValue was accepted on the retained field, then a different
    // logical field appears on that same runtime ID with equal desired text.
    // The existing post-value read alone would report a false verified effect.
    const std::u16string priorName=field.name;field.name=u"Different field";
    expect(compare(desired)==1 && gen==original && type==UIA_EditControlTypeId);
    lumiere_uia_whole_identity effectIdentity{};
    auto postWholeProof=[&](){return lumiere_uia_whole_value_confirm_equal("100,5",win,11,0,original,UIA_EditControlTypeId,
        units(priorName),priorName.size(),0,nullptr,0,units(desired),desired.size(),&effectIdentity);};
    expect(postWholeProof()==-1 && field.value.sends==1);
    field.name=priorName;
    expect(postWholeProof()==0 && field.value.sends==1 && effectIdentity.raw_role==0);

    // Successful COM acknowledgement without application must fail the separate equality check.
    field.value.effect=false;expect(write(desired,u"next",original,field.role)==0 && compare(u"next")==0);
    field.value.dispatchable=false;expect(write(desired,u"next",original,field.role)==3);
    field.value.dispatchable=true;field.value.effect=true;field.value.dispatchStatus=S_FALSE;
    expect(write(desired,u"next",original,field.role)==3 && compare(u"next")==1);
    field.value.dispatchStatus=S_OK;field.text=desired;
    field.handle=reinterpret_cast<HWND>(2);expect(compare(desired)==-1 && write(desired,u"",original,field.role)==2);
    field.handle=foreground;expect(write(desired,u"",original,field.role)==0 && compare(u"")==1);
    elementHandleCache().remove(field.id);
    IUIAutomationElement replacementField;replacementField.id=field.id;replacementField.role=field.role;
    elementHandleCache().put(replacementField.id,&replacementField);
    expect(compare(u"")==1 && gen!=original && write(u"",desired,original,field.role)==2 && replacementField.value.sends==0);
    elementHandleCache().remove(replacementField.id);
    expect(field.refs==1 && replacementField.refs==1);
    std::cout<<checks<<" native whole-value assertions passed against fake COM; no Windows access.\n";
    checks=0;
    IUIAutomationElement equal;equal.id="100,6";equal.role=UIA_EditControlTypeId;equal.name=u"Field A";equal.text=u"same";
    lumiere_uia_whole_identity wholeIdentity{};
    auto equalProof=[&](uint64_t token,int type,int kind,const std::u16string& name=u"Field A",const std::u16string& help=u"",const std::u16string& value=u"same",bool compareHelp=false){
        return lumiere_uia_whole_value_confirm_equal("100,6",win,11,kind,token,type,units(name),name.size(),compareHelp?1:0,
            units(help),help.size(),units(value),value.size(),&wholeIdentity);
    };
    expect(equalProof(1,equal.role,0)==-1 && equal.nameReads==0 && equal.valueReads==0);
    elementHandleCache().put(equal.id,&equal);
    const std::u16string same=u"same";
    expect(lumiere_uia_whole_value_compare("100,6",win,11,0,units(same),same.size(),&gen,&type)==1);
    const auto equalGeneration=gen;
    expect(equalProof(equalGeneration,equal.role,0)==0 && wholeIdentity.raw_role==0 && wholeIdentity.right==110);
    expect(equal.value.sends==0 && equal.helpReads==0);
    int equalReads=equal.valueReads;
    equal.name=u"Field B";expect(equalProof(equalGeneration,equal.role,0)==-1 && equal.valueReads==equalReads && wholeIdentity.right==0);
    equal.name=u"Field A";equal.text=u"different";expect(equalProof(equalGeneration,equal.role,0)==-1);equal.text=same;
    expect(equalProof(equalGeneration+1,equal.role,0)==-1);
    equal.aria=u"multiline=true";expect(equalProof(equalGeneration,equal.role,0)==-1);
    expect(equalProof(equalGeneration,equal.role,1)==0 && wholeIdentity.raw_role==1);equal.aria.clear();
    equal.missingProperty=UIA_AriaPropertiesPropertyId;expect(equalProof(equalGeneration,equal.role,0)==-1);equal.missingProperty=0;
    equal.role=UIA_DocumentControlTypeId;equal.framework=u"Chrome";
    expect(equalProof(equalGeneration,equal.role,1)==-1);
    equal.framework=u"";expect(equalProof(equalGeneration,equal.role,1)==-1);
    equal.framework=u"Fixture";expect(equalProof(equalGeneration,equal.role,1)==0 && wholeIdentity.raw_role==1);
    equal.role=UIA_EditControlTypeId;
    equal.readOnly=true;equalReads=equal.valueReads;expect(equalProof(equalGeneration,equal.role,0)==-1 && equal.valueReads==equalReads);
    equal.readOnly=false;equal.isPassword=true;expect(equalProof(equalGeneration,equal.role,0)==-1 && equal.valueReads==equalReads);
    equal.isPassword=false;equal.valueStatus=S_FALSE;expect(equalProof(equalGeneration,equal.role,0)==-1);equal.valueStatus=S_OK;
    equal.name=u"";equal.help=u"Description A";
    expect(equalProof(equalGeneration,equal.role,0,u"",u"Description A",same,true)==0);
    equal.help=u"Description B";expect(equalProof(equalGeneration,equal.role,0,u"",u"Description A",same,true)==-1);
    equal.help.clear();expect(equalProof(equalGeneration,equal.role,0,u"",u"",same,true)==-1);
    equal.name=u"Field A";equal.rectStatus=S_FALSE;expect(equalProof(equalGeneration,equal.role,0)==-1);equal.rectStatus=S_OK;
    equal.rect={10,10,0,0};expect(equalProof(equalGeneration,equal.role,0)==-1);equal.rect={10,10,110,35};
    equal.modal=true;expect(equalProof(equalGeneration,equal.role,0)==0 && wholeIdentity.subrole==2);equal.modal=false;
    expect(equalProof(equalGeneration,equal.role,0,std::u16string{u'A',0,u'B'})==-1);
    equal.text=u"***";expect(equalProof(equalGeneration,equal.role,0,u"Field A",u"",u"***")==-1);equal.text=same;
    equal.afterName=[&]{equal.handle=reinterpret_cast<HWND>(2);};expect(equalProof(equalGeneration,equal.role,0)==-1);equal.handle=foreground;
    equal.afterName=[&]{elementHandleCache().remove(equal.id);};expect(equalProof(equalGeneration,equal.role,0)==-1);equal.afterName={};
    IUIAutomationElement replacementEqual;replacementEqual.id=equal.id;replacementEqual.role=equal.role;replacementEqual.name=equal.name;replacementEqual.text=same;
    elementHandleCache().put(replacementEqual.id,&replacementEqual);
    expect(equalProof(equalGeneration,equal.role,0)==-1 && replacementEqual.nameReads==0);
    expect(lumiere_uia_whole_value_compare("100,6",win,11,0,units(same),same.size(),&gen,&type)==1 && gen!=equalGeneration);
    expect(equalProof(gen,replacementEqual.role,0)==0 && replacementEqual.value.sends==0);
    elementHandleCache().remove(replacementEqual.id);
    expect(equal.refs==1 && replacementEqual.refs==1 && equal.value.sends==0);
    std::cout<<checks<<" native whole-value already-satisfied identity assertions passed; fake COM only.\n";
#ifdef LUMIERE_TEST_MEDIA
    checks=0;
    IUIAutomationElement slider;slider.id="100,7";slider.role=UIA_SliderControlTypeId;slider.name=u"Seek";
    lumiere_uia_media_slider_reading before{};
    auto withIdentity=[&](const std::u16string& name,const std::u16string& help,int compareHelp,auto operation){
        const lumiere_uia_media_slider_identity identity{units(name),name.size(),compareHelp,units(help),help.size()};
        return operation(&identity);
    };
    auto readMedia=[&](const std::u16string& name=u"Seek",const std::u16string& help=u"",int compareHelp=0){
        return withIdentity(name,help,compareHelp,[&](const auto* identity){
            return lumiere_uia_media_slider_read("100,7",win,11,identity,&before);
        });
    };
    auto stepMedia=[&](const lumiere_uia_media_slider_reading& expected,double target=65,double goal=70,
                       const std::u16string& name=u"Seek",const std::u16string& help=u"",int compareHelp=0){
        return withIdentity(name,help,compareHelp,[&](const auto* identity){
            return lumiere_uia_media_slider_step_checked("100,7",win,11,identity,&expected,1,target,goal,check,&allowed);
        });
    };
    expect(readMedia()==-1 && slider.nameReads==0 && slider.range.sends==0);
    elementHandleCache().put(slider.id,&slider);
    expect(readMedia()==0 && before.value==60 && before.handle_generation!=0);
    expect(slider.helpReads==0 && slider.valueReads==0);
    const auto originalMedia=before;
    // Same exact native ID, generation, type, range and rectangle but changed
    // name cannot be a newly approved slider or a receipt of the original.
    slider.name=u"Volume";expect(readMedia()==-1 && before.handle_generation==0);
    expect(stepMedia(originalMedia)==2 && slider.range.sends==0);
    slider.name=u"Seek";slider.help=u"Media seek";
    expect(readMedia(u"Seek",u"Media seek",1)==0);
    slider.help=u"Different slider";expect(readMedia(u"Seek",u"Media seek",1)==-1);
    expect(stepMedia(originalMedia,65,70,u"Seek",u"Media seek",1)==2 && slider.range.sends==0);
    slider.name.clear();slider.help=u"Seek the media";
    expect(readMedia(u"",u"Seek the media",1)==0);
    expect(readMedia(u"",u"",0)==-1);
    slider.name=u"  ";slider.help=u"   ";expect(readMedia(u"  ",u"   ",1)==-1);
    expect(readMedia(u"  ",u"",0)==-1);
    slider.name=u"Seek";slider.help.clear();
    slider.missingProperty=UIA_NamePropertyId;expect(readMedia()==-1 && stepMedia(originalMedia)==2);
    slider.missingProperty=0;slider.nameNull=true;expect(readMedia()==-1 && stepMedia(originalMedia)==2);slider.nameNull=false;
    slider.nameStatus=S_FALSE;expect(readMedia()==-1 && stepMedia(originalMedia)==2);slider.nameStatus=S_OK;
    expect(readMedia(std::u16string{u'S',0,u'k'})==-1);
    expect(readMedia(std::u16string(16385,u'a'))==-1);
    expect(readMedia(std::u16string{char16_t(0xd800)})==-1);
    expect(readMedia(u"Seek",u"",2)==-1);
    expect(readMedia(u"Seek",u"unexpected",0)==-1);
    slider.help=u"Media seek";slider.missingProperty=UIA_HelpTextPropertyId;
    expect(readMedia(u"Seek",u"Media seek",1)==-1);slider.missingProperty=0;
    slider.helpNull=true;expect(readMedia(u"Seek",u"Media seek",1)==-1);slider.helpNull=false;
    slider.helpStatus=S_FALSE;expect(readMedia(u"Seek",u"Media seek",1)==-1);slider.helpStatus=S_OK;
    slider.help.clear();slider.dialog=true;expect(readMedia()==-1);slider.dialog=false;
    slider.range.readOnly=true;expect(readMedia()==-1 && stepMedia(originalMedia)==2);slider.range.readOnly=false;
    slider.range.wrongType=true;expect(readMedia()==-1 && stepMedia(originalMedia)==2);slider.range.wrongType=false;
    slider.range.valueStatus=S_FALSE;expect(readMedia()==-1 && stepMedia(originalMedia)==2);slider.range.valueStatus=S_OK;
    slider.rangePatternStatus=S_FALSE;expect(readMedia()==-1 && stepMedia(originalMedia)==2);slider.rangePatternStatus=S_OK;
    slider.rect.right=111;expect(stepMedia(originalMedia)==2);slider.rect.right=110;
    slider.range.small=6;expect(stepMedia(originalMedia)==2);slider.range.small=5;
    slider.runtimeStatus=S_FALSE;expect(readMedia()==-1 && stepMedia(originalMedia)==2);slider.runtimeStatus=S_OK;
    expect(lumiere_uia_media_slider_read("100,7",win,11,nullptr,&before)==-1);
    expect(stepMedia(originalMedia,65,63)==2 && slider.range.sends==0);
    allowed=false;expect(stepMedia(originalMedia)==4 && slider.range.sends==0);allowed=true;
    expect(stepMedia(originalMedia)==0 && slider.range.sends==1);
    expect(readMedia()==0 && before.value==65 && before.handle_generation==originalMedia.handle_generation);
    auto afterFirst=before;
    slider.range.afterSet=[&]{slider.name=u"Volume";};
    expect(stepMedia(afterFirst,70,70)==0 && slider.range.sends==2);
    // Acceptance is not proof: post-read of the original name refuses,
    // and no second dispatch can use a changed named slider.
    expect(readMedia()==-1 && before.handle_generation==0);
    expect(stepMedia(afterFirst,70,70)==2 && slider.range.sends==2);
    slider.range.afterSet={};slider.name=u"Seek";slider.range.value=60;
    slider.range.dispatchStatus=S_FALSE;expect(stepMedia(originalMedia)==3 && slider.range.sends==3);
    slider.range.dispatchStatus=S_OK;slider.range.value=60;
    slider.afterName=[&]{slider.handle=reinterpret_cast<HWND>(2);};
    expect(readMedia()==-1 && stepMedia(originalMedia)==2 && slider.range.sends==3);slider.handle=foreground;
    slider.afterName=[&]{elementHandleCache().remove(slider.id);};
    expect(readMedia()==-1 && slider.range.sends==3);slider.afterName={};
    IUIAutomationElement replacementSlider;replacementSlider.id=slider.id;replacementSlider.role=slider.role;replacementSlider.name=u"Seek";
    elementHandleCache().put(replacementSlider.id,&replacementSlider);
    expect(readMedia()==0 && before.handle_generation!=originalMedia.handle_generation);
    expect(stepMedia(originalMedia)==2 && replacementSlider.range.sends==0);
    elementHandleCache().remove(replacementSlider.id);
    expect(slider.refs==1 && replacementSlider.refs==1 && slider.valueReads==0 && replacementSlider.valueReads==0);
    std::cout<<checks<<" native retained media identity/dispatch assertions passed; fake COM only.\n";
#endif
}
