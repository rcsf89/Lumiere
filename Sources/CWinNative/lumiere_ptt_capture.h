#pragma once
#include "lumiere_ptt_session.h"
#include <memory>
#include <string>
bool lumiereStartPttCapture(const std::shared_ptr<lumiere::PttSession>&,const std::string&,int);
