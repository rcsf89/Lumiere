#include "../../Sources/CWinNative/lumiere_themes.hpp"
#include "../../Sources/CWinNative/lumiere_permission_badges.hpp"
#include <cstdio>
#include <cstring>
static int failures=0, checks=0;
#define CHECK(c) do{++checks; if(!(c)){++failures; std::printf("FAIL %d: %s\n",__LINE__,#c);}}while(0)
int main(){
 using namespace lumiere_themes;
 CHECK(kThemeCount==9);
 for(const auto& t:kThemes){
   std::printf("%s fg/bg=%.2f sec/bg=%.2f focus/bg=%.2f risk=%.2f minOp=%d\n",
     t.key,contrastRatio(t.foreground,t.background),contrastRatio(t.secondary,t.background),
     contrastRatio(t.focusRing,t.background),contrastRatio(kRiskForeground,kRiskBackground),t.minOpacityPercent);
   CHECK(contrastRatio(t.foreground,t.background)>=4.5);
   CHECK(contrastRatio(t.secondary,t.background)>=4.5);
   CHECK(contrastRatio(t.foreground,t.surface)>=4.5);
   CHECK(contrastRatio(t.focusRing,t.background)>=3.0);
   CHECK(t.focusRingPx>=2 && t.focusOffsetPx>=1);
   CHECK(t.minOpacityPercent>=75 && t.defaultOpacityPercent>=t.minOpacityPercent);
   CHECK(clampOpacityPercent(t,0)==t.minOpacityPercent);
   CHECK(clampOpacityPercent(t,1000)==100);
   CHECK(themeFromKey(t.key)==t.id);
   CHECK(!animationEnabled(t,true,false));
   CHECK(!animationEnabled(t,false,true));
   CHECK(effectiveMotionMs(t.motionBaseMs,true,false)==0);
   CHECK(std::strlen(t.win32Note)>10);
 }
 CHECK(contrastRatio(kRiskForeground,kRiskBackground)>=4.5);
 CHECK(themeFromKey("bogus")==kDefaultTheme);
 CHECK(themeFromKey("")==kDefaultTheme);
 CHECK(themeFromIndex(-1)==kDefaultTheme);
 CHECK(themeFromIndex(99)==kDefaultTheme);
 CHECK(themeFromIndex(8)==ThemeId::vazio);
 // STT mapping: Sherpa-ONNX, Parakeet PT/EN/ES/FR/DE, Cohere JA/ZH only.
 CHECK(std::strcmp(sttRuntimeName(),"Sherpa-ONNX (local)")==0);
 CHECK(std::strcmp(sttEngineName(SttEngine::cohereTranscribe2Nano),"Cohere Transcribe 2 Nano")==0);
 CHECK(std::strstr(sttEngineName(SttEngine::whisperLegacyFallback),"legado")!=nullptr);
 for(const char* l:{"pt-PT","en","es-ES","fr-FR","de-DE"}) CHECK(sttEngineSupportsLanguage(SttEngine::parakeetV3,l));
 for(const char* l:{"ja-JP","zh-CN"}) CHECK(sttEngineSupportsLanguage(SttEngine::cohereTranscribe2Nano,l));
 CHECK(!sttEngineSupportsLanguage(SttEngine::cohereTranscribe2Nano,"pt-PT"));
 CHECK(!sttEngineSupportsLanguage(SttEngine::parakeetV3,"ja-JP"));
 CHECK(recommendedSttEngine("pt-PT")==SttEngine::parakeetV3);
 CHECK(recommendedSttEngine("ja-JP")==SttEngine::cohereTranscribe2Nano);
 for(int lang=0;lang<kThemeLanguageCount;++lang){
   CHECK(themeSelectorLabel(lang)[0]!=L'\0');
   for(const auto& t:kThemes) CHECK(themeName(t.id,lang)[0]!=L'\0');
 }
 CHECK(themeName(ThemeId::vazio,-1)==themeName(ThemeId::vazio,0));
 CHECK(themeName(ThemeId::vazio,99)==themeName(ThemeId::vazio,0));
 CHECK(themeSelectorLabel(-5)==themeSelectorLabel(0));
 // Permission badges: exactly what the producer reported, never a guess.
 namespace p=lumiere_permissions_ui;
 const auto grant=p::parseSummary("unexpected:key, screenRecording: granted, accessibility: denied, microphone: notDetermined, speechRecognition: restricted, inputMonitoring: unknown");
 CHECK(grant[0].present && grant[0].status==p::Status::granted);
 CHECK(grant[1].present && grant[1].status==p::Status::denied);
 CHECK(grant[2].present && grant[2].status==p::Status::notDetermined);
 CHECK(grant[3].present && grant[3].status==p::Status::restricted);
 CHECK(grant[4].present && grant[4].status==p::Status::unknown);
 const auto malformed=p::parseSummary("bad,noKnownKey:granted, microphone:true, microphone:granted,screenRecording:granted,screenRecording:denied,screenRecording:granted,inputMonitoring: ");
 CHECK(malformed[2].present && malformed[2].status==p::Status::unknown);
 CHECK(malformed[0].present && malformed[0].status==p::Status::unknown);
 CHECK(malformed[4].present && malformed[4].status==p::Status::unknown);
 CHECK(!malformed[1].present && !malformed[3].present);
 for(auto e:p::parseSummary("")) CHECK(!e.present);
 for(auto e:p::parseSummary("unknown:granted,, malformed,")) CHECK(!e.present);
 for(int lang=0;lang<7;++lang) {
   for(int a=0;a<5;++a) {
     CHECK(p::statusLabel(static_cast<p::Status>(a),lang)[0]!=L'\0');
     for(int b=a+1;b<5;++b)
       CHECK(std::wstring_view(p::statusLabel(static_cast<p::Status>(a),lang))!=p::statusLabel(static_cast<p::Status>(b),lang));
   }
 }
 CHECK(std::wstring_view(p::statusLabel(p::Status::granted,0))==L"Concedida");
 CHECK(std::wstring_view(p::statusLabel(p::Status::granted,1))==L"Granted");
 CHECK(std::wstring_view(p::statusLabel(p::Status::unknown,-1))==L"Desconhecida");
 double minDot=100,minText=100;
 for(const auto& t:kThemes) for(int s=0;s<5;++s) {
   const auto c=p::colors(t,static_cast<p::Status>(s));
   for(unsigned a:{222u,240u,255u}) for(Rgb bg:{Rgb{0,0,0},Rgb{255,255,255}}) {
     const auto fill=p::blend(c.fill,bg,a);
     const double d=contrastRatio(p::blend(c.dot,bg,a),fill);
     const double f=contrastRatio(p::blend(c.text,bg,a),fill);
     CHECK(d>=3.0); CHECK(f>=4.5);
     if(d<minDot) minDot=d;
     if(f<minText) minText=f;
   }
 }
 std::printf("permission badge simulated minimum dot %.2f text %.2f\n",minDot,minText);
 // Simulate renderer measurements at narrow/wide and high-DPI widths,
 // including multiline labels. Every box must fit and never overlap.
 const std::array<p::Size,5> measured{{{250,22},{180,22},{350,44},{140,22},{210,35}}};
 for(int width:{150,248,508,762,1016}) for(std::size_t n=0;n<=measured.size();++n) {
   const auto flow=p::layout(measured,n,width,8,6);
   if(n==0) CHECK(flow.height==0);
   for(std::size_t i=0;i<n;++i) {
     const auto a=flow.boxes[i];
     CHECK(a.x>=0 && a.y>=0 && a.x+a.w<=width && a.y+a.h<=flow.height);
     for(std::size_t j=i+1;j<n;++j) {
       const auto b=flow.boxes[j];
       CHECK(a.x+a.w<=b.x || b.x+b.w<=a.x || a.y+a.h<=b.y || b.y+b.h<=a.y);
     }
   }
 }
 std::printf("themes fixture: %d checks, %d failures\n",checks,failures);
 return failures?1:0;
}
