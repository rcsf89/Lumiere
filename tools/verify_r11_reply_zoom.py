#!/usr/bin/env python3
"""Exercise current reply-size menus, persisted preference and presentation lease.
Uses fake Win32 windows/menu/clock/compositor and actual pure work-area bounds;
long text wrap metrics are deliberately approximate, not GDI qualification.
"""
from pathlib import Path
import os
import subprocess
import tempfile

ROOT=Path(__file__).resolve().parents[1]
src=(ROOT/'Sources/CWinNative/win_ui.cpp').read_text(encoding='utf-8')
def take(start,end):
    return start+src.split(start,1)[1].split(end,1)[0]
hide=take('void hideAnswer(UiEngine* e) {','\n// -----')
lease=take('bool armReplyTimer(UiEngine* e,','\n// Same monotonic counter')+take('lumiere_reply_reading::Lease replyPresentationLease(UiEngine* e,','\nvoid refreshReplyBackdrop(')
zoom=take('void changeReplyTextSize(UiEngine* e,','\nbool setPreferredReplySize(')
preferred=take('bool setPreferredReplySize(UiEngine* e,','\n// -----')
labels=take('const wchar_t* replyFontChoiceLabel(int choice) {','\nlumiere_themes::ThemeId readUiTheme()')
pref_menu=take('    if(HMENU fontChoices=CreatePopupMenu()){','    if (HMENU backgroundChoices=CreatePopupMenu()) {')
pref_case=take('    case ID_REPLY_PREF_FIRST:', '    case ID_REPLY_ADAPTIVE_PANEL:')
ids=take('constexpr UINT ID_REPLY_TEXT=','constexpr UINT ID_REPLY_ADAPTIVE_PANEL=')+take('constexpr UINT ID_REPLY_PREF_FIRST=','constexpr UINT ID_TRAY_VETO_UP')
menu=take('        if (readingAvailable) {','        AppendMenuW(menu,readingFlags,ID_REPLY_HOLD')
case=take('    case ID_REPLY_SIZE_NORMAL:','    case ID_REPLY_PREF_FIRST:')
read_case=take('    case ID_REPLY_UP: case ID_REPLY_DOWN: case ID_REPLY_CLOSE: case ID_REPLY_HOLD: case ID_TRAY_REREAD:', '    case ID_TRAY_OBJECTIVE:')
base=r'''
#include "lumiere_reply_reading.hpp"
#include "lumiere_reply_contrast.hpp"
#include "lumiere_interface_catalog.h"
#include "lumiere_reply_latency.hpp"
#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <functional>
#include <iostream>
#include <map>
#include <mutex>
#include <string>
#include <vector>
using HWND=void*;using HMONITOR=void*;using HMENU=void*;using UINT=unsigned;using UINT_PTR=std::uintptr_t;
using std::max;
struct RECT{long left=0,top=0,right=0,bottom=0;};
struct MONITORINFO{unsigned cbSize=0;RECT rcWork{};};
using ULONGLONG=std::uint64_t;
constexpr UINT IDT_ANSWER_READ=4, SW_HIDE=0, MF_STRING=0, MF_POPUP=0x10, MF_BYCOMMAND=0, ID_TRAY_REREAD=1092, MONITOR_DEFAULTTONULL=0;
struct UiEngine {
 HWND answerHwnd=reinterpret_cast<HWND>(1),reviewHwnd=nullptr,settingsReplySize=nullptr;
 int preferredAnswerTextSize=0;
 struct SettingsPresentation { unsigned id=4; unsigned generation()const{return id;} } settingsPresentation;
 lumiere_reply_contrast::Samples replyBackdropSamples{};
 RECT replyBackdropArea{}; bool replyBackdropAttempted=false;
 std::atomic<ULONGLONG> answerEpoch{1},answerAdmission{2};
 ULONGLONG answerTurnGeneration=3,answerViewVersion=4,answerExposedViewVersion=0,answerReadUntil=7000,answerHardUntil=301000,suppressedAnswerEpoch=0;
 bool answerVisible=true,answerComplete=true,answerHeld=false,answerAutoScroll=true,sessionAvailable=true,enableShell=true,answerOpen=true;
 std::atomic<bool> stopRequested{false},answerShown{true};
 std::atomic<unsigned> queuedConfirmations{0};
 int pillState=0,answerTextSize=0,answerScroll=37,answerViewportHeight=100,answerContentHeight=500;
 std::string answerText="synthetic multi-line answer";
 std::mutex answerRectMutex;
 lumiere_reply_reading::Rect answerScreenRect{0,0,10,10};
};
ULONGLONG tick=1000;unsigned renders=0,kills=0,hides=0,arms=0;
HMONITOR negative=reinterpret_cast<HMONITOR>(20),primary=reinterpret_cast<HMONITOR>(21),foregroundMonitor=primary,lastRenderMonitor=nullptr;
RECT lastRenderWork{};
std::map<HWND,HMONITOR> windowMonitors={{reinterpret_cast<HWND>(1),negative},{reinterpret_cast<HWND>(2),primary}};
std::map<HMONITOR,RECT> monitorAreas={{negative,{-1366,-100,0,628}},{primary,{0,0,1366,728}}};
std::function<void()> nextMonitorInfo,nextPaint;
void dispatch(std::function<void()>& f){if(f){auto work=std::move(f);f={};work();}}
std::map<HWND,bool> windows={{reinterpret_cast<HWND>(1),true},{reinterpret_cast<HWND>(2),true}};
int storedChoice=-1, comboRow=-1;
bool writeAllowed=true;
bool writeReplyFontSize(int choice){if(!writeAllowed)return false;storedChoice=choice;return true;}
constexpr UINT CB_SETCURSEL=334, MF_GRAYED=1;
void SendMessageW(HWND,UINT message,int row,int){if(message==CB_SETCURSEL)comboRow=row;}
bool IsWindow(HWND w){return windows.count(w)!=0;}
bool IsWindowVisible(HWND w){return IsWindow(w)&&windows.at(w);}
ULONGLONG GetTickCount64(){return tick;}
HMONITOR MonitorFromWindow(HWND w,UINT policy){if(policy!=MONITOR_DEFAULTTONULL || !IsWindow(w) || !windowMonitors.count(w))return nullptr;return windowMonitors.at(w);}
bool GetMonitorInfoW(HMONITOR m,MONITORINFO* out){if(!monitorAreas.count(m))return false;out->rcWork=monitorAreas.at(m);dispatch(nextMonitorInfo);return true;}
void KillTimer(HWND,UINT){++kills;}
bool SetTimer(HWND,UINT,unsigned,void*){++arms;return true;}
int S(HWND,int v){return v;}
std::wstring wideFromUtf8(const std::string& value){return std::wstring(value.size(),L'-');}
void ShowWindow(HWND w,int){++hides;if(IsWindow(w))windows.at(w)=false;}
const wchar_t* uiText(const char* key){return lumiere_interface::textFor(key,lumiere_interface::languageIndex());}
struct MenuItem {UINT flags;UINT_PTR id;std::wstring title;};
std::map<HMENU,std::vector<MenuItem>> menus;
HMENU childMenu=reinterpret_cast<HMENU>(101), parentMenu=reinterpret_cast<HMENU>(102);
bool failCreate=false,failRadio=false;int failAppend=-1,appendCalls=0,createCalls=0,destroyed=0;
UINT marked=0;
HMENU CreatePopupMenu(){++createCalls;if(failCreate)return nullptr;menus[childMenu].clear();return childMenu;}
bool AppendMenuW(HMENU h,UINT flags,UINT_PTR id,const wchar_t* title){
 if(++appendCalls==failAppend)return false;
 menus[h].push_back({flags,id,title});return true;
}
bool CheckMenuRadioItem(HMENU h,UINT first,UINT last,UINT choice,UINT flags){
 if(failRadio || h!=childMenu || !((first==1106 && last==1108)||(first==1112 && last==1116)) || choice<first || choice>last || flags!=MF_BYCOMMAND)return false;
 marked=choice;return true;
}
void DestroyMenu(HMENU h){++destroyed;menus.erase(h);}
void resetMenus(){menus.clear();createCalls=appendCalls=destroyed=0;marked=0;failCreate=failRadio=false;failAppend=-1;}
'''
render=r'''
// Actual selection and lease are not mocked. Only compositor submission is:
// its default call has no timing stamp, matching production renderAnswer(e).
void renderAnswer(UiEngine* e,lumiere_reply_latency::Probe::Attempt={},const ReplyMenuAnchor* anchor=nullptr){
 // The actual renderer's exact guard and monitor selection are checked in source
 // below. Simulate an interrupted paint; never turn this into a GDI claim.
 if(anchor && !replyMenuAnchorIsCurrent(e,*anchor))return;
 if(!replyCanRender(e))return;
 dispatch(nextPaint);
 if(anchor && !replyMenuAnchorIsCurrent(e,*anchor))return;
 if(!replyCanRender(e))return;
 lastRenderMonitor=anchor?anchor->monitor:foregroundMonitor;
 lastRenderWork=anchor?anchor->work:monitorAreas.at(foregroundMonitor);++renders;
}
'''
checks=r'''
int main(){
 using namespace lumiere_reply_reading;
 unsigned n=0;
 #define TEST(expr) do{if(!(expr)){std::cerr<<"FAIL "<<__LINE__<<": " #expr <<"\n";return 1;} ++n;}while(0)
 UiEngine e;
 auto mount=[&]{e.answerHwnd=reinterpret_cast<HWND>(1);windows[e.answerHwnd]=true;
   e.answerVisible=e.answerComplete=true;e.answerText="synthetic long answer";e.answerHeld=false;e.answerAutoScroll=true;e.answerScroll=37;
   e.answerTextSize=0;e.sessionAvailable=e.answerOpen=true;e.enableShell=true;e.stopRequested=false;e.pillState=0;e.queuedConfirmations=0;e.reviewHwnd=nullptr;
   ++e.answerEpoch;++e.answerAdmission;++e.answerViewVersion;++e.answerTurnGeneration;
   tick=1000;e.answerReadUntil=7000;e.answerHardUntil=301000;e.suppressedAnswerEpoch=0;
   windowMonitors[e.answerHwnd]=negative;monitorAreas[negative]={-1366,-100,0,628};foregroundMonitor=primary;nextMonitorInfo={};nextPaint={};};
 auto choose=[&](ReplyMenuSelection const& s,int choice){chooseSize(&e,s,choice+static_cast<int>(ID_REPLY_SIZE_NORMAL));};
 auto show=[&](ReplyMenuSelection const& s){showSize(&e,parentMenu,s);};
 auto read=[&](ReplyMenuSelection const& s,int cmd){chooseRead(&e,s,cmd);};
 TEST(textSizeDIP(0)==20.25f && textSizeDIP(1)==25.65f && textSizeDIP(2)==31.05f && textSizeDIP(3)==17.5f && textSizeDIP(4)==15.0f);
 TEST(!validTextSize(-1) && !validTextSize(5) && textSizeDIP(-1)==20.25f && textSizeDIP(42)==20.25f);
 const wchar_t* titles[]={L"Tamanho do texto desta resposta",L"Text size for this answer",L"Tama\u00f1o del texto de esta respuesta",L"Taille du texte de cette r\u00e9ponse",L"Textgr\u00f6\u00dfe dieser Antwort",L"\u3053\u306e\u56de\u7b54\u306e\u6587\u5b57\u30b5\u30a4\u30ba",L"\u6b64\u56de\u590d\u7684\u6587\u5b57\u5927\u5c0f"};
 const wchar_t* normal[]={L"Normal",L"Normal",L"Normal",L"Normale",L"Normal",L"\u6a19\u6e96",L"\u6807\u51c6"};
 const wchar_t* large[]={L"Maior",L"Larger",L"M\u00e1s grande",L"Plus grande",L"Gr\u00f6\u00dfer",L"\u5927",L"\u8f83\u5927"};
 const wchar_t* veryLarge[]={L"Muito maior",L"Much larger",L"Mucho m\u00e1s grande",L"Beaucoup plus grande",L"Deutlich gr\u00f6\u00dfer",L"\u7279\u5927",L"\u5f88\u5927"};
 // The persistent control exists without an answer. Mock storage and the native
 // combo only; run the production switch, menu wiring, size mapping and setter.
 TEST(ID_REPLY_TEXT!=ID_REPLY_VOICE && ID_REPLY_VOICE<ID_REPLY_HOLD && ID_REPLY_SIZE_VERY_LARGE<ID_REPLY_PREF_FIRST);
 const int expectedChoices[]={4,3,0,1,2};
 const wchar_t* smallest[]={L"Muito pequeno",L"Very small",L"Muy peque\u00f1o",L"Tr\u00e8s petit",L"Sehr klein",L"\u6975\u5c0f",L"\u8d85\u5c0f"};
 const wchar_t* smaller[]={L"Pequeno",L"Small",L"Peque\u00f1o",L"Petit",L"Klein",L"\u5c0f",L"\u5c0f"};
 for(int l=0;l<7;++l) {
  TEST(lumiere_interface::setLanguageIndex(l));
  const wchar_t* want[]={smallest[l],smaller[l],normal[l],large[l],veryLarge[l]};
  for(int row=0;row<5;++row){
   mount();e.answerVisible=false;e.settingsReplySize=e.answerHwnd;
   const auto preRender=renders,preArms=arms;const auto deadline=e.answerHardUntil;
   choosePreferred(&e,e.settingsPresentation.generation(),ID_REPLY_PREF_FIRST+unsigned(row));
   int choice=expectedChoices[row];
   TEST(e.preferredAnswerTextSize==choice && storedChoice==choice && comboRow==row && e.answerTextSize==choice);
   TEST(!e.answerVisible && e.answerHardUntil==deadline && arms==preArms && renders==preRender);
   resetMenus();showPreferred(&e,parentMenu);
   TEST(menus[parentMenu].size()==1 && menus[childMenu].size()==5 && marked==ID_REPLY_PREF_FIRST+unsigned(row));
   TEST(menus[parentMenu][0].title==titles[l] && menus[parentMenu][0].flags==MF_POPUP);
   for(int i=0;i<5;i++) TEST(menus[childMenu][i].title==want[i] && menus[childMenu][i].id==ID_REPLY_PREF_FIRST+unsigned(i));
   e.answerTextSize=2;hideAnswer(&e);TEST(e.answerTextSize==choice && e.preferredAnswerTextSize==choice);
  }
 }
 mount();e.preferredAnswerTextSize=1;storedChoice=1;
 auto noChange=[&](unsigned gen){choosePreferred(&e,gen,ID_REPLY_PREF_LAST);return e.preferredAnswerTextSize==1 && storedChoice==1;};
 TEST(noChange(0));e.sessionAvailable=false;TEST(noChange(4));e.sessionAvailable=true;
 e.pillState=4;TEST(noChange(4));e.pillState=0;e.queuedConfirmations=1;TEST(noChange(4));e.queuedConfirmations=0;
 e.reviewHwnd=e.answerHwnd;TEST(noChange(4));e.reviewHwnd=nullptr;
 writeAllowed=false;TEST(noChange(4));writeAllowed=true;
 TEST(!setPreferredReplySize(&e,5));TEST(!setPreferredReplySize(&e,-1));
 mount();const auto oldArms=arms,oldRenders=renders;const auto oldReadUntil=e.answerReadUntil,oldHardUntil=e.answerHardUntil;
 TEST(setPreferredReplySize(&e,3) && e.answerTextSize==3 && !e.answerAutoScroll && e.answerScroll==0 && renders==oldRenders+1);
 TEST(e.answerReadUntil==oldReadUntil && e.answerHardUntil==oldHardUntil && arms==oldArms);
 hideAnswer(&e);TEST(e.answerTextSize==3 && e.preferredAnswerTextSize==3);
 e.preferredAnswerTextSize=0;e.settingsReplySize=nullptr;mount();
 // Actual temporary submenu construction and radio check: every localized choice,
 // exact current view, no half-constructed submenu upon native failure.
 for(int l=0;l<7;++l){
  TEST(lumiere_interface::setLanguageIndex(l));
  for(int size=0;size<3;++size){
   resetMenus();e.answerTextSize=size;show(currentReplyMenuSelection(&e));
   TEST(createCalls==1 && destroyed==0 && menus[parentMenu].size()==1 && menus[childMenu].size()==3);
   TEST(menus[parentMenu][0].title==titles[l] && menus[parentMenu][0].flags==MF_POPUP && menus[parentMenu][0].id==reinterpret_cast<UINT_PTR>(childMenu));
   TEST(menus[childMenu][0].id==ID_REPLY_SIZE_NORMAL && menus[childMenu][0].title==normal[l]);
   TEST(menus[childMenu][1].id==ID_REPLY_SIZE_LARGE && menus[childMenu][1].title==large[l]);
   TEST(menus[childMenu][2].id==ID_REPLY_SIZE_VERY_LARGE && menus[childMenu][2].title==veryLarge[l]);
   TEST(marked==ID_REPLY_SIZE_NORMAL+static_cast<UINT>(size));
  }
 }
 resetMenus();failCreate=true;show(currentReplyMenuSelection(&e));TEST(createCalls==1 && menus.empty());
 for(int failure=1;failure<=4;++failure){resetMenus();failAppend=failure;show(currentReplyMenuSelection(&e));TEST(destroyed==1 && menus.count(childMenu)==0 && menus[parentMenu].empty());}
 resetMenus();failRadio=true;show(currentReplyMenuSelection(&e));TEST(destroyed==1 && menus.count(childMenu)==0 && menus[parentMenu].empty());
 // Exact selected current response — no rearm, new answer, audio, state or
 // timer mutation. Reset scroll to the start in all actual size changes.
 mount();e.answerHeld=true;e.answerReadUntil=e.answerHardUntil;
 auto s=currentReplyMenuSelection(&e);TEST(replyMenuSelectionIsCurrent(&e,s));
 const auto beforeText=e.answerText;const auto beforeTime=e.answerReadUntil,beforeHard=e.answerHardUntil;
 const auto killsBefore=kills,hidesBefore=hides;
 for(int size:{1,2,0}){
  const auto r=renders;e.answerScroll=100;e.answerAutoScroll=true;choose(s,size);
  TEST(e.answerTextSize==size && e.answerScroll==0 && !e.answerAutoScroll && renders==r+1);
  TEST(e.answerReadUntil==beforeTime && e.answerHardUntil==beforeHard && e.answerHeld && e.answerText==beforeText && e.answerVisible && e.answerComplete);
 }
 TEST(kills==killsBefore && hides==hidesBefore);
 TEST(lastRenderMonitor==negative && lastRenderWork.left==-1366 && lastRenderWork.right==0 && foregroundMonitor==primary);
 const auto settled=renders;e.answerScroll=22;choose(s,0);ReplyMenuAnchor selectedAnchor{};TEST(captureReplyMenuAnchor(&e,s,selectedAnchor));changeReplyTextSize(&e,selectedAnchor,-1);changeReplyTextSize(&e,selectedAnchor,5);
 TEST(renders==settled && e.answerScroll==22 && e.answerTextSize==0);
 // Old menu after content-only update cannot change the still-current
 // selected size, even though its response's original lifecycle persists.
 choose(s,1);++e.answerViewVersion;const auto prior=renders;choose(s,2);
 TEST(renders==prior && e.answerTextSize==1 && e.answerHeld);resetMenus();show(s);TEST(createCalls==0);
 auto newer=currentReplyMenuSelection(&e);choose(newer,2);TEST(e.answerTextSize==2 && renders==prior+1);
 // For every relevant scope, old menu returns a no-op, does not even hide
 // or repaint a successor. New valid view gets its own choice.
 auto oldCannotChange=[&](auto mutation){
   mount();auto old=currentReplyMenuSelection(&e);mutation();const auto r=renders,k=kills,h=hides;
   const auto before=e.answerTextSize;const auto read=e.answerReadUntil,hard=e.answerHardUntil;
   choose(old,2);resetMenus();show(old);
   return e.answerTextSize==before && e.answerReadUntil==read && e.answerHardUntil==hard && renders==r && kills==k && hides==h && createCalls==0;
 };
 TEST(oldCannotChange([&]{++e.answerEpoch;}));
 TEST(oldCannotChange([&]{++e.answerAdmission;}));
 TEST(oldCannotChange([&]{++e.answerTurnGeneration;}));
 TEST(oldCannotChange([&]{++e.answerViewVersion;}));
 TEST(oldCannotChange([&]{++e.answerReadUntil;}));
 TEST(oldCannotChange([&]{++e.answerHardUntil;}));
 TEST(oldCannotChange([&]{e.answerHwnd=reinterpret_cast<HWND>(2);}));
 TEST(oldCannotChange([&]{++e.answerEpoch;e.answerHwnd=reinterpret_cast<HWND>(1);})); // numeric HWND reuse
 TEST(oldCannotChange([&]{e.answerVisible=false;}));
 TEST(oldCannotChange([&]{e.answerComplete=false;}));
 TEST(oldCannotChange([&]{e.answerText.clear();}));
 TEST(oldCannotChange([&]{e.sessionAvailable=false;}));
 TEST(oldCannotChange([&]{e.stopRequested=true;}));
 TEST(oldCannotChange([&]{e.answerOpen=false;}));
 TEST(oldCannotChange([&]{e.queuedConfirmations=1;}));
 TEST(oldCannotChange([&]{e.pillState=4;}));
 TEST(oldCannotChange([&]{e.reviewHwnd=reinterpret_cast<HWND>(2);}));
 TEST(oldCannotChange([&]{windows[e.answerHwnd]=false;}));
 TEST(oldCannotChange([&]{windows.erase(e.answerHwnd);}));
 TEST(oldCannotChange([&]{tick=e.answerReadUntil;}));
 TEST(oldCannotChange([&]{tick=e.answerHardUntil;}));
 TEST(oldCannotChange([&]{e.suppressedAnswerEpoch=e.answerEpoch;}));
 mount();e.answerViewVersion=UINT64_MAX;TEST(!replyMenuSelectionIsCurrent(&e,currentReplyMenuSelection(&e)));
 mount();e.answerViewVersion=0;TEST(!replyMenuSelectionIsCurrent(&e,currentReplyMenuSelection(&e)));
 mount();e.answerEpoch=UINT64_MAX;TEST(!replyMenuSelectionIsCurrent(&e,currentReplyMenuSelection(&e)));e.answerEpoch=1;
 mount();e.answerReadUntil=e.answerHardUntil+1;TEST(!replyMenuSelectionIsCurrent(&e,currentReplyMenuSelection(&e)));
 mount();e.answerAdmission=0;TEST(!replyMenuSelectionIsCurrent(&e,currentReplyMenuSelection(&e)));
 mount();e.answerTurnGeneration=0;TEST(replyMenuSelectionIsCurrent(&e,currentReplyMenuSelection(&e))); // positive local preview
 // Actual hide/reset function: Stop/lock/new reply use this same routine.
 choose(currentReplyMenuSelection(&e),2);TEST(e.answerTextSize==2);
 hideAnswer(&e);TEST(!e.answerVisible && !e.answerComplete && e.answerText.empty() && e.answerTextSize==0 && e.answerReadUntil==0 && e.answerHardUntil==0);
 mount();choose(currentReplyMenuSelection(&e),1);tick=e.answerReadUntil;
 TEST(!replyCanRender(&e) && e.answerTextSize==0 && !e.answerVisible && e.suppressedAnswerEpoch==e.answerEpoch);
 mount();choose(currentReplyMenuSelection(&e),2);e.queuedConfirmations=1;
 TEST(!replyCanRender(&e) && e.answerTextSize==0 && !e.answerVisible);
 // Reading gestures preserve their existing timer policy, but anchor only
 // to the original card. Tray host foreground is on primary, card on negative.
 mount();auto original=currentReplyMenuSelection(&e);const auto originalHard=e.answerHardUntil;
 const auto beforePageArms=arms;read(original,ID_REPLY_DOWN);
 TEST(e.answerScroll==121 && arms==beforePageArms+1 && e.answerHardUntil==originalHard && lastRenderMonitor==negative && lastRenderWork.left==-1366);
 auto page=currentReplyMenuSelection(&e);tick+=100;read(page,ID_TRAY_REREAD);
 TEST(e.answerScroll==0 && e.answerReadUntil>=page.readUntil && e.answerHardUntil==originalHard && lastRenderMonitor==negative);
 auto reread=currentReplyMenuSelection(&e);read(reread,ID_REPLY_HOLD);
 TEST(e.answerHeld && e.answerReadUntil==originalHard && e.answerHardUntil==originalHard && lastRenderMonitor==negative);
 // The old menu token's deadline cannot borrow the newer Hold scope.
 const auto heldArms=arms,heldRenders=renders;read(reread,ID_REPLY_UP);choose(reread,2);
 TEST(arms==heldArms && renders==heldRenders && e.answerTextSize==0 && e.answerHeld);
 // A vanished or reattached monitor refuses before selection mutation or timer.
 mount();auto monitorLost=currentReplyMenuSelection(&e);windowMonitors.erase(e.answerHwnd);
 const auto a0=arms,r0=renders;choose(monitorLost,2);read(monitorLost,ID_REPLY_HOLD);
 TEST(arms==a0 && renders==r0 && e.answerTextSize==0 && !e.answerHeld && e.answerScroll==37 && e.answerReadUntil==7000);
 mount();monitorLost=currentReplyMenuSelection(&e);monitorAreas.erase(negative);
 choose(monitorLost,1);read(monitorLost,ID_REPLY_DOWN);
 TEST(arms==a0 && renders==r0 && e.answerTextSize==0 && e.answerScroll==37);
 mount();auto oldRead=currentReplyMenuSelection(&e);++e.answerAdmission;
 read(oldRead,ID_REPLY_CLOSE);read(oldRead,ID_REPLY_HOLD);choose(oldRead,2);
 TEST(arms==a0 && renders==r0 && e.answerVisible && e.answerTextSize==0 && !e.answerHeld);
 // Capture reentry changes exact view or monitor before mutation.
 mount();oldRead=currentReplyMenuSelection(&e);nextMonitorInfo=[&]{++e.answerViewVersion;};
 choose(oldRead,2);TEST(arms==a0 && renders==r0 && e.answerTextSize==0 && e.answerScroll==37);
 mount();oldRead=currentReplyMenuSelection(&e);nextMonitorInfo=[&]{windowMonitors[e.answerHwnd]=primary;};
 read(oldRead,ID_REPLY_HOLD);TEST(arms==a0 && renders==r0 && !e.answerHeld && e.answerScroll==37);
 // The selected monitor is captured before SetForegroundWindow/TrackPopupMenu.
 // Card monitor or work area can change under the same live answer while the
 // menu pumps messages; old anchor must not borrow the replacement monitor.
 mount();oldRead=currentReplyMenuSelection(&e);ReplyMenuAnchor menuAnchor{};
 TEST(captureReplyMenuAnchor(&e,oldRead,menuAnchor));windowMonitors[e.answerHwnd]=primary;
 chooseAnchoredSize(&e,menuAnchor,ID_REPLY_SIZE_LARGE);chooseAnchoredRead(&e,oldRead,menuAnchor,ID_REPLY_HOLD);
 TEST(renders==r0 && arms==a0 && e.answerTextSize==0 && !e.answerHeld && e.answerScroll==37);
 mount();oldRead=currentReplyMenuSelection(&e);TEST(captureReplyMenuAnchor(&e,oldRead,menuAnchor));monitorAreas[negative].top+=30;
 chooseAnchoredSize(&e,menuAnchor,ID_REPLY_SIZE_VERY_LARGE);chooseAnchoredRead(&e,oldRead,menuAnchor,ID_REPLY_UP);
 TEST(renders==r0 && arms==a0 && e.answerTextSize==0 && e.answerScroll==37);
 // An accepted local anchor must refuse a later changed monitor/work area or
 // new answer in the simulated paint boundary, never fall back to foreground.
 mount();oldRead=currentReplyMenuSelection(&e);nextPaint=[&]{monitorAreas[negative].right=-50;};
 choose(oldRead,2);TEST(renders==r0 && arms==a0 && e.answerReadUntil==7000 && e.answerTextSize==2 && e.answerVisible);
 mount();oldRead=currentReplyMenuSelection(&e);nextPaint=[&]{++e.answerEpoch;e.answerText="successor";e.answerTextSize=0;};
 choose(oldRead,1);TEST(renders==r0 && arms==a0 && e.answerVisible && e.answerText=="successor" && e.answerTextSize==0);
 mount();renderAnswer(&e);TEST(lastRenderMonitor==primary && renders==r0+1); // ordinary new result still uses foreground
 // Geometry with production physical monitor/shadow/tail policy and actual
 // internal font mapping. Long wrapping count is an approximate fake only.
 for(auto dpi:{96u,144u,192u}) {
  for(auto area:{Rect{0,0,1024,728},Rect{0,0,1366,728},Rect{-1366,-140,-1,588},Rect{-1024,0,0,728}})
  for(auto pill:{Rect{},Rect{area.left+50,area.top+20,area.left+800,area.top+90}})
  for(int size=0;size<5;++size){
   const auto layout=bounds(area,dpi,pill);TEST(layout.visible());const double scale=dpi/96.0;
   const int font=static_cast<int>(std::ceil(textSizeDIP(size)*scale));
   const int padX=static_cast<int>(18*scale),padY=static_cast<int>(14*scale),width=layout.maxCardWidth-2*padX;
   TEST(width>font);
   const int perRow=std::max(1,width/font),lines=(2400+perRow-1)/perRow;
   const int content=lines*static_cast<int>(std::ceil(font*1.3));
   const int height=std::min(content+2*padY,layout.maxCardHeight),viewport=height-2*padY;
   TEST(viewport>font && content>viewport);
   const int scroll=std::max(0,content-viewport);TEST(scroll+viewport==content);
   const int left=layout.centerLeft(layout.maxCardWidth);
   TEST(left>=area.left && left+layout.maxCardWidth+2*layout.shadow<=area.right && layout.top+height+2*layout.shadow+layout.tail<=area.bottom);
  }
 }
 TEST(!bounds({0,0,1024,728},192,{100,200,900,650}).visible());
 TEST(!bounds({0,0,10,10},192).visible());
 std::cout<<n<<" native menu/lease/size/geometry checks passed (real helpers, fake Win32/compositor/wrap).\n";
}
'''
with tempfile.TemporaryDirectory() as tmp:
    cpp=Path(tmp)/'zoom.cpp'
    cpp.write_text(base+'\n'+hide+'\n'+lease+'\n'+render+ '\n'+zoom+'\n'+preferred+'\n'+labels+'\n'+ids+
        '\nvoid showSize(UiEngine* e,HMENU menu,const ReplyMenuSelection& answerMenuSelection){ReplyMenuAnchor answerMenuAnchor{};captureReplyMenuAnchor(e,answerMenuSelection,answerMenuAnchor);const bool readingAvailable=replyMenuAnchorIsCurrent(e,answerMenuAnchor);\n'+menu+'\n}\n'+
        '\nvoid chooseAnchoredSize(UiEngine* e,const ReplyMenuAnchor& answerMenuAnchor,int cmd){switch(cmd){\n'+case+'\ndefault: break;}}\n'+
        '\nvoid showPreferred(UiEngine* e,HMENU menu){\n'+pref_menu+'\n}\n'+
        '\nvoid choosePreferred(UiEngine* e,unsigned menuGeneration,int cmd){switch(cmd){\n'+pref_case+'\ndefault: break;}}\n'+
        '\nvoid chooseSize(UiEngine* e,const ReplyMenuSelection& selected,int cmd){ReplyMenuAnchor anchor{};captureReplyMenuAnchor(e,selected,anchor);chooseAnchoredSize(e,anchor,cmd);}\n'+
        '\nvoid chooseAnchoredRead(UiEngine* e,const ReplyMenuSelection& answerMenuSelection,const ReplyMenuAnchor& answerMenuAnchor,int cmd){const auto answerUntil=answerMenuSelection.readUntil;switch(cmd){\n'+read_case+'\ndefault: break;}}\n'+
        '\nvoid chooseRead(UiEngine* e,const ReplyMenuSelection& selected,int cmd){ReplyMenuAnchor anchor{};captureReplyMenuAnchor(e,selected,anchor);chooseAnchoredRead(e,selected,anchor,cmd);}\n'+checks,encoding='utf-8')
    exe=Path(tmp)/('zoom.exe' if os.name=='nt' else 'zoom')
    subprocess.run([os.environ.get('CXX','c++'),'-std=c++17','-Wall','-Wextra','-Werror','-I',str(ROOT/'Sources/CWinNative'),str(cpp),'-o',str(exe)],check=True,timeout=90)
    subprocess.run([str(exe)],check=True,timeout=30)
# Real wiring; no pretend native UI or font metrics.
renderer=take('void renderAnswer(UiEngine* e, lumiere_reply_latency::Probe::Attempt measured={},const ReplyMenuAnchor* anchor=nullptr) {','void changeReplyTextSize(')
assert renderer.count('textSizeDIP(e->answerTextSize)')==1
assert 'MeasureString(text.c_str(),-1,&answerFont' in renderer and 'g.DrawString(text.c_str(), -1, &answerFont' in renderer
assert 'lumiere_reply_reading::bounds' in renderer and 'limits.centerLeft(cardW)' in renderer
assert renderer.count('if (!canRender()) return;')>=4 and 'if (!replyCanRender(e)) return false;' in renderer
assert 'ShowWindow(hwnd, SW_SHOWNOACTIVATE)' in renderer and 'SetFocus' not in renderer and 'SetForegroundWindow' not in renderer
tray=take('void showTrayMenu(UiEngine* e) {','// ---------------------------------------------------------------------------')
assert tray.index('const auto answerMenuSelection=currentReplyMenuSelection(e);')<tray.index('captureReplyMenuAnchor(e,answerMenuSelection,answerMenuAnchor);')<tray.index('SetForegroundWindow(owner)')<tray.index('TrackPopupMenuEx(')<tray.index('changeReplyTextSize(e,answerMenuAnchor,cmd-static_cast<int>(ID_REPLY_SIZE_NORMAL));')
assert 'CheckMenuRadioItem(sizes,ID_REPLY_SIZE_NORMAL,ID_REPLY_SIZE_VERY_LARGE,ID_REPLY_SIZE_NORMAL+choice,MF_BYCOMMAND)' in menu
assert 'if (readingAvailable)' in menu and 'const bool readingAvailable=replyMenuAnchorIsCurrent(e,answerMenuAnchor);' in tray
assert 'renderAnswer(e,{},&anchor);' in zoom and 'armReplyTimer' not in zoom and 'replyLatency' not in zoom
assert all(word not in zoom for word in ('fireAction','SetForegroundWindow','SetFocus','writeGlassDensity','SetTimer','clipboard','postCommand'))
assert 'e->answerTextSize = e->preferredAnswerTextSize;' in hide
new_reply=take('        if (!e->answerVisible) {\n            e->readingMonitor=nullptr;', '\n        if (e->answerHardUntil<=now)')
assert 'e->answerTextSize=e->preferredAnswerTextSize;' in new_reply
assert 'e->preferredAnswerTextSize=readReplyFontSize();' in src
assert 'ID_SET_REPLY_SIZE&&HIWORD(wParam)==CBN_SELCHANGE' in src
assert 'setPreferredReplySize(e,lumiere_reply_reading::sizeFromRow(static_cast<int>(row)))' in src
assert 'RegGetValueW(HKEY_CURRENT_USER,kAppearanceKey,kReplyFontSizeValue' in src
assert 'RegSetValueExW(key,kReplyFontSizeValue,0,REG_DWORD' in src
assert 'hideAnswer(e); // no older question/stream retained under the new turn' in src and 'hideAnswer(engine); // no old reply through Stop/new request/configuration/session boundaries' in src
assert 'MonitorFromWindow(selected.window,MONITOR_DEFAULTTONULL)' in lease and 'GetMonitorInfoW(monitor,&info)' in lease
assert 'const auto monitor=anchor ? anchor->monitor : activeMonitor();' in renderer and 'const auto workArea=anchor ? anchor->work : monitorWorkArea(monitor);' in renderer
assert 'if (!replyPresentationIdentityMatches(e,rendered) ||' in renderer and '(anchor && !replyMenuSelectionMatches(e,anchor->selection))) return false;' in renderer and 'if (replyPresentationIdentityMatches(e,rendered) &&' in renderer and '(!anchor || replyMenuSelectionMatches(e,anchor->selection))) hideAnswer(e);' in renderer
assert renderer.index('if (!canRender()) return;', renderer.index('g.Flush(FlushIntentionSync)')) < renderer.index('presentLayered(hwnd, surface, x, y)')
assert 'if (!replyMenuAnchorIsCurrent(e,answerMenuAnchor)) break;' in read_case and read_case.index('replyMenuAnchorIsCurrent')<read_case.index('armReplyTimer')
assert 'anchor.selection.readUntil=deadline;' in read_case and 'renderAnswer(e,{},&anchor);' in read_case
print('Source wiring, preference, no zoom timer renewal/telemetry, monitor/renderer/privacy lease checks passed. This portable harness does not exercise native GDI or the Windows registry.')
