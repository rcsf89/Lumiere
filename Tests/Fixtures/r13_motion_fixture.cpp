#include "../../Sources/CWinNative/lumiere_motion.hpp"
#include <cmath>
#include <iostream>
#include <limits>

int main() {
    using namespace lumiere_motion;
    int assertions = 0;
#define TEST(x) do { if (!(x)) { std::cerr << "FAIL " << __LINE__ << ": " #x "\n"; return 1; } ++assertions; } while (0)
    const auto near = [](double a, double b, double eps = 1e-3) {
        return std::abs(a - b) < eps;
    };

    // Endpoints are exact and out-of-range input clamps to the static
    // final state, including NaN.
    for (const CubicBezier curve : {kEaseOut, kEaseInOut, kEaseIn, kLinear}) {
        TEST(curve(0.0) == 0.0);
        TEST(curve(1.0) == 1.0);
        TEST(curve(-0.5) == 0.0);
        TEST(curve(1.5) == 1.0);
        TEST(curve(std::numeric_limits<double>::quiet_NaN()) == 0.0);
        // Monotonic non-decreasing across the whole domain.
        double prev = 0.0;
        for (int i = 0; i <= 100; ++i) {
            const double v = curve(i / 100.0);
            TEST(v >= prev - 1e-9 && v >= 0.0 && v <= 1.0);
            prev = v;
        }
    }

    // Known CSS values: ease-in-out is symmetric through (0.5, 0.5);
    // the Motion easeOut token is already past 0.9 at half time.
    TEST(near(kEaseInOut(0.5), 0.5));
    TEST(kEaseOut(0.5) > 0.9);
    TEST(kEaseIn(0.5) < 0.2);
    TEST(near(kLinear(0.37), 0.37));
    // CSS "ease" reference point.
    TEST(near(CubicBezier{0.25, 0.1, 0.25, 1.0}(0.5), 0.8024, 1e-3));

    // Absolute-time progress: late ticks land on the final state,
    // zero duration and a backwards clock never produce negatives.
    TEST(progress(1000, 1000, 200) == 0.0);
    TEST(near(progress(1100, 1000, 200), 0.5));
    TEST(progress(5000, 1000, 200) == 1.0);
    TEST(progress(1000, 1000, 0) == 1.0);
    TEST(progress(900, 1000, 200) == 0.0);
    TEST(near(easedProgress(kEaseInOut, 1100, 1000, 200), 0.5));

    TEST(clamp01(-1.0) == 0.0 && clamp01(2.0) == 1.0);
    TEST(near(lerp(10.0, 20.0, 0.25), 12.5));
    TEST(alphaByte(0.0) == 0 && alphaByte(1.0) == 255);
    TEST(alphaByte(2.0) == 255 && alphaByte(-1.0) == 0);

    // Spring converges to the target without meaningful overshoot at
    // the default near-critical damping, and settles so timers stop.
    Spring spring;
    double peak = 0.0;
    for (int i = 0; i < 600; ++i) {
        spring.step(1.0, 1.0 / 60.0);
        peak = (std::max)(peak, spring.value);
    }
    TEST(spring.settled(1.0));
    TEST(peak < 1.05);
    // A hitch-sized dt is clamped, not integrated raw.
    Spring hitched;
    hitched.step(1.0, 5.0);
    TEST(hitched.value > 0.0 && hitched.value < 1.0);
    hitched.snap(1.0);
    TEST(hitched.value == 1.0 && hitched.velocity == 0.0);

    // NaN never reaches a cast or poisons the spring.
    const double nan = std::numeric_limits<double>::quiet_NaN();
    TEST(clamp01(nan) == 0.0 && alphaByte(nan) == 0);
    TEST(near(lerp(10.0, 20.0, nan), 10.0));
    Spring poisoned;
    poisoned.step(nan, 1.0 / 60.0);
    TEST(poisoned.value == 0.0 && poisoned.velocity == 0.0);

    // Pulse envelope: endpoints exactly 0, continuous between ticks.
    TEST(pulseEnvelope(0, 8) == 0.0 && pulseEnvelope(8, 8) == 0.0);
    TEST(pulseEnvelope(3, 0) == 0.0);
    double prevPulse = 0.0;
    for (unsigned int phase = 0; phase <= 8; ++phase) {
        const double v = pulseEnvelope(phase, 8);
        TEST(std::abs(v - prevPulse) < 0.55);
        prevPulse = v;
    }
    TEST(pulseEnvelope(4, 8) > 0.99);


    // --- Garu review item 4: extreme cubic-bezier curves. ---

    // x control points clamp in the constructor, including infinities
    // and NaN (NaN must not slip through both comparisons), and a
    // clamped curve is identical to the explicitly clamped one.
    const double inf = std::numeric_limits<double>::infinity();
    TEST((CubicBezier{-2.0, 0.0, 3.0, 1.0}.x1 == 0.0));
    TEST((CubicBezier{-2.0, 0.0, 3.0, 1.0}.x2 == 1.0));
    TEST((CubicBezier{-inf, 0.0, inf, 1.0}.x1 == 0.0));
    TEST((CubicBezier{-inf, 0.0, inf, 1.0}.x2 == 1.0));
    TEST((CubicBezier{nan, 0.0, nan, 1.0}.x1 == 0.0));
    TEST((CubicBezier{nan, 0.0, nan, 1.0}.x2 == 0.0));
    const CubicBezier clamped{-5.0, 0.2, 5.0, 0.8};
    const CubicBezier explicitClamp{0.0, 0.2, 1.0, 0.8};
    for (int i = 0; i <= 20; ++i) {
        TEST(clamped(i / 20.0) == explicitClamp(i / 20.0));
    }

    // y may overshoot (anticipation / back-out) while endpoints stay
    // exact, and alphaByte clamps the overshoot instead of wrapping.
    const CubicBezier backOut{0.34, 1.56, 0.64, 1.0};
    TEST(backOut(0.0) == 0.0 && backOut(1.0) == 1.0);
    TEST(backOut(0.5) > 1.05);
    TEST(alphaByte(backOut(0.5)) == 255);
    const CubicBezier anticipation{0.36, 0.0, 0.66, -0.56};
    TEST(anticipation(0.0) == 0.0 && anticipation(1.0) == 1.0);
    TEST(anticipation(0.5) < -0.05);
    TEST(alphaByte(anticipation(0.5)) == 0);
    const CubicBezier overshootBoth{0.68, -0.55, 0.27, 1.55};
    TEST(overshootBoth(0.25) < 0.0 && overshootBoth(0.75) > 1.0);
    // Extreme finite y stays finite across the domain.
    const CubicBezier wildY{0.5, 10.0, 0.5, -10.0};
    for (int i = 0; i <= 100; ++i) {
        TEST(std::isfinite(wildY(i / 100.0)));
    }

    // Near-vertical ends (dx/dt == 0 at an endpoint) and a flat
    // middle (dx/dt == 0 at t == 0.5) still solve accurately:
    // x1 == x2 == 0 gives x == t^3, so x == 0.001 is t == 0.1.
    const CubicBezier verticalStart{0.0, 0.2, 0.0, 0.8};
    const CubicBezier verticalEnd{1.0, 0.2, 1.0, 0.8};
    TEST(near(verticalStart(0.001), verticalStart.sampleY(0.1), 1e-6));
    TEST(near(verticalEnd(0.999), verticalEnd.sampleY(0.9), 1e-6));
    const CubicBezier flatMiddle{1.0, 0.0, 0.0, 1.0};
    TEST(flatMiddle(0.5) == 0.5);
    for (int i = 0; i <= 20; ++i) {
        const double x = i / 20.0;
        TEST(near(flatMiddle(x) + flatMiddle(1.0 - x), 1.0, 1e-9));
    }
    // Parametric inverse accuracy across the extreme set, and sampleX
    // monotonicity (the property the bisection fallback relies on).
    for (const CubicBezier curve :
         {backOut, anticipation, overshootBoth, verticalStart, verticalEnd,
          flatMiddle, wildY, clamped}) {
        double prevX = 0.0;
        for (int i = 0; i <= 100; ++i) {
            const double t = i / 100.0;
            TEST(curve.sampleX(t) >= prevX - 1e-12);
            prevX = curve.sampleX(t);
            TEST(near(curve(curve.sampleX(t)), curve.sampleY(t), 1e-6));
        }
    }

    // --- Garu review item 5: Spring convergence and dt extremes. ---

    // Sustained hitch-sized ticks (the 64 ms clamp, ~15 fps) converge
    // instead of diverging: regression test for single-step
    // integration, where damping * dt > 1 blew up.
    Spring slowTicks;
    double slowPeak = 0.0;
    for (int i = 0; i < 200; ++i) {
        slowTicks.step(1.0, 0.064);
        slowPeak = (std::max)(slowPeak, slowTicks.value);
        TEST(std::isfinite(slowTicks.value));
    }
    TEST(slowTicks.settled(1.0) && slowPeak < 1.05);
    // A hitch dt is clamped to exactly the 64 ms step; non-finite,
    // zero and negative dt are no-ops, as are non-finite parameters.
    Spring hitchA, hitchB;
    hitchA.step(1.0, 5.0);
    hitchB.step(1.0, 0.064);
    TEST(hitchA.value == hitchB.value && hitchA.velocity == hitchB.velocity);
    for (const double badDt : {0.0, -1.0, nan, inf, -inf}) {
        Spring untouched;
        untouched.step(1.0, badDt);
        TEST(untouched.value == 0.0 && untouched.velocity == 0.0);
    }
    Spring badTarget;
    badTarget.step(inf, 1.0 / 60.0);
    TEST(badTarget.value == 0.0 && badTarget.velocity == 0.0);
    Spring badStiffness;
    badStiffness.stiffness = nan;
    badStiffness.step(1.0, 1.0 / 60.0);
    TEST(badStiffness.value == 0.0 && badStiffness.velocity == 0.0);
    Spring badDamping;
    badDamping.damping = inf;
    badDamping.step(1.0, 1.0 / 60.0);
    TEST(badDamping.value == 0.0 && badDamping.velocity == 0.0);
    // Tiny dt moves a tiny, finite amount in the right direction.
    Spring tinyDt;
    tinyDt.step(1.0, 1e-9);
    TEST(tinyDt.value >= 0.0 && tinyDt.value < 1e-9 && tinyDt.velocity > 0.0);

    // Frame-rate independence: the same simulated duration at
    // different tick rates lands in the same place.
    double rateValues[4];
    const double rates[4] = {1.0 / 25.0, 1.0 / 50.0, 1.0 / 100.0, 1.0 / 200.0};
    for (int r = 0; r < 4; ++r) {
        Spring atRate;
        const int steps = static_cast<int>(0.24 / rates[r] + 0.5);
        for (int i = 0; i < steps; ++i) atRate.step(1.0, rates[r]);
        rateValues[r] = atRate.value;
    }
    for (int r = 1; r < 4; ++r) {
        TEST(near(rateValues[r], rateValues[0], 0.01));
    }

    // Underdamped: real overshoot and repeated target crossings, but
    // still settles. Overdamped: monotonic, no overshoot, slower
    // than the default. Undamped: bounded oscillation, never settles.
    Spring under;
    under.damping = 5.0;
    double underPeak = 0.0;
    int crossings = 0;
    double prevSign = -1.0;
    for (int i = 0; i < 1200; ++i) {
        under.step(1.0, 1.0 / 60.0);
        underPeak = (std::max)(underPeak, under.value);
        const double sign = under.value > 1.0 ? 1.0 : -1.0;
        if (sign != prevSign) ++crossings;
        prevSign = sign;
    }
    TEST(underPeak > 1.4 && crossings >= 3 && under.settled(1.0));

    Spring over;
    over.damping = 60.0;
    double overPrev = 0.0;
    int overSettle = -1, defaultSettle = -1;
    Spring defaultSpring;
    for (int i = 0; i < 1200; ++i) {
        over.step(1.0, 1.0 / 60.0);
        TEST(over.value >= overPrev - 1e-12 && over.value <= 1.0);
        overPrev = over.value;
        if (overSettle < 0 && over.settled(1.0)) overSettle = i;
        defaultSpring.step(1.0, 1.0 / 60.0);
        if (defaultSettle < 0 && defaultSpring.settled(1.0)) defaultSettle = i;
    }
    TEST(over.settled(1.0) && overSettle > defaultSettle && defaultSettle > 0);

    Spring undamped;
    undamped.damping = 0.0;
    double undampedPeak = 0.0, undampedTrough = 0.0;
    for (int i = 0; i < 600; ++i) {
        undamped.step(1.0, 1.0 / 60.0);
        undampedPeak = (std::max)(undampedPeak, undamped.value);
        undampedTrough = (std::min)(undampedTrough, undamped.value);
    }
    TEST(undampedPeak > 1.9 && undampedPeak < 2.1);
    TEST(undampedTrough > -0.1 && !undamped.settled(1.0));

    // A stiff spring stays stable and settles at 60 fps and at
    // hitch-sized ticks (substepping, not luck).
    for (const double dt : {1.0 / 60.0, 0.064}) {
        Spring stiff;
        stiff.stiffness = 10000.0;
        stiff.damping = 200.0;  // near-critical for stiffness 10000
        double stiffPeak = 0.0;
        for (int i = 0; i < 600; ++i) {
            stiff.step(1.0, dt);
            stiffPeak = (std::max)(stiffPeak, stiff.value);
            TEST(std::isfinite(stiff.value) && std::isfinite(stiff.velocity));
        }
        TEST(stiff.settled(1.0) && stiffPeak < 1.05);
    }

    // Zero stiffness: no pull toward the target; an initial velocity
    // decays under damping and stops short.
    Spring noPull;
    noPull.stiffness = 0.0;
    for (int i = 0; i < 600; ++i) noPull.step(1.0, 1.0 / 60.0);
    TEST(noPull.value == 0.0 && !noPull.settled(1.0));
    Spring kicked;
    kicked.stiffness = 0.0;
    kicked.velocity = 5.0;
    for (int i = 0; i < 600; ++i) kicked.step(1.0, 1.0 / 60.0);
    TEST(kicked.value > 0.1 && kicked.value < 0.25);
    TEST(std::abs(kicked.velocity) < 1e-9);

    // Negative and large targets, retargeting mid-flight, and an
    // initial velocity kick away from rest all settle on target.
    Spring negative;
    double negativeTrough = 0.0;
    for (int i = 0; i < 600; ++i) {
        negative.step(-3.0, 1.0 / 60.0);
        negativeTrough = (std::min)(negativeTrough, negative.value);
    }
    TEST(negative.settled(-3.0) && negativeTrough > -3.05);
    Spring large;
    for (int i = 0; i < 600; ++i) large.step(1e6, 1.0 / 60.0);
    TEST(large.settled(1e6) && near(large.value, 1e6, 1.0));
    Spring retarget;
    for (int i = 0; i < 30; ++i) retarget.step(1.0, 1.0 / 60.0);
    TEST(retarget.value > 0.5);
    for (int i = 0; i < 600; ++i) retarget.step(0.0, 1.0 / 60.0);
    TEST(retarget.settled(0.0));
    Spring flung;
    flung.velocity = 10.0;
    double flungPeak = 0.0;
    for (int i = 0; i < 600; ++i) {
        flung.step(0.0, 1.0 / 60.0);
        flungPeak = (std::max)(flungPeak, flung.value);
    }
    TEST(flungPeak > 0.2 && flung.settled(0.0));
    // settled() honours a caller epsilon.
    Spring almost;
    almost.snap(1.0);
    almost.value = 1.05;
    TEST(!almost.settled(1.0) && almost.settled(1.0, 0.1));

    // Negative stiffness/damping clamp to zero instead of diverging:
    // negative stiffness = no pull, negative damping = undamped.
    Spring negStiffness;
    negStiffness.stiffness = -170.0;
    for (int i = 0; i < 600; ++i) negStiffness.step(1.0, 1.0 / 60.0);
    TEST(negStiffness.value == 0.0 && negStiffness.velocity == 0.0);
    Spring negDamping, zeroDamping;
    negDamping.damping = -26.0;
    zeroDamping.damping = 0.0;
    double negPeak = 0.0;
    for (int i = 0; i < 600; ++i) {
        negDamping.step(1.0, 1.0 / 60.0);
        zeroDamping.step(1.0, 1.0 / 60.0);
        negPeak = (std::max)(negPeak, negDamping.value);
        TEST(std::isfinite(negDamping.value) && std::isfinite(negDamping.velocity));
        TEST(negDamping.value == zeroDamping.value &&
             negDamping.velocity == zeroDamping.velocity);
    }
    TEST(negPeak > 1.9 && negPeak < 2.1);  // bounded oscillation, no energy gain
    Spring bothNegative;
    bothNegative.stiffness = -10000.0;
    bothNegative.damping = -200.0;
    bothNegative.velocity = 1.0;
    for (int i = 0; i < 600; ++i) bothNegative.step(1.0, 0.064);
    TEST(std::isfinite(bothNegative.value) && bothNegative.velocity == 1.0);
    TEST(near(bothNegative.value, 600 * 0.064, 1e-9));  // coasts, never accelerates

    std::cout << "r13_motion_fixture: " << assertions << " assertions passed\n";
    return 0;
}
