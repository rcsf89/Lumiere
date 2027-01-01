#pragma once
#include <algorithm>
#include <array>
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <limits>
#include <mutex>

// Numeric-only diagnostic. No linkage to HWND, answers, capture, providers or logs.
// All times supplied by one monotonic native counter. The only persisted-in-memory
// identity is the latest pair needed to reject duplicate/stale first submissions;
// no identity or raw timestamps leave snapshot().
namespace lumiere_reply_latency {
using Tick = std::uint64_t;
struct Summary {
    bool enabled=false;
    std::uint32_t retained=0, observed=0, notObserved=0;
    double p50Ms=0, p95Ms=0; // omitted by the caller if observed==0
};

class Probe {
public:
    static constexpr std::size_t capacity=128;
    struct Stamp { Tick revision=0, started=0; };
    struct Attempt { Tick revision=0, serial=0, started=0, admission=0, generation=0; };

    // UI thread mints exactly the current local typed ticket. Ordinary managed
    // turns close the control ticket, but don't clear their diagnostic window.
    void issueControl(Tick admission) {
        std::lock_guard<std::mutex> guard(lock_);
        control_=admission; usedControl_=false;
    }
    void closeControl() {
        std::lock_guard<std::mutex> guard(lock_);
        control_=0; usedControl_=false;
    }
    void reset() {
        std::lock_guard<std::mutex> guard(lock_);
        clearLocked();
        control_=0; usedControl_=false;
    }

    // Synchronous numeric control after the shell's one-use local admission.
    // 1=start, 2=stop, 3=validate show. No UI/OS calls inside this lock.
    bool control(Tick admission, int command, Tick frequency=0, const std::atomic<Tick>* currentAdmission=nullptr) {
        std::lock_guard<std::mutex> guard(lock_);
        if (!admission || control_!=admission || usedControl_ || (currentAdmission && currentAdmission->load()!=admission)) return false;
        if (command==3) return true;
        if (command!=1 && command!=2) return false;
        if (command==1 && (!frequency || revisions_==(std::numeric_limits<Tick>::max)())) return false;
        usedControl_=true;
        clearLocked();
        if (command==1) {
            frequency_=frequency;
            revision_.store(++revisions_,std::memory_order_release);
        }
        return true;
    }

    // This is the entire disabled reply-export hot path: a single atomic load,
    // a conditional branch, and an empty stamp. No timer/counter read or lock.
    template <class Clock> Stamp submission(Clock&& now) const {
        const auto revision=revision_.load(std::memory_order_acquire);
        if (!revision) return {};
        return {revision,now()};
    }

    // Call only AFTER the renderer's native current admission/generation gate.
    // First accepted answer update for this managed turn; local diagnostics,
    // guide panels and repeated streaming updates never add samples.
    Attempt accept(Stamp stamp, Tick admission, Tick generation) {
        if (!stamp.revision || !admission || !generation) return {};
        std::lock_guard<std::mutex> guard(lock_);
        if (stamp.revision!=revision_.load(std::memory_order_relaxed) ||
            admission<lastAdmission_ || (admission==lastAdmission_ && generation<=lastGeneration_) ||
            serial_==(std::numeric_limits<Tick>::max)()) return {};
        lastAdmission_=admission; lastGeneration_=generation;
        const auto serial=++serial_;
        const auto index=static_cast<std::size_t>((serial-1)%capacity);
        samples_[index]={false,0};
        retained_=std::min(capacity,retained_+1);
        return {stamp.revision,serial,stamp.started,admission,generation};
    }

    // The exact admitted submission may be measured once, only immediately
    // after UpdateLayeredWindow returns success. A stale/failed render remains
    // missing; subsequent redraws or later updates cannot backfill it.
    void success(Attempt attempt, Tick finished) {
        if (!attempt.revision || !attempt.serial || !attempt.started || finished<attempt.started) return;
        std::lock_guard<std::mutex> guard(lock_);
        if (attempt.revision!=revision_.load(std::memory_order_relaxed) ||
            attempt.serial!=serial_ || !frequency_) return;
        auto& sample=samples_[static_cast<std::size_t>((attempt.serial-1)%capacity)];
        if (sample.observed) return;
        sample={true,static_cast<double>(finished-attempt.started)*1000.0/static_cast<double>(frequency_)};
    }

    template <class Clock> void complete(Attempt attempt, Clock&& now) {
        if (attempt.revision && revision_.load(std::memory_order_acquire)==attempt.revision) success(attempt,now());
    }

    bool snapshot(Tick admission, Summary& out, const std::atomic<Tick>* currentAdmission=nullptr) const {
        std::lock_guard<std::mutex> guard(lock_);
        out={};
        if (!admission || admission!=control_ || (currentAdmission && currentAdmission->load()!=admission)) return false;
        out.enabled=revision_.load(std::memory_order_relaxed)!=0;
        out.retained=static_cast<std::uint32_t>(retained_);
        std::array<double,capacity> observed{};
        std::size_t count=0;
        for (const auto& sample:samples_) if (sample.observed) observed[count++]=sample.ms;
        out.observed=static_cast<std::uint32_t>(count);
        out.notObserved=out.retained-out.observed;
        if (count) {
            std::sort(observed.begin(),observed.begin()+count);
            out.p50Ms=observed[(count*50+99)/100-1];
            out.p95Ms=observed[(count*95+99)/100-1];
        }
        return true;
    }

private:
    struct Sample { bool observed=false; double ms=0; };
    void clearLocked() {
        revision_.store(0,std::memory_order_release);
        samples_={}; retained_=0; serial_=0; lastAdmission_=0; lastGeneration_=0; frequency_=0;
    }
    mutable std::mutex lock_;
    std::atomic<Tick> revision_{0};
    Tick revisions_=0, frequency_=0, serial_=0, lastAdmission_=0, lastGeneration_=0;
    Tick control_=0;
    bool usedControl_=false;
    std::array<Sample,capacity> samples_{};
    std::size_t retained_=0;
};
}
