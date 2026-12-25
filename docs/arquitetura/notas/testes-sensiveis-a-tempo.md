# Tests independent of machine speed

CI runners are slow and variable. Absolute deadlines and fixed `sleep` calls repeatedly caused intermittent failures (December 2026). The resulting rules:

## Waiting and event order

- Use an injectable or manual clock, latch, or continuation. Never “sleep for X ms and assume the task got there”: to cancel midway through a drag, the fake parks at the exact call, the test cancels, and only then releases it.
- Use generous time limits (seconds) only to protect against hangs.
- Do not block a cooperative pool thread with a semaphore: on a runner with few cores, the awaited task may never be scheduled.
- In an `@MainActor` test, bound the wait by main actor **turns**, not wall time. Another test can hold the main thread for seconds (measured: 3.1 s), allowing the deadline to expire without the condition ever running.
- Large fixtures matter too: assembling a 96 MB file byte by byte took 13 s under load and looked like a hang.
- Two runs using the same `--scratch-path` stall waiting for the SwiftPM lock.

## Performance: ratios, not ceilings

- Measure two or more interleaved scales and compare the ratio (linear grows ~2× per doubling; quadratic, ~4×). Example: less than 3× per doubling and less than 8× for a 4× jump.
- Do not use an absolute floor as the ceiling (`max(pequena * 15, 500 ms)` would pass a quadratic mutant). The only acceptable floor is in the denominator (1 ms).
- For pure CPU work, measure thread CPU time (`CLOCK_THREAD_CPUTIME_ID`) on a `Thread` with `.userInteractive` QoS. On Apple Silicon an efficiency core takes about twice as long as a performance core, making timings bimodal.
- Verify each performance test with a deliberately quadratic mutation.

## Product defect found this way

Under load, the Jev timeout test failed in 29 of 50 suites because two 300 ms timers raced: when `URLSession` won, `URLError.timedOut` became “servidor inacessível”. The provider now converts it to `LumiereError.timeout`.
