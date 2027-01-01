#pragma once
#include <array>
#include <cstddef>
#include <cstdint>
#include <string>

// UI presentation only. The original signed/authorized settings action, test
// receipt and provider result are not interpreted here. Do not feed captions
// back into a capability check, provider, log, URL handler or command parser.
struct LumiereSettingsCaption {
    static constexpr std::size_t languageCount = 7;
    static constexpr std::size_t maxCellBytes = 2048;
    const char* nativeID = nullptr;  // static local native key only, never from the wire
    std::array<std::string, languageCount> variants{};

    static LumiereSettingsCaption native(const char* trustedID) {
        LumiereSettingsCaption result; result.nativeID=trustedID; return result;
    }

    // Seven nonempty UTF-8 strings in declared interface order, each followed
    // by one NUL. The exact length is supplied. Failure is opaque/no variants:
    // keep the caller's original message, never infer an ID from its contents.
    static LumiereSettingsCaption fromBytes(const std::uint8_t* b, std::size_t size) {
        if (!b || !size || size > languageCount*(maxCellBytes+1)) return {};
        LumiereSettingsCaption out;
        std::size_t p=0;
        for (auto& value : out.variants) {
            const std::size_t start=p;
            while (p<size && b[p]) ++p;
            if (p>=size || p==start || p-start>maxCellBytes || !singleLineUTF8(b+start,p-start)) return {};
            value.assign(reinterpret_cast<const char*>(b+start),p-start);
            ++p;
        }
        if (p!=size) return {};
        return out;
    }

    const std::string* variant(int language) const {
        return language>=0 && static_cast<std::size_t>(language)<languageCount &&
            !variants[language].empty() ? &variants[language] : nullptr;
    }
private:
    static bool singleLineUTF8(const std::uint8_t* s,std::size_t size) {
        for (std::size_t i=0;i<size;) {
            const std::uint8_t lead=s[i++];
            std::uint32_t cp=lead;
            unsigned extra=0;
            if (lead<0x80) {}
            else if (lead>=0xc2 && lead<=0xdf) {cp=lead&31;extra=1;}
            else if (lead>=0xe0 && lead<=0xef) {cp=lead&15;extra=2;}
            else if (lead>=0xf0 && lead<=0xf4) {cp=lead&7;extra=3;}
            else return false;
            if (size-i<extra) return false;
            for (unsigned j=0;j<extra;j++) {const auto c=s[i++];if((c&0xc0)!=0x80)return false;cp=(cp<<6)|(c&63);}
            if ((extra==2 && cp<0x800) || (extra==3 && cp<0x10000) || cp>0x10ffff ||
                (cp>=0xd800 && cp<=0xdfff) || cp<0x20 || (cp>=0x7f && cp<=0x9f) ||
                cp==0x061c || cp==0x200e || cp==0x200f || (cp>=0x2028 && cp<=0x202e) ||
                (cp>=0x2066 && cp<=0x2069)) return false;
        }
        return true;
    }
};
