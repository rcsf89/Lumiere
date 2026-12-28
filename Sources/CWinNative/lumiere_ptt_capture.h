#pragma once
#include "lumiere_ptt_session.h"
#include <memory>
#include <string>

// Each potentially blocking acquisition belongs to this physical press only.
// Never hold the session lock across a driver call. If Start itself returns
// late, Stop on its owner thread before the first buffer is requested.
namespace lumiere {
template<class Held, class Select, class Open, class Service, class Start, class Stop, class Read>
bool withHeldPttCapture(Held held, Select select, Open open, Service service,
                        Start start, Stop stop, Read read) {
    if (!held() || !select() || !held() || !open() || !held() || !service() ||
        !held() || !start()) return false;
    struct Started { Stop& stop; ~Started() { stop(); } } started{stop};
    if (!held()) return false;
    read(); return true;
}
}
bool lumiereStartPttCapture(const std::shared_ptr<lumiere::PttSession>&,const std::string&,int);
