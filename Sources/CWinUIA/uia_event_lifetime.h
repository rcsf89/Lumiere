#pragma once

#include "lumiere_uia.h"
#include <atomic>
#include <utility>

// Pure ownership/admission helpers shared with the synthetic fixture.
// No OS handles, COM, windows, callbacks delivering events or UIA calls.
namespace lumiere_uia_event_lifetime {

class ContextOwner {
public:
    ContextOwner(void* context,lumiere_uia_event_release_context release) noexcept
        : context_(context),release_(release) {}
    ContextOwner(ContextOwner&& other) noexcept
        : context_(other.context_),release_(other.release_) {
        other.context_=nullptr;
        other.release_=nullptr;
    }
    ContextOwner(const ContextOwner&)=delete;
    ContextOwner& operator=(const ContextOwner&)=delete;
    ContextOwner& operator=(ContextOwner&&)=delete;
    ~ContextOwner() {
        if (release_) release_(context_);
    }

    void* get() const noexcept { return context_; }

private:
    void* context_;
    lumiere_uia_event_release_context release_;
};

class Lifetime {
public:
    explicit Lifetime(ContextOwner&& context) noexcept : context_(std::move(context)) {}
    Lifetime(const Lifetime&)=delete;
    Lifetime& operator=(const Lifetime&)=delete;

    void requestStop() noexcept { stopped_.store(true); }
    // A successful final check admits a callback at that point. A later
    // stop prevents new admissions but cannot retract one already admitted.
    bool admitsCallback() const noexcept { return !stopped_.load(); }
    void* context() const noexcept { return context_.get(); }

private:
    ContextOwner context_;
    std::atomic<bool> stopped_{false};
};

} // namespace lumiere_uia_event_lifetime
