// SPDX-License-Identifier: GPL-3.0-only
// Standalone pure C++20 unit tests for SteplessKbmMapper (no Win32 / Qt / SDL).
#include "veyra/remoteplay/SteplessKbmMapper.h"

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <iostream>
#include <limits>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

using namespace veyra::remoteplay;

namespace {

constexpr double kPi = 3.14159265358979323846;

constexpr HostTime ms(std::int64_t v) noexcept { return v * 10000; }

using TestFn = void (*)();
std::vector<std::pair<const char*, TestFn>>& registry() {
    static std::vector<std::pair<const char*, TestFn>> list;
    return list;
}

struct RegisterTest {
    RegisterTest(const char* name, TestFn fn) { registry().emplace_back(name, fn); }
};

#define KBM_TEST(name) \
    void test_##name(); \
    RegisterTest reg_##name(#name, test_##name); \
    void test_##name()

#define CHECK(expr) \
    do { \
        if (!(expr)) { \
            throw std::runtime_error(std::string(__FILE__) + ":" + std::to_string(__LINE__) + ": failed: " #expr); \
        } \
    } while (false)

double angleDiffDeg(double aRad, double bRad) {
    double d = std::fmod(std::abs(aRad - bRad), 2.0 * kPi);
    if (d > kPi) d = 2.0 * kPi - d;
    return d * 180.0 / kPi;
}

// 1. Radial anti-deadzone 360-degree direction fidelity (< 0.5 deg error).
KBM_TEST(radial_antideadzone_360_fidelity) {
    SteplessKbmConfig cfg = makeKbmPreset(KbmPresetId::Fps);
    cfg.sensitivityX = 1.0;
    cfg.sensitivityY = 1.0;
    cfg.antiDeadzone = 0.22;
    cfg.curveExponent = 0.85;
    cfg.emaAlpha = 1.0;
    cfg.maxSpeed = 2400.0;

    const double testAnglesDeg[] = {0.0, 15.0, 30.0, 45.0, 60.0, 90.0, 120.0, 135.0, 165.0, 180.0, 210.0, 225.0, 270.0, 300.0, 315.0, 345.0};
    for (const double deg : testAnglesDeg) {
        SteplessKbmMapper mapper(cfg);
        mapper.poll(ms(0));

        const double rad = deg * kPi / 180.0;
        // Moderate displacement so quantization of integer (dx, dy) stays accurate while still in sub-saturation range.
        const int dx = static_cast<int>(std::lround(std::cos(rad) * 4.0));
        const int dy = static_cast<int>(std::lround(std::sin(rad) * 4.0));
        if (dx == 0 && dy == 0) continue;

        mapper.onMouseMove(dx, dy, ms(4));
        const auto s = mapper.poll(ms(4));

        const double expectedRad = std::atan2(static_cast<double>(dy), static_cast<double>(dx));
        const double actualRad = std::atan2(static_cast<double>(s.rightY), static_cast<double>(s.rightX));
        const double errDeg = angleDiffDeg(expectedRad, actualRad);
        CHECK(errDeg < 0.5);

        const double mag = std::hypot(static_cast<double>(s.rightX), static_cast<double>(s.rightY)) / 32767.0;
        CHECK(mag >= cfg.antiDeadzone - 0.002);
        CHECK(mag <= 1.0001);
    }

    // Also verify fine micro-movement immediately clears radial anti-deadzone at 45 deg.
    SteplessKbmMapper micro(cfg);
    micro.poll(ms(0));
    micro.onMouseMove(1, 1, ms(4));
    const auto msState = micro.poll(ms(4));
    const double microMag = std::hypot(static_cast<double>(msState.rightX), static_cast<double>(msState.rightY)) / 32767.0;
    CHECK(microMag > cfg.antiDeadzone);
    CHECK(angleDiffDeg(kPi / 4.0, std::atan2(static_cast<double>(msState.rightY), static_cast<double>(msState.rightX))) < 0.5);
}

// 2. Response curve monotonicity, exponent behavior, and stick clamping [-32768, 32767].
KBM_TEST(response_curve_monotonicity_and_clamping) {
    for (const double exp : {0.30, 0.75, 1.00, 1.80, 3.00}) {
        const auto samples = sampleSteplessResponseCurve(0.15, exp, 64);
        CHECK(samples.size() == 65);
        CHECK(samples.front().first == 0.0 && samples.front().second == 0.0);
        CHECK(std::abs(samples.back().first - 1.0) < 1e-9 && std::abs(samples.back().second - 1.0) < 1e-9);
        for (std::size_t i = 1; i < samples.size(); ++i) {
            CHECK(samples[i].second >= samples[i - 1].second);
            CHECK(samples[i].second >= 0.15 - 1e-9);
            CHECK(samples[i].second <= 1.0 + 1e-9);
        }
    }

    // Sub-linear exponent (< 1) boosts low speeds above linear; super-linear (> 1) damps low speeds.
    const double midSub = evalSteplessResponseMagnitude(0.25, 0.10, 0.50);
    const double midLin = evalSteplessResponseMagnitude(0.25, 0.10, 1.00);
    const double midSup = evalSteplessResponseMagnitude(0.25, 0.10, 2.00);
    CHECK(midSub > midLin && midLin > midSup);

    // Extreme mouse deltas must never overflow int16_t or exceed [-32768, 32767].
    SteplessKbmConfig cfg = makeKbmPreset(KbmPresetId::Fps);
    cfg.sensitivityX = 10.0;
    cfg.sensitivityY = 10.0;
    cfg.emaAlpha = 1.0;
    SteplessKbmMapper mapper(cfg);
    mapper.poll(ms(0));
    mapper.onMouseMove(1000000, -1000000, ms(4));
    const auto s = mapper.poll(ms(4));
    CHECK(s.rightX >= -32768 && s.rightX <= 32767);
    CHECK(s.rightY >= -32768 && s.rightY <= 32767);
    const double diagMag = std::hypot(static_cast<double>(s.rightX), static_cast<double>(s.rightY)) / 32767.0;
    CHECK(std::abs(diagMag - 1.0) < 0.002);

    // Single-axis saturation hits exact 32767 / -32767.
    mapper.onMouseMove(-500000, 0, ms(8));
    const auto sLeft = mapper.poll(ms(8));
    CHECK(sLeft.rightX == -32767 && sLeft.rightY == 0);
    mapper.onMouseMove(500000, 0, ms(12));
    const auto sRight = mapper.poll(ms(12));
    CHECK(sRight.rightX == 32767 && sRight.rightY == 0);
}

// 3. Independent X/Y sensitivity and invertY.
KBM_TEST(independent_xy_sensitivity_and_invert_y) {
    SteplessKbmConfig cfg = makeKbmPreset(KbmPresetId::Fps);
    cfg.sensitivityX = 1.0;
    cfg.sensitivityY = 2.0;
    cfg.antiDeadzone = 0.0;
    cfg.curveExponent = 1.0;
    cfg.emaAlpha = 1.0;
    cfg.maxSpeed = 4000.0;
    cfg.invertY = false;

    SteplessKbmMapper mapper(cfg);
    mapper.poll(ms(0));
    mapper.onMouseMove(4, 4, ms(4));
    const auto normal = mapper.poll(ms(4));
    CHECK(normal.rightX > 0 && normal.rightY > 0);
    // Y sensitivity is 2x X sensitivity, so |rightY| should be ~2x |rightX|.
    CHECK(std::abs(static_cast<double>(normal.rightY) / static_cast<double>(normal.rightX) - 2.0) < 0.02);

    cfg.invertY = true;
    mapper.setConfig(cfg);
    mapper.onMouseMove(4, 4, ms(8));
    const auto inverted = mapper.poll(ms(8));
    CHECK(inverted.rightX == normal.rightX);
    CHECK(inverted.rightY == -normal.rightY);
}

// 4. ADS multiplier toggle and recovery.
KBM_TEST(ads_multiplier_toggle_and_recovery) {
    SteplessKbmConfig cfg = makeKbmPreset(KbmPresetId::Fps);
    cfg.sensitivityX = 1.0;
    cfg.sensitivityY = 1.0;
    cfg.antiDeadzone = 0.0;
    cfg.curveExponent = 1.0;
    cfg.emaAlpha = 1.0;
    cfg.maxSpeed = 4000.0;
    cfg.adsMultiplier = 0.40;

    SteplessKbmMapper mapper(cfg);
    mapper.poll(ms(0));

    // Hipfire
    mapper.onMouseMove(8, 0, ms(4));
    const auto hip = mapper.poll(ms(4));
    CHECK(hip.l2 == 0);
    CHECK(!mapper.diagnostics().adsActive);

    // Hold RMB (L2 = ADS)
    mapper.onMouseButton(3, true, ms(8));
    mapper.onMouseMove(8, 0, ms(8));
    const auto ads = mapper.poll(ms(8));
    CHECK(ads.l2 == 255);
    CHECK(mapper.diagnostics().adsActive);
    CHECK(std::abs(static_cast<double>(ads.rightX) / static_cast<double>(hip.rightX) - 0.40) < 0.02);

    // Release RMB -> recovers immediately
    mapper.onMouseButton(3, false, ms(12));
    mapper.onMouseMove(8, 0, ms(12));
    const auto recovered = mapper.poll(ms(12));
    CHECK(recovered.l2 == 0);
    CHECK(!mapper.diagnostics().adsActive);
    CHECK(recovered.rightX == hip.rightX);
}

// 5. EMA smoothing, 125Hz/500Hz/1000Hz dt normalization, and Zero-Coast Stop.
KBM_TEST(ema_dt_normalization_and_zero_coast_stop) {
    // 5a. EMA smoothing vs direct pass-through + strict Zero-Coast Stop.
    SteplessKbmConfig cfg = makeKbmPreset(KbmPresetId::Fps);
    cfg.sensitivityX = 1.0;
    cfg.antiDeadzone = 0.10;
    cfg.curveExponent = 1.0;
    cfg.maxSpeed = 4000.0;
    cfg.emaAlpha = 0.30;
    cfg.stopTimeoutMs = 10;

    SteplessKbmMapper mapper(cfg);
    mapper.poll(ms(0));
    mapper.onMouseMove(8, 0, ms(4));
    const auto t1 = mapper.poll(ms(4));
    mapper.onMouseMove(8, 0, ms(8));
    const auto t2 = mapper.poll(ms(8));
    mapper.onMouseMove(8, 0, ms(12));
    const auto t3 = mapper.poll(ms(12));
    // EMA monotonically ramps toward target velocity.
    CHECK(t1.rightX > 0 && t2.rightX > t1.rightX && t3.rightX > t2.rightX);

    // Mouse stops at t=12ms.
    // At t=16ms (elapsed 4ms < 10ms) and t=20ms (elapsed 8ms < 10ms): holds briefly for inter-packet tolerance.
    const auto hold1 = mapper.poll(ms(16));
    CHECK(hold1.rightX == t3.rightX);
    const auto hold2 = mapper.poll(ms(20));
    CHECK(hold2.rightX == t3.rightX);

    // At t=22ms (elapsed 10ms >= stopTimeoutMs): Zero-Coast Stop snaps strictly to (0, 0).
    const auto stopped = mapper.poll(ms(22));
    CHECK(stopped.rightX == 0 && stopped.rightY == 0);
    CHECK(mapper.diagnostics().smoothedVelocityX == 0.0 && mapper.diagnostics().smoothedVelocityY == 0.0);

    // 5b. 125Hz mouse (every 8ms) vs 1000Hz mouse (every 1ms) at identical physical speed (1000 counts/sec).
    SteplessKbmConfig rawCfg = cfg;
    rawCfg.emaAlpha = 1.0;
    rawCfg.antiDeadzone = 0.0;
    rawCfg.stopTimeoutMs = 12;

    SteplessKbmMapper m125(rawCfg);
    SteplessKbmMapper m1000(rawCfg);
    m125.poll(ms(0));
    m1000.poll(ms(0));

    // Feed 1000 counts/sec for 40ms.
    ControllerState last125{}, last1000{};
    for (int t = 4; t <= 40; t += 4) {
        // 1000Hz mouse: 1 count each ms -> 4 counts per 4ms poll.
        for (int k = 1; k <= 4; ++k) {
            m1000.onMouseMove(1, 0, ms(t - 4 + k));
        }
        // 125Hz mouse: 8 counts every 8ms.
        if (t % 8 == 0) {
            m125.onMouseMove(8, 0, ms(t));
        }
        last1000 = m1000.poll(ms(t));
        last125 = m125.poll(ms(t));
    }
    // Both 125Hz and 1000Hz mice converge to the exact same stick output at identical physical speed!
    CHECK(std::abs(last125.rightX - last1000.rightX) <= 2);
    CHECK(last125.rightX > 0);
}

// 6. On-foot left stick diagonal normalization, slow-walk modifier, opposite cancellation, wheel pulse.
KBM_TEST(left_stick_normalization_slow_walk_and_wheel) {
    SteplessKbmConfig cfg = makeKbmPreset(KbmPresetId::Fps);
    cfg.walkScale = 0.50;
    cfg.setBinding(KbmAction::Triangle, 1, kbm_key::MouseWheelUp);

    SteplessKbmMapper mapper(cfg);
    // W + D diagonal -> normalized to unit circle (leftY negative = up, leftX positive = right).
    mapper.onKey(kbm_key::W, false, true, ms(0));
    mapper.onKey(kbm_key::D, false, true, ms(0));
    const auto diag = mapper.poll(ms(4));
    CHECK(diag.leftX > 0 && diag.leftY < 0);
    const double diagLen = std::hypot(static_cast<double>(diag.leftX), static_cast<double>(diag.leftY)) / 32767.0;
    CHECK(std::abs(diagLen - 1.0) < 0.002);

    // Hold Left Alt (WalkSlow) -> scales left stick to 50%.
    mapper.onKey(kbm_key::LAlt, false, true, ms(8));
    const auto slow = mapper.poll(ms(8));
    CHECK(mapper.diagnostics().slowWalkActive);
    const double slowLen = std::hypot(static_cast<double>(slow.leftX), static_cast<double>(slow.leftY)) / 32767.0;
    CHECK(std::abs(slowLen - 0.50) < 0.002);

    // Opposite keys cancel out: A + D -> leftX == 0.
    mapper.onKey(kbm_key::A, false, true, ms(12));
    const auto cancel = mapper.poll(ms(12));
    CHECK(cancel.leftX == 0 && cancel.leftY < 0);

    // Release movement keys, test mouse wheel pulse & auto-expiration.
    mapper.resetInput();
    mapper.onMouseWheel(120, ms(20));
    const auto wheelActive = mapper.poll(ms(24));
    CHECK((wheelActive.buttons & ControllerState::Triangle) != 0);
    const auto wheelExpired = mapper.poll(ms(80));
    CHECK((wheelExpired.buttons & ControllerState::Triangle) == 0);
}

// 7. Vehicle mode toggle, W/S -> R2/L2, A/D smooth steering ramp, vehicle mouse aim/fire.
KBM_TEST(vehicle_mode_steering_ramp_and_controls) {
    SteplessKbmConfig cfg = makeKbmPreset(KbmPresetId::Vehicle);
    cfg.steeringRampRate = 5.0; // 200 ms to full lock
    cfg.vehicleMouseToBumpers = true;

    SteplessKbmMapper mapper(cfg);
    CHECK(!mapper.vehicleMode());

    // Press B -> toggles to Vehicle mode.
    const auto res = mapper.onKey(kbm_key::B, false, true, ms(0));
    CHECK(res == KbmKeyResult::ModeToggled);
    CHECK(mapper.vehicleMode());
    mapper.onKey(kbm_key::B, false, false, ms(4));

    // Hold W (throttle) + D (steer right) + RMB (aim) + LMB (fire).
    mapper.onKey(kbm_key::W, false, true, ms(4));
    mapper.onKey(kbm_key::D, false, true, ms(4));
    mapper.onMouseButton(3, true, ms(4));
    mapper.onMouseButton(1, true, ms(4));

    std::int16_t prevSteer = 0;
    for (int i = 1; i <= 10; ++i) {
        const auto s = mapper.poll(ms(4 + i * 4)); // 4ms steps -> 40ms total
        CHECK(s.r2 == 255);
        CHECK(s.l2 == 0);
        CHECK(s.leftY == 0);
        CHECK((s.buttons & ControllerState::L1) != 0);
        CHECK((s.buttons & ControllerState::R1) != 0);
        CHECK(s.leftX > prevSteer);
        CHECK(s.leftX < 32767); // still ramping smoothly, not instant snap
        prevSteer = s.leftX;
    }

    // Continue holding D until full lock (~200ms).
    ControllerState fullLock{};
    for (int i = 11; i <= 60; ++i) {
        fullLock = mapper.poll(ms(4 + i * 4));
    }
    CHECK(fullLock.leftX == 32767);

    // Release D -> smoothly returns to 0.
    mapper.onKey(kbm_key::D, false, false, ms(248));
    const auto midReturn = mapper.poll(ms(268));
    CHECK(midReturn.leftX > 0 && midReturn.leftX < 32767);
    ControllerState centered{};
    for (int i = 1; i <= 50; ++i) {
        centered = mapper.poll(ms(268 + i * 4));
    }
    CHECK(centered.leftX == 0);

    // Switch W->S: brake = L2, throttle = 0.
    mapper.onKey(kbm_key::W, false, false, ms(472));
    mapper.onKey(kbm_key::S, false, true, ms(472));
    const auto brake = mapper.poll(ms(476));
    CHECK(brake.l2 == 255 && brake.r2 == 0);

    // Press B again -> back to On-Foot mode.
    CHECK(mapper.onKey(kbm_key::B, false, true, ms(480)) == KbmKeyResult::ModeToggled);
    CHECK(!mapper.vehicleMode());
}

// 8. Emergency release chord Ctrl+Alt+Shift+Z anti-leak, Alt+Tab anti-leak, and F8 toggle.
KBM_TEST(hotkeys_and_modifier_anti_leak) {
    SteplessKbmConfig cfg = makeKbmPreset(KbmPresetId::Fps);
    // In FPS preset: LCtrl = Circle, LShift = L3, LAlt = WalkSlow, Tab = Touchpad.
    SteplessKbmMapper mapper(cfg);

    // Hold Ctrl + Alt + Shift simultaneously -> emergency chord active, none of Circle/L3/WalkSlow leak!
    mapper.onKey(kbm_key::LCtrl, false, true, ms(0));
    mapper.onKey(kbm_key::LAlt, false, true, ms(4));
    mapper.onKey(kbm_key::LShift, false, true, ms(8));
    const auto chorded = mapper.poll(ms(8));
    CHECK(mapper.diagnostics().emergencyChordActive);
    CHECK((chorded.buttons & ControllerState::Circle) == 0);
    CHECK((chorded.buttons & ControllerState::L3) == 0);
    CHECK(!mapper.diagnostics().slowWalkActive);

    // Press Z while Ctrl+Alt+Shift held -> EmergencyReleaseRequested + all state cleared.
    const auto zRes = mapper.onKey(kbm_key::Z, false, true, ms(12));
    CHECK(zRes == KbmKeyResult::EmergencyReleaseRequested);
    const auto afterRelease = mapper.poll(ms(16));
    CHECK(afterRelease.buttons == 0 && afterRelease.leftX == 0 && afterRelease.leftY == 0 &&
          afterRelease.rightX == 0 && afterRelease.rightY == 0 && afterRelease.l2 == 0 && afterRelease.r2 == 0);
    // Matching Z key-up is cleanly consumed.
    CHECK(mapper.onKey(kbm_key::Z, false, false, ms(20)) == KbmKeyResult::Consumed);

    // Alt+Tab must NOT trigger Touchpad.
    mapper.onKey(kbm_key::LAlt, false, true, ms(24));
    mapper.onKey(kbm_key::Tab, false, true, ms(28));
    const auto altTab = mapper.poll(ms(28));
    CHECK((altTab.buttons & ControllerState::Touchpad) == 0);
    mapper.resetInput();

    // Standalone Tab DOES trigger Touchpad.
    mapper.onKey(kbm_key::Tab, false, true, ms(32));
    const auto tabOnly = mapper.poll(ms(32));
    CHECK((tabOnly.buttons & ControllerState::Touchpad) != 0);

    // Press F8 -> ToggleCaptureRequested + resets held keys.
    CHECK(mapper.onKey(kbm_key::F8, false, true, ms(36)) == KbmKeyResult::ToggleCaptureRequested);
    const auto afterF8 = mapper.poll(ms(40));
    CHECK(afterF8.buttons == 0);
    // Auto-repeat F8 while held does not re-trigger.
    CHECK(mapper.onKey(kbm_key::F8, false, true, ms(44)) == KbmKeyResult::Consumed);
    // Key-up clears latch so next press triggers again.
    CHECK(mapper.onKey(kbm_key::F8, false, false, ms(48)) == KbmKeyResult::Consumed);
    CHECK(mapper.onKey(kbm_key::F8, false, true, ms(52)) == KbmKeyResult::ToggleCaptureRequested);
}

// 9. Coexistence merge with physical DualSense gamepad.
KBM_TEST(physical_gamepad_merge_coexistence) {
    ControllerState pad{};
    pad.inputActive = true;
    pad.buttons = ControllerState::Cross;
    pad.l2 = 100;
    pad.leftX = 5000;
    pad.rightX = 1200;
    pad.motionValid = true;
    pad.gyro = {0.1f, -0.2f, 0.3f};
    pad.touches[0] = {1, 500, 300};

    ControllerState kbm{};
    kbm.inputActive = true;
    kbm.buttons = ControllerState::Square;
    kbm.r2 = 255;
    kbm.l2 = 255;
    kbm.rightX = 24000;
    kbm.rightY = -8000;

    const auto merged = SteplessKbmMapper::merge(pad, kbm);
    CHECK(merged.inputActive);
    CHECK((merged.buttons & ControllerState::Cross) != 0);
    CHECK((merged.buttons & ControllerState::Square) != 0);
    CHECK(merged.l2 == 255 && merged.r2 == 255);
    // Left stick stays with pad (KBM left stick is 0); right stick goes to KBM (larger magnitude).
    CHECK(merged.leftX == 5000 && merged.leftY == 0);
    CHECK(merged.rightX == 24000 && merged.rightY == -8000);
    // DualSense gyro & touch telemetry preserved verbatim.
    CHECK(merged.motionValid && merged.gyro[0] == 0.1f && merged.touches[0].id == 1 && merged.touches[0].x == 500);

    // Inactive KBM leaves pad completely untouched.
    ControllerState inactiveKbm{};
    CHECK(SteplessKbmMapper::merge(pad, inactiveKbm) == pad);
}

// 10. All 3 presets, conflict-free rebinding, and JSON round-trip consistency.
KBM_TEST(presets_rebinding_and_json_roundtrip) {
    for (const auto id : {KbmPresetId::Fps, KbmPresetId::Tps, KbmPresetId::Vehicle}) {
        const auto preset = makeKbmPreset(id);
        CHECK(preset.preset == kbmPresetIdString(id));
        const std::string json = serializeKbmConfigJson(preset);
        std::string err;
        const auto parsed = deserializeKbmConfigJson(json, &err);
        CHECK(parsed.has_value());
        CHECK(*parsed == preset);
    }

    // Verify FPS preset defaults match spec.
    const auto fps = makeKbmPreset(KbmPresetId::Fps);
    CHECK(fps.binding(KbmAction::MoveUp).primary == kbm_key::W);
    CHECK(fps.binding(KbmAction::L3).primary == kbm_key::LShift);
    CHECK(fps.binding(KbmAction::WalkSlow).primary == kbm_key::LAlt);
    CHECK(fps.binding(KbmAction::Cross).primary == kbm_key::Space);
    CHECK(fps.binding(KbmAction::Circle).primary == kbm_key::LCtrl);
    CHECK(fps.binding(KbmAction::Circle).secondary == kbm_key::C);
    CHECK(fps.binding(KbmAction::R2).primary == kbm_key::MouseLeft);
    CHECK(fps.binding(KbmAction::L2).primary == kbm_key::MouseRight);
    CHECK(fps.binding(KbmAction::ToggleMode).primary == kbm_key::B);
    CHECK(fps.toggleCaptureKey == kbm_key::F8);

    // Conflict-free rebinding: binding Space to Square automatically clears Cross.primary.
    auto custom = fps;
    custom.preset = "custom";
    custom.sensitivityX = 2.75;
    custom.sensitivityY = 1.85;
    custom.invertY = true;
    custom.antiDeadzone = 0.28;
    custom.curveExponent = 1.45;
    custom.adsMultiplier = 0.55;
    custom.emaAlpha = 0.42;
    custom.stopTimeoutMs = 16;
    custom.walkScale = 0.45;
    custom.steeringRampRate = 8.5;
    custom.vehicleMouseToBumpers = false;
    custom.toggleCaptureKey = kbm_key::F9;
    custom.setBinding(KbmAction::Square, 0, kbm_key::Space);
    CHECK(custom.binding(KbmAction::Square).primary == kbm_key::Space);
    CHECK(custom.binding(KbmAction::Cross).primary == kKeyUnbound);

    const std::string customJson = serializeKbmConfigJson(custom);
    const auto restored = deserializeKbmConfigJson(customJson);
    CHECK(restored.has_value());
    CHECK(*restored == custom);

    // Out-of-range values are safely clamped on deserialize; malformed JSON is rejected.
    const auto clamped = deserializeKbmConfigJson(
        R"({"version":1,"sensitivityX":999.0,"antiDeadzone":0.95,"curveExponent":0.01,"stopTimeoutMs":100})");
    CHECK(clamped.has_value());
    CHECK(clamped->sensitivityX == SteplessKbmConfig::kMaxSensitivity);
    CHECK(clamped->antiDeadzone == SteplessKbmConfig::kMaxAntiDeadzone);
    CHECK(clamped->curveExponent == SteplessKbmConfig::kMinCurveExponent);
    CHECK(clamped->stopTimeoutMs == SteplessKbmConfig::kMaxStopTimeoutMs);

    CHECK(!deserializeKbmConfigJson("").has_value());
    CHECK(!deserializeKbmConfigJson("{bad json").has_value());
    CHECK(!deserializeKbmConfigJson(R"({"version":99})").has_value());
    CHECK(!deserializeKbmConfigJson(R"({"version":1,"sensitivityX":"nope"})").has_value());
    CHECK(!deserializeKbmConfigJson(R"json({"version":1}) trailing)json").has_value());

    // NaN/Inf sanitization safety.
    SteplessKbmConfig dirty = fps;
    dirty.sensitivityX = std::numeric_limits<double>::quiet_NaN();
    dirty.curveExponent = std::numeric_limits<double>::infinity();
    const auto clean = dirty.sanitized();
    CHECK(std::isfinite(clean.sensitivityX) && clean.sensitivityX >= SteplessKbmConfig::kMinSensitivity);
    CHECK(std::isfinite(clean.curveExponent) && clean.curveExponent >= SteplessKbmConfig::kMinCurveExponent);
}

} // namespace

int main() {
    int passed = 0;
    int failed = 0;
    for (const auto& [name, fn] : registry()) {
        try {
            fn();
            std::printf("PASS %s\n", name);
            ++passed;
        } catch (const std::exception& e) {
            std::printf("FAIL %s: %s\n", name, e.what());
            ++failed;
        }
    }
    std::printf("SteplessKbmMapperTests: %d passed, %d failed\n", passed, failed);
    return failed ? EXIT_FAILURE : EXIT_SUCCESS;
}
