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
    cfg.axialDeadzone = 0.0;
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

    // Single-axis saturation hits exact 32767 / -32767 (reset prior diagonal carry-over first).
    mapper.resetInput();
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
    cfg.axialDeadzone = 0.0;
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
    cfg.axialDeadzone = 0.0;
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
    // Stationary start frame fires immediately without alphaEff decay; subsequent speed step-up ramps via EMA.
    mapper.onMouseMove(4, 0, ms(4));
    const auto t1 = mapper.poll(ms(4));
    mapper.onMouseMove(12, 0, ms(8));
    const auto t2 = mapper.poll(ms(8));
    mapper.onMouseMove(12, 0, ms(12));
    const auto t3 = mapper.poll(ms(12));
    // EMA monotonically ramps toward higher target velocity after mid-motion step-up.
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

// 8. Emergency release chord Ctrl+Alt+Shift+Z anti-leak, Alt+Tab anti-leak, F6 toggle, and F1 cheatsheet.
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

    // Press F1 (default cheatsheet hotkey) -> CheatsheetToggleRequested WITHOUT clearing held keys!
    CHECK(mapper.onKey(kbm_key::F1, false, true, ms(34)) == KbmKeyResult::CheatsheetToggleRequested);
    const auto afterF1 = mapper.poll(ms(35));
    CHECK((afterF1.buttons & ControllerState::Touchpad) != 0);
    // Auto-repeat F1 while held does not re-trigger; key-up clears latch.
    CHECK(mapper.onKey(kbm_key::F1, false, true, ms(35)) == KbmKeyResult::Consumed);
    CHECK(mapper.onKey(kbm_key::F1, false, false, ms(35)) == KbmKeyResult::Consumed);

    // Press F6 (default toggle capture hotkey) -> ToggleCaptureRequested + resets held keys.
    CHECK(mapper.onKey(kbm_key::F6, false, true, ms(36)) == KbmKeyResult::ToggleCaptureRequested);
    const auto afterF6 = mapper.poll(ms(40));
    CHECK(afterF6.buttons == 0);
    // Auto-repeat F6 while held does not re-trigger.
    CHECK(mapper.onKey(kbm_key::F6, false, true, ms(44)) == KbmKeyResult::Consumed);
    // Key-up clears latch so next press triggers again.
    CHECK(mapper.onKey(kbm_key::F6, false, false, ms(48)) == KbmKeyResult::Consumed);
    CHECK(mapper.onKey(kbm_key::F6, false, true, ms(52)) == KbmKeyResult::ToggleCaptureRequested);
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

// 10. All 4 presets, conflict-free rebinding, and JSON round-trip consistency.
KBM_TEST(presets_rebinding_and_json_roundtrip) {
    for (const auto id : {KbmPresetId::Fps, KbmPresetId::Tps, KbmPresetId::Vehicle, KbmPresetId::GtaPc}) {
        const auto preset = makeKbmPreset(id);
        CHECK(preset.preset == kbmPresetIdString(id));
        CHECK(preset.toggleCaptureKey == kbm_key::F6);
        CHECK(preset.cheatsheetKey == kbm_key::F1);
        const std::string json = serializeKbmConfigJson(preset);
        CHECK(json.find("\"configVersion\": 2") != std::string::npos);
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
    CHECK(fps.toggleCaptureKey == kbm_key::F6);
    CHECK(fps.cheatsheetKey == kbm_key::F1);
    CHECK(fps.vehicleSpaceHandbrake == true);
    CHECK(fps.autoVehicleOnTriangle == false);

    // Conflict-free rebinding: binding Space to Square automatically clears Cross.primary.
    auto custom = fps;
    custom.preset = "custom";
    custom.sensitivityX = 2.75;
    custom.sensitivityY = 1.85;
    custom.invertY = true;
    custom.antiDeadzone = 0.28;
    custom.axialDeadzone = 0.14;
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
    dirty.mouseDpi = std::numeric_limits<double>::quiet_NaN();
    dirty.axialDeadzone = std::numeric_limits<double>::quiet_NaN();
    dirty.carryOverMaxMs = -std::numeric_limits<double>::infinity();
    dirty.flickBoost = std::numeric_limits<double>::quiet_NaN();
    const auto clean = dirty.sanitized();
    CHECK(std::isfinite(clean.sensitivityX) && clean.sensitivityX >= SteplessKbmConfig::kMinSensitivity);
    CHECK(std::isfinite(clean.curveExponent) && clean.curveExponent >= SteplessKbmConfig::kMinCurveExponent);
    CHECK(clean.mouseDpi == SteplessKbmConfig::kReferenceMouseDpi);
    CHECK(clean.axialDeadzone == 0.08);
    CHECK(clean.carryOverMaxMs == 45.0);
    CHECK(clean.flickBoost == 0.0);
}

// 11. Physical mouse DPI normalization consistency (800 / 1600 / 2000 / 3200 DPI).
KBM_TEST(dpi_normalization_consistency) {
    SteplessKbmConfig base = makeKbmPreset(KbmPresetId::Fps);
    base.sensitivityX = 1.0;
    base.sensitivityY = 1.0;
    base.antiDeadzone = 0.14;
    base.curveExponent = 0.85;
    base.maxSpeed = 4200.0;
    base.emaAlpha = 1.0;
    base.carryOverMaxMs = 0.0;
    base.flickBoost = 0.0;

    // Same physical movement = 0.005 inch in 4ms => counts = DPI * 0.005:
    // 800 DPI -> 4 counts, 1600 DPI -> 8 counts, 2000 DPI -> 10 counts, 3200 DPI -> 16 counts.
    struct DpiCase {
        double dpi;
        int dx;
        int dy;
    };
    const DpiCase cases[] = {
        {800.0, 4, -2},
        {1600.0, 8, -4},
        {2000.0, 10, -5},
        {3200.0, 16, -8},
    };

    ControllerState ref{};
    bool hasRef = false;
    for (const auto& c : cases) {
        SteplessKbmConfig cfg = base;
        cfg.mouseDpi = c.dpi;
        SteplessKbmMapper mapper(cfg);
        mapper.poll(ms(0));
        mapper.onMouseMove(c.dx, c.dy, ms(4));
        const auto s = mapper.poll(ms(4));
        CHECK(s.rightX > 0 && s.rightY < 0);
        if (!hasRef) {
            ref = s;
            hasRef = true;
        } else {
            CHECK(std::abs(s.rightX - ref.rightX) <= 1);
            CHECK(std::abs(s.rightY - ref.rightY) <= 1);
        }
    }
}

// 12. Flick Carry-Over pool anti-negative-acceleration and cap enforcement.
KBM_TEST(flick_carry_over_anti_negative_acceleration_and_cap) {
    SteplessKbmConfig base = makeKbmPreset(KbmPresetId::Fps);
    base.mouseDpi = 1600.0;
    base.sensitivityX = 1.0;
    base.sensitivityY = 1.0;
    base.antiDeadzone = 0.0;
    base.curveExponent = 1.0;
    base.maxSpeed = 4000.0; // 16 counts per 4ms frame
    base.emaAlpha = 1.0;
    base.stopTimeoutMs = 8;
    base.flickBoost = 0.0;

    // 12a. Disabled carry-over (0 ms) vs enabled carry-over (60 ms) on a fast 200-count flick.
    SteplessKbmConfig noCarryCfg = base;
    noCarryCfg.carryOverMaxMs = 0.0;
    SteplessKbmConfig carryCfg = base;
    carryCfg.carryOverMaxMs = 60.0; // cap = 4000 * 0.06 = 240 counts -> 15 full 4ms frames

    SteplessKbmMapper mNoCarry(noCarryCfg);
    SteplessKbmMapper mCarry(carryCfg);
    mNoCarry.poll(ms(0));
    mCarry.poll(ms(0));

    // Single fast flick frame: 176 counts (= 16 consumed + 160 excess = 40ms of carry-over, below 60ms cap).
    mNoCarry.onMouseMove(176, 0, ms(4));
    mCarry.onMouseMove(176, 0, ms(4));

    double sumNoCarry = 0.0;
    double sumCarry = 0.0;
    const auto f0No = mNoCarry.poll(ms(4));
    const auto f0Yes = mCarry.poll(ms(4));
    CHECK(f0No.rightX == 32767 && f0Yes.rightX == 32767);
    CHECK(mCarry.diagnostics().turnSpeedCapped);
    CHECK(mCarry.diagnostics().saturationRatio > 10.0);
    CHECK(std::abs(mCarry.diagnostics().carryOverRemainingMs - 40.0) < 0.5);
    CHECK(mNoCarry.diagnostics().carryOverRemainingMs == 0.0);

    sumNoCarry += static_cast<double>(f0No.rightX) / 32767.0;
    sumCarry += static_cast<double>(f0Yes.rightX) / 32767.0;

    // Poll for 80ms after mouse stops; carry-over drains 10 frames (40ms) then immediately stops via Zero-Coast.
    for (int t = 8; t <= 80; t += 4) {
        const auto sNo = mNoCarry.poll(ms(t));
        const auto sYes = mCarry.poll(ms(t));
        sumNoCarry += static_cast<double>(sNo.rightX) / 32767.0;
        sumCarry += static_cast<double>(sYes.rightX) / 32767.0;
        if (t <= 44) {
            // Still draining carry-over at full deflection (10 frames: t=8..44).
            CHECK(sYes.rightX == 32767);
        } else {
            // Exhausted at t=44; sinceLastMove >= stopTimeoutMs -> immediate Zero-Coast Stop!
            CHECK(sYes.rightX == 0 && sYes.rightY == 0);
            CHECK(mCarry.diagnostics().carryOverRemainingMs == 0.0);
        }
    }
    // Carry-over preserves full 11 frames (1 + 10 = 44ms) vs noCarry's 2 frames (4ms + 1 hold frame).
    CHECK(sumCarry > sumNoCarry * 4.0);

    // 12b. Extreme flick (10000 counts) must be strictly capped at carryOverMaxMs (60ms = 15 frames).
    SteplessKbmMapper mCapped(carryCfg);
    mCapped.poll(ms(0));
    mCapped.onMouseMove(10000, 0, ms(4));
    mCapped.poll(ms(4));
    CHECK(mCapped.diagnostics().carryOverRemainingMs <= carryCfg.carryOverMaxMs + 1e-6);
    CHECK(std::abs(mCapped.diagnostics().carryOverRemainingMs - carryCfg.carryOverMaxMs) < 0.1);

    int activeDrainFrames = 0;
    for (int t = 8; t <= 120; t += 4) {
        const auto s = mCapped.poll(ms(t));
        if (s.rightX > 0) ++activeDrainFrames;
    }
    CHECK(activeDrainFrames == 15); // Exact 60ms / 4ms = 15 frames, zero runaway tail.

    // 12c. resetInput() immediately clears carry-over pool.
    mCapped.onMouseMove(10000, 0, ms(124));
    mCapped.poll(ms(124));
    CHECK(mCapped.diagnostics().carryOverRemainingMs > 50.0);
    mCapped.resetInput();
    CHECK(mCapped.diagnostics().carryOverRemainingMs == 0.0);
    const auto afterReset = mCapped.poll(ms(128));
    CHECK(afterReset.rightX == 0 && afterReset.rightY == 0);
}

// 13. Opposite-direction mouse pull instantly clears carry-over pool (zero tail).
KBM_TEST(flick_carry_over_reverse_instant_clear) {
    SteplessKbmConfig cfg = makeKbmPreset(KbmPresetId::Fps);
    cfg.mouseDpi = 1600.0;
    cfg.sensitivityX = 1.0;
    cfg.antiDeadzone = 0.0;
    cfg.curveExponent = 1.0;
    cfg.maxSpeed = 4000.0;
    cfg.emaAlpha = 1.0;
    cfg.carryOverMaxMs = 60.0;

    SteplessKbmMapper mapper(cfg);
    mapper.poll(ms(0));
    // Huge flick right -> fills carry-over pool to 60ms.
    mapper.onMouseMove(1000, 0, ms(4));
    const auto flick = mapper.poll(ms(4));
    CHECK(flick.rightX == 32767);
    CHECK(mapper.diagnostics().carryOverRemainingMs > 55.0);

    // Next frame: tiny pull to the left (opposite direction) -> carry pool must instantly vanish!
    mapper.onMouseMove(-4, 0, ms(8));
    const auto rev = mapper.poll(ms(8));
    CHECK(rev.rightX < 0);
    CHECK(mapper.diagnostics().carryOverRemainingMs == 0.0);
    CHECK(!mapper.diagnostics().turnSpeedCapped);
}

// 14. Stationary-start first frame has zero alphaEff attenuation even with low emaAlpha.
KBM_TEST(stationary_start_no_first_frame_decay) {
    SteplessKbmConfig directCfg = makeKbmPreset(KbmPresetId::Fps);
    directCfg.mouseDpi = 1600.0;
    directCfg.sensitivityX = 1.0;
    directCfg.antiDeadzone = 0.14;
    directCfg.curveExponent = 0.85;
    directCfg.maxSpeed = 4200.0;
    directCfg.emaAlpha = 1.0;
    directCfg.carryOverMaxMs = 0.0;

    SteplessKbmConfig smoothCfg = directCfg;
    smoothCfg.emaAlpha = 0.25;

    SteplessKbmMapper mDirect(directCfg);
    SteplessKbmMapper mSmooth(smoothCfg);
    mDirect.poll(ms(0));
    mSmooth.poll(ms(0));

    // First frame from rest: smoothed mapper must match direct pass-through identically!
    mDirect.onMouseMove(8, 0, ms(4));
    mSmooth.onMouseMove(8, 0, ms(4));
    const auto d1 = mDirect.poll(ms(4));
    const auto s1 = mSmooth.poll(ms(4));
    CHECK(d1.rightX > 0);
    CHECK(s1.rightX == d1.rightX);
    CHECK(std::abs(mSmooth.diagnostics().smoothedVelocityX - mDirect.diagnostics().smoothedVelocityX) < 1e-6);

    // Second frame (already moving, speed doubles): EMA now smooths the transition.
    mDirect.onMouseMove(16, 0, ms(8));
    mSmooth.onMouseMove(16, 0, ms(8));
    const auto d2 = mDirect.poll(ms(8));
    const auto s2 = mSmooth.poll(ms(8));
    CHECK(s2.rightX > s1.rightX && s2.rightX < d2.rightX);
}

// 15. Optional flickBoost boundaries, low-speed preservation, and high-speed lift.
KBM_TEST(flick_boost_boundaries_and_effect) {
    // Low speeds (<= 0.35) are untouched so micro-aim muscle memory stays pure.
    CHECK(std::abs(evalSteplessResponseMagnitude(0.20, 0.14, 1.0, 0.0) -
                   evalSteplessResponseMagnitude(0.20, 0.14, 1.0, 1.5)) < 1e-9);
    CHECK(std::abs(evalSteplessResponseMagnitude(0.35, 0.14, 1.0, 0.0) -
                   evalSteplessResponseMagnitude(0.35, 0.14, 1.0, 1.5)) < 1e-9);

    // High speed (> 0.35): flickBoost > 0 strictly boosts magnitude while staying monotonic and <= 1.0.
    const double baseHigh = evalSteplessResponseMagnitude(0.70, 0.10, 1.0, 0.0);
    const double boostHigh = evalSteplessResponseMagnitude(0.70, 0.10, 1.0, 1.0);
    CHECK(boostHigh > baseHigh && boostHigh <= 1.0);

    const auto samples = sampleSteplessResponseCurve(0.14, 0.85, 64, 1.5);
    for (std::size_t i = 1; i < samples.size(); ++i) {
        CHECK(samples[i].second >= samples[i - 1].second - 1e-12);
        CHECK(samples[i].second <= 1.0 + 1e-12);
    }

    // Runtime poll verification: low speed identical, high sub-cap speed boosted.
    SteplessKbmConfig cfg0 = makeKbmPreset(KbmPresetId::Fps);
    cfg0.mouseDpi = 1600.0;
    cfg0.sensitivityX = 1.0;
    cfg0.antiDeadzone = 0.0;
    cfg0.curveExponent = 1.0;
    cfg0.maxSpeed = 4000.0; // 16 counts/4ms = 1.0
    cfg0.emaAlpha = 1.0;
    cfg0.flickBoost = 0.0;

    SteplessKbmConfig cfg1 = cfg0;
    cfg1.flickBoost = 1.2;

    SteplessKbmMapper m0(cfg0);
    SteplessKbmMapper m1(cfg1);
    m0.poll(ms(0));
    m1.poll(ms(0));

    // Low speed: 4 counts / 4ms => normSpeed = 0.25 <= 0.35 -> identical.
    m0.onMouseMove(4, 0, ms(4));
    m1.onMouseMove(4, 0, ms(4));
    CHECK(m0.poll(ms(4)).rightX == m1.poll(ms(4)).rightX);

    // High sub-cap speed: 12 counts / 4ms => normSpeed = 0.75 > 0.35 -> boosted.
    m0.onMouseMove(12, 0, ms(8));
    m1.onMouseMove(12, 0, ms(8));
    const auto r0 = m0.poll(ms(8));
    const auto r1 = m1.poll(ms(8));
    CHECK(r1.rightX > r0.rightX && r1.rightX <= 32767);
}

// 16. L3+R3 combo action (GTA 6 slow-mo / special ability) bound to CapsLock by default.
KBM_TEST(l3r3_combo_action_and_capslock_default) {
    for (const auto id : {KbmPresetId::Fps, KbmPresetId::Tps, KbmPresetId::Vehicle}) {
        const auto preset = makeKbmPreset(id);
        CHECK(preset.binding(KbmAction::L3R3).primary == kbm_key::CapsLock);
        CHECK(preset.binding(KbmAction::L3R3).secondary == kKeyUnbound);
    }
    CHECK(kbmActionId(KbmAction::L3R3) == "l3r3");
    CHECK(kbmActionFromId("l3r3") == KbmAction::L3R3);

    SteplessKbmMapper mapper(makeKbmPreset(KbmPresetId::Fps));
    // Press CapsLock (Scan Code 0x3A, non-extended).
    CHECK(mapper.onKey(0x3Au, false, true, ms(4)) == KbmKeyResult::Consumed);
    const auto pressed = mapper.poll(ms(4));
    CHECK((pressed.buttons & ControllerState::L3) != 0);
    CHECK((pressed.buttons & ControllerState::R3) != 0);

    // Release CapsLock -> both L3 and R3 clear.
    CHECK(mapper.onKey(0x3Au, false, false, ms(8)) == KbmKeyResult::Consumed);
    const auto released = mapper.poll(ms(8));
    CHECK((released.buttons & (ControllerState::L3 | ControllerState::R3)) == 0);

    // Rebinding L3R3 to MouseX1 works as expected.
    auto custom = makeKbmPreset(KbmPresetId::Fps);
    custom.setBinding(KbmAction::L3R3, 0, kbm_key::MouseX1);
    mapper.setConfig(custom);
    mapper.onMouseButton(4, true, ms(12));
    const auto mouseCombo = mapper.poll(ms(12));
    CHECK((mouseCombo.buttons & ControllerState::L3) != 0);
    CHECK((mouseCombo.buttons & ControllerState::R3) != 0);
}

// 17. Legacy JSON backward compatibility (without mouseDpi / carryOverMaxMs / flickBoost / l3r3) + V2 defaults.
KBM_TEST(legacy_json_backward_compatibility_and_v2_defaults) {
    // Verify V2/V3 tuned defaults on FPS preset.
    const auto fps = makeKbmPreset(KbmPresetId::Fps);
    CHECK(fps.mouseDpi == 1600.0);
    CHECK(fps.axialDeadzone == 0.08);
    CHECK(fps.maxSpeed == 4200.0);
    CHECK(fps.emaAlpha == 1.0);
    CHECK(fps.carryOverMaxMs == 45.0);
    CHECK(fps.flickBoost == 0.0);
    CHECK(makeKbmPreset(KbmPresetId::Tps).maxSpeed == 4200.0);
    CHECK(makeKbmPreset(KbmPresetId::Vehicle).maxSpeed == 4200.0);

    // Legacy v1 JSON (from Stage 2/3/5) missing all V2/V3 fields & l3r3 binding.
    const std::string legacyJson = R"({
      "version": 1,
      "preset": "custom",
      "sensitivityX": 1.75,
      "sensitivityY": 1.50,
      "invertY": true,
      "antiDeadzone": 0.16,
      "curveExponent": 0.90,
      "maxSpeed": 2400.0,
      "adsMultiplier": 0.55,
      "emaAlpha": 0.75,
      "stopTimeoutMs": 10,
      "walkScale": 0.50,
      "steeringRampRate": 5.0,
      "vehicleMouseToBumpers": true,
      "toggleCaptureKey": 66,
      "bindings": {
        "cross": [57, 0],
        "l3": [42, 0],
        "r3": [47, 4098]
      }
    })";
    std::string err;
    const auto parsed = deserializeKbmConfigJson(legacyJson, &err);
    CHECK(parsed.has_value());
    CHECK(parsed->sensitivityX == 1.75);
    CHECK(parsed->sensitivityY == 1.50);
    CHECK(parsed->invertY == true);
    CHECK(parsed->maxSpeed == 2400.0);
    CHECK(parsed->emaAlpha == 0.75);
    // V2/V3 fields fall back cleanly to defaults.
    CHECK(parsed->mouseDpi == 1600.0);
    CHECK(parsed->axialDeadzone == 0.08);
    CHECK(parsed->carryOverMaxMs == 45.0);
    CHECK(parsed->flickBoost == 0.0);
    CHECK(parsed->binding(KbmAction::L3R3).primary == kbm_key::CapsLock);
    CHECK(parsed->binding(KbmAction::L3R3).secondary == kKeyUnbound);

    // V2/V3 clamping bounds via JSON.
    const auto clamped = deserializeKbmConfigJson(
        R"({"version":1,"mouseDpi":50.0,"axialDeadzone":0.80,"carryOverMaxMs":500.0,"flickBoost":9.0})");
    CHECK(clamped.has_value());
    CHECK(clamped->mouseDpi == SteplessKbmConfig::kMinMouseDpi);
    CHECK(clamped->axialDeadzone == SteplessKbmConfig::kMaxAxialDeadzone);
    CHECK(clamped->carryOverMaxMs == SteplessKbmConfig::kMaxCarryOverMaxMs);
    CHECK(clamped->flickBoost == SteplessKbmConfig::kMaxFlickBoost);

    const auto clampedHigh = deserializeKbmConfigJson(
        R"({"version":1,"mouseDpi":99999.0,"axialDeadzone":-0.25,"carryOverMaxMs":-10.0,"flickBoost":-2.0})");
    CHECK(clampedHigh.has_value());
    CHECK(clampedHigh->mouseDpi == SteplessKbmConfig::kMaxMouseDpi);
    CHECK(clampedHigh->axialDeadzone == SteplessKbmConfig::kMinAxialDeadzone);
    CHECK(clampedHigh->carryOverMaxMs == SteplessKbmConfig::kMinCarryOverMaxMs);
    CHECK(clampedHigh->flickBoost == SteplessKbmConfig::kMinFlickBoost);
}

// 18. Axial / cross anti-deadzone: diagonal vertical micro-adjust fidelity & strict zero single-axis drift.
KBM_TEST(axial_deadzone_diagonal_fidelity_and_zero_drift) {
    SteplessKbmConfig cfg = makeKbmPreset(KbmPresetId::Fps);
    cfg.mouseDpi = 1600.0;
    cfg.sensitivityX = 1.0;
    cfg.sensitivityY = 1.0;
    cfg.antiDeadzone = 0.14;
    cfg.axialDeadzone = 0.10;
    cfg.curveExponent = 0.85;
    cfg.maxSpeed = 4200.0;
    cfg.emaAlpha = 1.0;
    cfg.carryOverMaxMs = 0.0;

    // 18a. High horizontal speed + small vertical micro-adjust (dx=80, dy=6):
    // |rightNormY| must strictly exceed axialDeadzone (0.10) instead of being crushed into a cross deadzone.
    {
        SteplessKbmMapper mapper(cfg);
        mapper.poll(ms(0));
        mapper.onMouseMove(80, 6, ms(4));
        const auto s = mapper.poll(ms(4));
        const auto d = mapper.diagnostics();
        CHECK(d.rightNormX > 0.10);
        CHECK(d.rightNormY > 0.10);
        CHECK(std::abs(d.rightNormY) > cfg.axialDeadzone);
        CHECK(s.rightY > 3276);
        CHECK(std::hypot(d.rightNormX, d.rightNormY) <= 1.0 + 1e-6);

        // Negative vertical micro-adjust preserves negative sign and crosses -axialDeadzone.
        mapper.onMouseMove(80, -6, ms(8));
        const auto sNeg = mapper.poll(ms(8));
        const auto dNeg = mapper.diagnostics();
        CHECK(dNeg.rightNormY < -cfg.axialDeadzone);
        CHECK(sNeg.rightY < -3276);
    }

    // 18b. Extreme horizontal speed + tiny 1-count vertical adjustment even at max axialDeadzone (0.30).
    {
        SteplessKbmConfig maxAdCfg = cfg;
        maxAdCfg.axialDeadzone = SteplessKbmConfig::kMaxAxialDeadzone;
        SteplessKbmMapper mapper(maxAdCfg);
        mapper.poll(ms(0));
        mapper.onMouseMove(200, 1, ms(4));
        const auto s = mapper.poll(ms(4));
        const auto d = mapper.diagnostics();
        CHECK(d.rightNormY > maxAdCfg.axialDeadzone);
        CHECK(d.rightNormX > maxAdCfg.axialDeadzone);
        CHECK(std::hypot(d.rightNormX, d.rightNormY) <= 1.0 + 1e-6);
        CHECK(s.rightY > 0 && s.rightX > 0);
    }

    // 18c. Pure horizontal move (dy == 0) must keep rightNormY == 0.0 (zero vertical drift),
    // and pure vertical move (dx == 0) must keep rightNormX == 0.0 (zero horizontal drift).
    {
        SteplessKbmMapper mapper(cfg);
        mapper.poll(ms(0));
        mapper.onMouseMove(80, 0, ms(4));
        const auto sHoriz = mapper.poll(ms(4));
        CHECK(mapper.diagnostics().rightNormY == 0.0);
        CHECK(sHoriz.rightY == 0);
        CHECK(mapper.diagnostics().rightNormX > 0.99);

        mapper.resetInput();
        mapper.poll(ms(8));
        mapper.onMouseMove(0, -12, ms(12));
        const auto sVert = mapper.poll(ms(12));
        CHECK(mapper.diagnostics().rightNormX == 0.0);
        CHECK(sVert.rightX == 0);
        CHECK(mapper.diagnostics().rightNormY < -cfg.axialDeadzone);
    }
}

// 19. Independent X/Y carry-over pool: horizontal flick backlog never crushes vertical micro-adjust.
KBM_TEST(independent_xy_carry_over_vertical_unattenuated) {
    SteplessKbmConfig cfg = makeKbmPreset(KbmPresetId::Fps);
    cfg.mouseDpi = 1600.0;
    cfg.sensitivityX = 1.0;
    cfg.sensitivityY = 1.0;
    cfg.antiDeadzone = 0.0;
    cfg.axialDeadzone = 0.0;
    cfg.curveExponent = 1.0;
    cfg.maxSpeed = 4000.0; // 16 counts per 4ms frame
    cfg.emaAlpha = 1.0;
    cfg.carryOverMaxMs = 45.0; // 180 counts cap per axis

    SteplessKbmMapper mapper(cfg);
    mapper.poll(ms(0));

    // Frame 1: huge horizontal flick -> fills carryX_ to 45ms (180 counts), carryY_ stays 0.
    mapper.onMouseMove(500, 0, ms(4));
    const auto f1 = mapper.poll(ms(4));
    CHECK(f1.rightX == 32767 && f1.rightY == 0);
    CHECK(std::abs(mapper.diagnostics().carryOverRemainingMs - 45.0) < 0.2);

    // Frame 2: small vertical micro-adjust (dy = 6 => vy = 1500 counts/s) while carryX_ = 180 is draining.
    // With decoupled X/Y carry, consumedVx = 4000 and consumedVy = 1500 -> uy = 1500 / hypot(4000, 1500) ≈ 0.351!
    // (Coupled 2D carry would have crushed uy to 6 / 180.1 ≈ 0.033.)
    mapper.onMouseMove(0, 6, ms(8));
    const auto f2 = mapper.poll(ms(8));
    const auto d2 = mapper.diagnostics();
    CHECK(f2.rightX > 0 && f2.rightY > 0);
    CHECK(std::abs(d2.smoothedVelocityY - 1500.0) < 1e-3);
    CHECK(d2.rightNormY > 0.34 && d2.rightNormY < 0.37);
    CHECK(d2.turnSpeedCapped);
}

// 20. Independent per-axis reversal guard: reversing one axis clears only that axis's carry-over pool.
KBM_TEST(independent_xy_carry_over_reverse_clearing) {
    SteplessKbmConfig cfg = makeKbmPreset(KbmPresetId::Fps);
    cfg.mouseDpi = 1600.0;
    cfg.sensitivityX = 1.0;
    cfg.sensitivityY = 1.0;
    cfg.antiDeadzone = 0.0;
    cfg.axialDeadzone = 0.0;
    cfg.curveExponent = 1.0;
    cfg.maxSpeed = 4000.0;
    cfg.emaAlpha = 1.0;
    cfg.carryOverMaxMs = 45.0;

    // 20a. Reverse X only -> carryX_ cleared immediately, carryY_ preserved!
    {
        SteplessKbmMapper mapper(cfg);
        mapper.poll(ms(0));
        mapper.onMouseMove(500, 500, ms(4));
        const auto f1 = mapper.poll(ms(4));
        CHECK(f1.rightX > 0 && f1.rightY > 0);
        CHECK(std::abs(mapper.diagnostics().carryOverRemainingMs - 45.0) < 0.2);

        // Reverse X with tiny -4 counts while leaving Y untouched (dy = 0).
        mapper.onMouseMove(-4, 0, ms(8));
        const auto f2 = mapper.poll(ms(8));
        const auto d2 = mapper.diagnostics();
        CHECK(f2.rightX < 0);
        CHECK(f2.rightY > 0);
        // carryY_ was preserved and drained 4ms out of 45ms -> ~41ms remaining.
        CHECK(d2.carryOverRemainingMs > 40.0 && d2.carryOverRemainingMs < 42.0);

        // Next idle frame: X carry is gone (rightX == 0), while Y carry continues draining!
        const auto f3 = mapper.poll(ms(12));
        CHECK(f3.rightX == 0);
        CHECK(f3.rightY == 32767);
    }

    // 20b. Reverse Y only -> carryY_ cleared immediately, carryX_ preserved!
    {
        SteplessKbmMapper mapper(cfg);
        mapper.poll(ms(0));
        mapper.onMouseMove(500, 500, ms(4));
        mapper.poll(ms(4));

        mapper.onMouseMove(0, -4, ms(8));
        const auto f2 = mapper.poll(ms(8));
        const auto d2 = mapper.diagnostics();
        CHECK(f2.rightY < 0);
        CHECK(f2.rightX > 0);
        CHECK(d2.carryOverRemainingMs > 40.0 && d2.carryOverRemainingMs < 42.0);

        // Next idle frame: Y carry is gone (rightY == 0), while X carry continues draining!
        const auto f3 = mapper.poll(ms(12));
        CHECK(f3.rightY == 0);
        CHECK(f3.rightX == 32767);
    }
}

// 21. 2ms (500 Hz) high-frequency event-driven polling dt-normalization matches 4ms (250 Hz) identically.
KBM_TEST(high_frequency_2ms_500hz_dt_normalization_consistency) {
    for (const double ema : {1.0, 0.50}) {
        SteplessKbmConfig cfg = makeKbmPreset(KbmPresetId::Fps);
        cfg.mouseDpi = 1600.0;
        cfg.sensitivityX = 1.0;
        cfg.sensitivityY = 1.0;
        cfg.antiDeadzone = 0.14;
        cfg.axialDeadzone = 0.08;
        cfg.curveExponent = 0.85;
        cfg.maxSpeed = 4200.0;
        cfg.emaAlpha = ema;
        cfg.carryOverMaxMs = 45.0;

        SteplessKbmMapper m2ms(cfg);
        SteplessKbmMapper m4ms(cfg);
        m2ms.poll(ms(0));
        m4ms.poll(ms(0));

        // Same constant physical velocity: vx = 2000 counts/s, vy = -1000 counts/s over 40ms.
        // 2ms poll: (dx=4, dy=-2) every 2ms; 4ms poll: (dx=8, dy=-4) every 4ms.
        ControllerState last2ms{}, last4ms{};
        for (int t = 2; t <= 40; t += 2) {
            m2ms.onMouseMove(4, -2, ms(t));
            last2ms = m2ms.poll(ms(t));
            if (t % 4 == 0) {
                m4ms.onMouseMove(8, -4, ms(t));
                last4ms = m4ms.poll(ms(t));
            }
        }
        CHECK(last2ms.rightX > 0 && last2ms.rightY < 0);
        CHECK(std::abs(last2ms.rightX - last4ms.rightX) <= 2);
        CHECK(std::abs(last2ms.rightY - last4ms.rightY) <= 2);
    }
}

// 22. ADS multiplier upper bound expanded to 3.00x (1.6x, 2.5x, 3.0x preserved; >3.0x clamped to 3.0x).
KBM_TEST(ads_multiplier_expanded_to_3x) {
    static_assert(SteplessKbmConfig::kMaxAdsMultiplier == 3.00);
    for (const double val : {1.40, 1.60, 2.50, 3.00}) {
        SteplessKbmConfig cfg = makeKbmPreset(KbmPresetId::Fps);
        cfg.adsMultiplier = val;
        const auto clean = cfg.sanitized();
        CHECK(std::abs(clean.adsMultiplier - val) < 1e-9);
    }
    {
        SteplessKbmConfig over = makeKbmPreset(KbmPresetId::Fps);
        over.adsMultiplier = 4.50;
        CHECK(std::abs(over.sanitized().adsMultiplier - 3.00) < 1e-9);
    }
    // Verify runtime ADS multiplier > 1.0 (e.g. 2.5x) actually amplifies right-stick velocity while holding L2.
    SteplessKbmConfig cfg = makeKbmPreset(KbmPresetId::Fps);
    cfg.sensitivityX = 1.0;
    cfg.sensitivityY = 1.0;
    cfg.antiDeadzone = 0.0;
    cfg.axialDeadzone = 0.0;
    cfg.curveExponent = 1.0;
    cfg.emaAlpha = 1.0;
    cfg.maxSpeed = 4000.0;
    cfg.adsMultiplier = 2.50;

    SteplessKbmMapper mapper(cfg);
    mapper.poll(ms(0));
    mapper.onMouseMove(4, 0, ms(4));
    const auto hip = mapper.poll(ms(4));

    mapper.onMouseButton(3, true, ms(8)); // RMB -> L2 (ADS)
    mapper.onMouseMove(4, 0, ms(8));
    const auto ads = mapper.poll(ms(8));
    CHECK(ads.l2 == 255 && mapper.diagnostics().adsActive);
    CHECK(std::abs(static_cast<double>(ads.rightX) / static_cast<double>(hip.rightX) - 2.50) < 0.02);
}

// 23. Default F6 capture key, default F1 cheatsheet key, and configVersion v1 -> v2 F8 migration.
KBM_TEST(hotkey_defaults_and_config_v2_migration) {
    // Struct defaults and sanitized fallbacks use F6 and F1.
    SteplessKbmConfig def{};
    CHECK(def.toggleCaptureKey == kbm_key::F6);
    CHECK(def.cheatsheetKey == kbm_key::F1);

    SteplessKbmConfig invalid = def;
    invalid.toggleCaptureKey = kbm_key::MouseLeft; // invalid for capture hotkey
    invalid.cheatsheetKey = kKeyUnbound;
    const auto repaired = invalid.sanitized();
    CHECK(repaired.toggleCaptureKey == kbm_key::F6);
    CHECK(repaired.cheatsheetKey == kbm_key::F1);

    // Legacy JSON without configVersion and toggleCaptureKey == F8 (0x42 = 66) auto-migrates to F6.
    const auto legacyNoVer = deserializeKbmConfigJson(R"({"version":1,"toggleCaptureKey":66})");
    CHECK(legacyNoVer.has_value());
    CHECK(legacyNoVer->toggleCaptureKey == kbm_key::F6);
    CHECK(legacyNoVer->cheatsheetKey == kbm_key::F1);

    // Legacy JSON with configVersion: 1 and toggleCaptureKey == F8 also auto-migrates to F6.
    const auto legacyV1 = deserializeKbmConfigJson(R"({"version":1,"configVersion":1,"toggleCaptureKey":66})");
    CHECK(legacyV1.has_value());
    CHECK(legacyV1->toggleCaptureKey == kbm_key::F6);

    // Legacy JSON with user-customized non-F8 key (e.g. F9 = 0x43 = 67) is preserved.
    const auto legacyCustom = deserializeKbmConfigJson(R"({"version":1,"toggleCaptureKey":67})");
    CHECK(legacyCustom.has_value());
    CHECK(legacyCustom->toggleCaptureKey == kbm_key::F9);

    // Modern JSON with configVersion: 2 explicitly choosing F8 (66) respects user choice and preserves F8!
    const auto modernF8 = deserializeKbmConfigJson(R"({"version":1,"configVersion":2,"toggleCaptureKey":66,"cheatsheetKey":60})");
    CHECK(modernF8.has_value());
    CHECK(modernF8->toggleCaptureKey == kbm_key::F8);
    CHECK(modernF8->cheatsheetKey == kbm_key::F2);

    // Round-trip of modern config with explicit F8 preserves F8 via serialized configVersion: 2.
    const std::string modernJson = serializeKbmConfigJson(*modernF8);
    CHECK(modernJson.find("\"configVersion\": 2") != std::string::npos);
    const auto roundTripped = deserializeKbmConfigJson(modernJson);
    CHECK(roundTripped.has_value());
    CHECK(roundTripped->toggleCaptureKey == kbm_key::F8);
    CHECK(roundTripped->cheatsheetKey == kbm_key::F2);
}

// 24. GTA (PC Original Layout) preset ("gta_pc") bindings and tuning defaults.
KBM_TEST(gta_pc_preset_bindings_and_defaults) {
    CHECK(kbmPresetFromId("gta_pc") == KbmPresetId::GtaPc);
    CHECK(kbmPresetIdString(KbmPresetId::GtaPc) == "gta_pc");

    const auto gta = makeKbmPreset(KbmPresetId::GtaPc);
    CHECK(gta.preset == "gta_pc");
    CHECK(std::abs(gta.sensitivityX - 1.60) < 1e-9);
    CHECK(std::abs(gta.sensitivityY - 2.40) < 1e-9);
    CHECK(gta.sensitivityY > gta.sensitivityX);
    CHECK(std::abs(gta.adsMultiplier - 1.40) < 1e-9);
    CHECK(std::abs(gta.antiDeadzone - 0.14) < 1e-9);
    CHECK(std::abs(gta.axialDeadzone - 0.10) < 1e-9);
    CHECK(std::abs(gta.curveExponent - 0.90) < 1e-9);
    CHECK(std::abs(gta.maxSpeed - 4200.0) < 1e-9);
    CHECK(std::abs(gta.emaAlpha - 1.00) < 1e-9);
    CHECK(std::abs(gta.carryOverMaxMs - 45.0) < 1e-9);
    CHECK(gta.stopTimeoutMs == 10);
    CHECK(gta.vehicleMouseToBumpers == true);
    CHECK(gta.vehicleSpaceHandbrake == true);
    CHECK(gta.autoVehicleOnTriangle == true);
    CHECK(gta.toggleCaptureKey == kbm_key::F6);
    CHECK(gta.cheatsheetKey == kbm_key::F1);

    // Exact GTA 5 PC original layout <-> PS5 standard bindings.
    CHECK(gta.binding(KbmAction::MoveUp).primary == kbm_key::W);
    CHECK(gta.binding(KbmAction::MoveDown).primary == kbm_key::S);
    CHECK(gta.binding(KbmAction::MoveLeft).primary == kbm_key::A);
    CHECK(gta.binding(KbmAction::MoveRight).primary == kbm_key::D);
    CHECK(gta.binding(KbmAction::Cross).primary == kbm_key::LShift);
    CHECK(gta.binding(KbmAction::Square).primary == kbm_key::Space);
    CHECK(gta.binding(KbmAction::Circle).primary == kbm_key::R);
    CHECK(gta.binding(KbmAction::Triangle).primary == kbm_key::F);
    CHECK(gta.binding(KbmAction::R1).primary == kbm_key::Q);
    CHECK(gta.binding(KbmAction::L1).primary == kbm_key::Tab);
    CHECK(gta.binding(KbmAction::L2).primary == kbm_key::MouseRight);
    CHECK(gta.binding(KbmAction::R2).primary == kbm_key::MouseLeft);
    CHECK(gta.binding(KbmAction::L3).primary == kbm_key::LCtrl);
    CHECK(gta.binding(KbmAction::R3).primary == kbm_key::C);
    CHECK(gta.binding(KbmAction::L3R3).primary == kbm_key::CapsLock);
    CHECK(gta.binding(KbmAction::Touchpad).primary == kbm_key::V);
    CHECK(gta.binding(KbmAction::DpadRight).primary == kbm_key::E && gta.binding(KbmAction::DpadRight).secondary == kbm_key::ArrowRight);
    CHECK(gta.binding(KbmAction::DpadLeft).primary == kbm_key::G && gta.binding(KbmAction::DpadLeft).secondary == kbm_key::ArrowLeft);
    CHECK(gta.binding(KbmAction::DpadUp).primary == kbm_key::ArrowUp && gta.binding(KbmAction::DpadUp).secondary == kbm_key::MouseMiddle);
    CHECK(gta.binding(KbmAction::DpadDown).primary == kbm_key::LAlt && gta.binding(KbmAction::DpadDown).secondary == kbm_key::ArrowDown);
    CHECK(gta.binding(KbmAction::Options).primary == kbm_key::Esc && gta.binding(KbmAction::Options).secondary == kbm_key::P);
    CHECK(gta.binding(KbmAction::Share).primary == kbm_key::F12);
    CHECK(gta.binding(KbmAction::PS).primary == kbm_key::Home);
    CHECK(gta.binding(KbmAction::ToggleMode).primary == kbm_key::B);
    CHECK(gta.binding(KbmAction::WalkSlow).primary == kbm_key::Z);
}

// 25. Auto vehicle mode toggle on Triangle press (enter/exit vehicle linkage).
KBM_TEST(auto_vehicle_mode_on_triangle) {
    // 25a. Enabled (GtaPc default): pressing F sends ControllerState::Triangle AND toggles vehicleMode.
    {
        SteplessKbmConfig cfg = makeKbmPreset(KbmPresetId::GtaPc);
        CHECK(cfg.autoVehicleOnTriangle == true);
        SteplessKbmMapper mapper(cfg);
        CHECK(!mapper.vehicleMode());

        // Press F (enter vehicle): emits ModeToggled, flips vehicleMode -> true, AND asserts Triangle!
        CHECK(mapper.onKey(kbm_key::F, false, true, ms(4)) == KbmKeyResult::ModeToggled);
        CHECK(mapper.vehicleMode());
        const auto sEnter = mapper.poll(ms(4));
        CHECK((sEnter.buttons & ControllerState::Triangle) != 0);
        CHECK(mapper.diagnostics().vehicleMode);

        // Key-repeat F while held does NOT flip mode again.
        CHECK(mapper.onKey(kbm_key::F, false, true, ms(8)) == KbmKeyResult::Consumed);
        CHECK(mapper.vehicleMode());

        // Release F: Triangle clears, stays in vehicle mode.
        CHECK(mapper.onKey(kbm_key::F, false, false, ms(12)) == KbmKeyResult::Consumed);
        const auto sDriving = mapper.poll(ms(16));
        CHECK((sDriving.buttons & ControllerState::Triangle) == 0);
        CHECK(mapper.vehicleMode());

        // Press F again (exit vehicle): asserts Triangle AND flips back to on-foot mode!
        CHECK(mapper.onKey(kbm_key::F, false, true, ms(20)) == KbmKeyResult::ModeToggled);
        CHECK(!mapper.vehicleMode());
        const auto sExit = mapper.poll(ms(20));
        CHECK((sExit.buttons & ControllerState::Triangle) != 0);
        CHECK(!mapper.diagnostics().vehicleMode);

        // Manual B toggle still works anytime to resync.
        CHECK(mapper.onKey(kbm_key::B, false, true, ms(24)) == KbmKeyResult::ModeToggled);
        CHECK(mapper.vehicleMode());
    }

    // 25b. Disabled: pressing F sends Triangle without toggling vehicleMode.
    {
        SteplessKbmConfig cfg = makeKbmPreset(KbmPresetId::GtaPc);
        cfg.autoVehicleOnTriangle = false;
        SteplessKbmMapper mapper(cfg);
        CHECK(!mapper.vehicleMode());

        CHECK(mapper.onKey(kbm_key::F, false, true, ms(4)) == KbmKeyResult::Consumed);
        CHECK(!mapper.vehicleMode());
        const auto s = mapper.poll(ms(4));
        CHECK((s.buttons & ControllerState::Triangle) != 0);
    }
}

// 26. Vehicle mode Space handbrake -> R1 while suppressing Cross/Square.
KBM_TEST(vehicle_space_handbrake_behavior) {
    // 26a. GTA PC preset (Space -> Square on foot) with vehicleSpaceHandbrake = true.
    {
        SteplessKbmConfig cfg = makeKbmPreset(KbmPresetId::GtaPc);
        CHECK(cfg.vehicleSpaceHandbrake == true);
        SteplessKbmMapper mapper(cfg);

        // On-foot: Space triggers Square, NOT R1.
        mapper.onKey(kbm_key::Space, false, true, ms(4));
        const auto onFoot = mapper.poll(ms(4));
        CHECK((onFoot.buttons & ControllerState::Square) != 0);
        CHECK((onFoot.buttons & ControllerState::R1) == 0);

        // Switch to driving mode while holding Space -> R1 asserted, Square & Cross suppressed!
        mapper.setVehicleMode(true);
        const auto driving = mapper.poll(ms(8));
        CHECK((driving.buttons & ControllerState::R1) != 0);
        CHECK((driving.buttons & ControllerState::Square) == 0);
        CHECK((driving.buttons & ControllerState::Cross) == 0);

        // Release Space -> R1 clears.
        mapper.onKey(kbm_key::Space, false, false, ms(12));
        const auto released = mapper.poll(ms(12));
        CHECK((released.buttons & ControllerState::R1) == 0);
    }

    // 26b. FPS preset (Space -> Cross on foot) with vehicleSpaceHandbrake = true suppresses Cross in driving mode.
    {
        SteplessKbmConfig cfg = makeKbmPreset(KbmPresetId::Fps);
        SteplessKbmMapper mapper(cfg);
        mapper.setVehicleMode(true);
        mapper.onKey(kbm_key::Space, false, true, ms(4));
        const auto driving = mapper.poll(ms(4));
        CHECK((driving.buttons & ControllerState::R1) != 0);
        CHECK((driving.buttons & ControllerState::Cross) == 0);
        CHECK((driving.buttons & ControllerState::Square) == 0);
    }

    // 26c. Disabled (vehicleSpaceHandbrake = false): Space triggers normal Square, NOT R1.
    {
        SteplessKbmConfig cfg = makeKbmPreset(KbmPresetId::GtaPc);
        cfg.vehicleSpaceHandbrake = false;
        SteplessKbmMapper mapper(cfg);
        mapper.setVehicleMode(true);
        mapper.onKey(kbm_key::Space, false, true, ms(4));
        const auto driving = mapper.poll(ms(4));
        CHECK((driving.buttons & ControllerState::Square) != 0);
        CHECK((driving.buttons & ControllerState::R1) == 0);
    }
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
