// Internal to the Windows playback bridge. Swift async calls can resume on
// different pool threads; WASAPI creation, rendering, reset and COM release
// must stay on the owning apartment. One synchronous request at a time.
#pragma once
#include <condition_variable>
#include <functional>
#include <future>
#include <mutex>
#include <memory>
#include <thread>
#include <type_traits>
#include <utility>

class LumiereRenderLane {
    std::mutex clientMutex, mutex;
    std::condition_variable changed;
    std::function<void()> job;
    bool ending = false;
    std::thread owner;
    void loop() {
        for (;;) {
            std::function<void()> next;
            {
                std::unique_lock<std::mutex> lock(mutex);
                changed.wait(lock, [&]{ return ending || bool(job); });
                if (!job) return;
                next = std::move(job);
                job = nullptr;
            }
            next();
        }
    }
public:
    LumiereRenderLane() : owner([this]{ loop(); }) {}
    LumiereRenderLane(const LumiereRenderLane&) = delete;
    LumiereRenderLane& operator=(const LumiereRenderLane&) = delete;
    ~LumiereRenderLane() {
        {
            std::lock_guard<std::mutex> lock(mutex);
            ending = true;
        }
        changed.notify_one();
        if (owner.joinable()) owner.join();
    }
    template<typename F>
    auto invoke(F&& work) -> std::invoke_result_t<F&> {
        using R = std::invoke_result_t<F&>;
        std::lock_guard<std::mutex> serial(clientMutex);
        // Keep the callable alive until the owner's invocation has fully
        // returned, including after future.get() has unblocked the caller.
        auto task = std::make_shared<std::packaged_task<R()>>(std::forward<F>(work));
        auto done = task->get_future();
        {
            std::lock_guard<std::mutex> lock(mutex);
            job = [task]{ (*task)(); };
        }
        changed.notify_one();
        return done.get();
    }
};
