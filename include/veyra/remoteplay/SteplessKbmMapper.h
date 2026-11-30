// SPDX-License-Identifier: GPL-3.0-only
#pragma once

#include "veyra/remoteplay/Types.h"

#include <array>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace veyra::remoteplay {

// Physical input key code:
// - 0: unbound
// - 0x0001..0x00FF: PC Scan Code Set 1 (non-extended)
// - 0x0100..0x01FF: PC Scan Code Set 1 with extended bit (0x100 | scanCode)
// - 0x1001..0x1011: Mouse buttons (1..5) and scroll wheel pulses
using KbmKeyCode = std::uint32_t;

inline constexpr KbmKeyCode kKeyUnbound = 0u;
inline constexpr KbmKeyCode kKeyExtendedBit = 0x100u;

constexpr KbmKeyCode makeKeyboardKey(std::uint32_t scanCode, bool extended = false) noexcept {
    const std::uint32_t base = scanCode & 0xFFu;
    if (base == 0u) return kKeyUnbound;
    return base | (extended ? kKeyExtendedBit : 0u);
}

constexpr bool isMouseKey(KbmKeyCode code) noexcept {
    return code >= 0x1000u && code <= 0x10FFu;
}

constexpr bool isKeyboardKey(KbmKeyCode code) noexcept {
    return code > 0u && code < 0x0200u;
}

// Common PC Scan Code Set 1 constants (layout-independent physical positions).
namespace kbm_key {
inline constexpr KbmKeyCode Esc = 0x01u;
inline constexpr KbmKeyCode Digit1 = 0x02u;
inline constexpr KbmKeyCode Digit2 = 0x03u;
inline constexpr KbmKeyCode Digit3 = 0x04u;
inline constexpr KbmKeyCode Digit4 = 0x05u;
inline constexpr KbmKeyCode Digit5 = 0x06u;
inline constexpr KbmKeyCode Tab = 0x0Fu;
inline constexpr KbmKeyCode Q = 0x10u;
inline constexpr KbmKeyCode W = 0x11u;
inline constexpr KbmKeyCode E = 0x12u;
inline constexpr KbmKeyCode R = 0x13u;
inline constexpr KbmKeyCode T = 0x14u;
inline constexpr KbmKeyCode Y = 0x15u;
inline constexpr KbmKeyCode U = 0x16u;
inline constexpr KbmKeyCode I = 0x17u;
inline constexpr KbmKeyCode O = 0x18u;
inline constexpr KbmKeyCode P = 0x19u;
inline constexpr KbmKeyCode Enter = 0x1Cu;
inline constexpr KbmKeyCode LCtrl = 0x1Du;
inline constexpr KbmKeyCode A = 0x1Eu;
inline constexpr KbmKeyCode S = 0x1Fu;
inline constexpr KbmKeyCode D = 0x20u;
inline constexpr KbmKeyCode F = 0x21u;
inline constexpr KbmKeyCode G = 0x22u;
inline constexpr KbmKeyCode H = 0x23u;
inline constexpr KbmKeyCode J = 0x24u;
inline constexpr KbmKeyCode K = 0x25u;
inline constexpr KbmKeyCode L = 0x26u;
inline constexpr KbmKeyCode LShift = 0x2Au;
inline constexpr KbmKeyCode Z = 0x2Cu;
inline constexpr KbmKeyCode X = 0x2Du;
inline constexpr KbmKeyCode C = 0x2Eu;
inline constexpr KbmKeyCode V = 0x2Fu;
inline constexpr KbmKeyCode B = 0x30u;
inline constexpr KbmKeyCode N = 0x31u;
inline constexpr KbmKeyCode M = 0x32u;
inline constexpr KbmKeyCode RShift = 0x36u;
inline constexpr KbmKeyCode LAlt = 0x38u;
inline constexpr KbmKeyCode Space = 0x39u;
inline constexpr KbmKeyCode CapsLock = 0x3Au;
inline constexpr KbmKeyCode F1 = 0x3Bu;
inline constexpr KbmKeyCode F2 = 0x3Cu;
inline constexpr KbmKeyCode F3 = 0x3Du;
inline constexpr KbmKeyCode F4 = 0x3Eu;
inline constexpr KbmKeyCode F5 = 0x3Fu;
inline constexpr KbmKeyCode F6 = 0x40u;
inline constexpr KbmKeyCode F7 = 0x41u;
inline constexpr KbmKeyCode F8 = 0x42u;
inline constexpr KbmKeyCode F9 = 0x43u;
inline constexpr KbmKeyCode F10 = 0x44u;
inline constexpr KbmKeyCode F11 = 0x57u;
inline constexpr KbmKeyCode F12 = 0x58u;

inline constexpr KbmKeyCode RCtrl = 0x11Du;
inline constexpr KbmKeyCode RAlt = 0x138u;
inline constexpr KbmKeyCode Home = 0x147u;
inline constexpr KbmKeyCode ArrowUp = 0x148u;
inline constexpr KbmKeyCode PageUp = 0x149u;
inline constexpr KbmKeyCode ArrowLeft = 0x14Bu;
inline constexpr KbmKeyCode ArrowRight = 0x14Du;
inline constexpr KbmKeyCode End = 0x14Fu;
inline constexpr KbmKeyCode ArrowDown = 0x150u;
inline constexpr KbmKeyCode PageDown = 0x151u;
inline constexpr KbmKeyCode Insert = 0x152u;
inline constexpr KbmKeyCode Delete = 0x153u;

inline constexpr KbmKeyCode MouseLeft = 0x1001u;
inline constexpr KbmKeyCode MouseMiddle = 0x1002u;
inline constexpr KbmKeyCode MouseRight = 0x1003u;
inline constexpr KbmKeyCode MouseX1 = 0x1004u;
inline constexpr KbmKeyCode MouseX2 = 0x1005u;
inline constexpr KbmKeyCode MouseWheelUp = 0x1010u;
inline constexpr KbmKeyCode MouseWheelDown = 0x1011u;
} // namespace kbm_key

enum class KbmAction : std::uint8_t {
    Cross = 0,
    Circle,
    Square,
    Triangle,
    DpadUp,
    DpadDown,
    DpadLeft,
    DpadRight,
    L1,
    R1,
    L2,
    R2,
    L3,
    R3,
    L3R3,
    Options,
    Share,
    Touchpad,
    PS,
    MoveUp,
    MoveDown,
    MoveLeft,
    MoveRight,
    WalkSlow,
    ToggleMode,
    Count
};

inline constexpr std::size_t kKbmActionCount = static_cast<std::size_t>(KbmAction::Count);

struct KbmBindingPair {
    KbmKeyCode primary = kKeyUnbound;
    KbmKeyCode secondary = kKeyUnbound;
    bool operator==(const KbmBindingPair&) const = default;
};

enum class KbmPresetId : std::uint8_t {
    Fps = 0,
    Tps = 1,
    Vehicle = 2,
    GtaPc = 3,
    Custom = 4
};

struct SteplessKbmConfig {
    // Config migration version: v2 migrated default capture toggle key from F8 -> F6
    // to avoid conflict with Veyra's built-in F8 recording shortcut.
    static constexpr int kCurrentConfigVersion = 2;

    // Tuning ranges (validated and clamped by sanitized()).
    static constexpr double kReferenceMouseDpi = 1600.0;
    static constexpr double kMinMouseDpi = 400.0;
    static constexpr double kMaxMouseDpi = 16000.0;
    static constexpr double kMinSensitivity = 0.10;
    static constexpr double kMaxSensitivity = 10.00;
    static constexpr double kMinAntiDeadzone = 0.00;
    static constexpr double kMaxAntiDeadzone = 0.45;
    static constexpr double kMinAxialDeadzone = 0.00;
    static constexpr double kMaxAxialDeadzone = 0.30;
    static constexpr double kMinCurveExponent = 0.30;
    static constexpr double kMaxCurveExponent = 3.00;
    static constexpr double kMinMaxSpeed = 200.0;
    static constexpr double kMaxMaxSpeed = 20000.0;
    static constexpr double kMinAdsMultiplier = 0.10;
    static constexpr double kMaxAdsMultiplier = 3.00;
    static constexpr double kMinEmaAlpha = 0.05;
    static constexpr double kMaxEmaAlpha = 1.00;
    static constexpr int kMinStopTimeoutMs = 4;
    static constexpr int kMaxStopTimeoutMs = 24;
    static constexpr double kMinCarryOverMaxMs = 0.0;
    static constexpr double kMaxCarryOverMaxMs = 120.0;
    static constexpr double kMinFlickBoost = 0.0;
    static constexpr double kMaxFlickBoost = 1.5;
    static constexpr double kMinWalkScale = 0.20;
    static constexpr double kMaxWalkScale = 0.90;
    static constexpr double kMinSteeringRampRate = 1.0;
    static constexpr double kMaxSteeringRampRate = 30.0;

    std::string preset = "fps";

    // Right-stick stepless mouse math parameters
    double mouseDpi = 1600.0;       // Physical mouse DPI [400.0, 16000.0], normalized against 1600 DPI
    double sensitivityX = 1.20;
    double sensitivityY = 1.20;
    bool invertY = false;
    double antiDeadzone = 0.14;     // Radial anti-deadzone [0.00, 0.45]
    double axialDeadzone = 0.08;    // Axial / cross anti-deadzone [0.00, 0.30]
    double curveExponent = 0.85;    // Response curve exponent [0.30, 3.00]
    double maxSpeed = 4200.0;       // Reference normalized counts/sec (at 1600 DPI) for full stick deflection
    double adsMultiplier = 0.60;    // Sensitivity multiplier while holding L2 (ADS) [0.10, 3.00]
    double emaAlpha = 1.00;         // EMA smoothing at 250Hz [0.05, 1.00], 1.0 = raw direct
    int stopTimeoutMs = 10;         // Zero-Coast Stop threshold [4, 24] ms
    double carryOverMaxMs = 45.0;   // Flick carry-over anti-negative-acceleration pool cap [0.0, 120.0] ms
    double flickBoost = 0.0;        // Optional high-speed flick gain [0.0, 1.5], 0.0 = pure linear muscle memory

    // Left-stick & vehicle parameters
    double walkScale = 0.50;           // FPS slow-walk scale while holding WalkSlow
    double steeringRampRate = 5.0;     // Vehicle A/D steering ramp speed (full-range/sec)
    bool vehicleMouseToBumpers = true; // Vehicle mode: RMB->L1 (aim), LMB->R1 (fire)
    bool vehicleSpaceHandbrake = true; // Vehicle mode: Space -> R1 (handbrake), suppresses Cross/Square
    bool autoVehicleOnTriangle = false;// Pressing Triangle (enter/exit vehicle) auto-toggles vehicleMode

    // Capture toggle shortcut (default F6; avoids Veyra F8 recording conflict)
    KbmKeyCode toggleCaptureKey = kbm_key::F6;
    // In-app keybinding cheatsheet overlay shortcut (default F1)
    KbmKeyCode cheatsheetKey = kbm_key::F1;

    // Bindings indexed by KbmAction
    std::array<KbmBindingPair, kKbmActionCount> bindings{};

    KbmBindingPair& binding(KbmAction action) noexcept {
        return bindings[static_cast<std::size_t>(action)];
    }
    const KbmBindingPair& binding(KbmAction action) const noexcept {
        return bindings[static_cast<std::size_t>(action)];
    }

    // Sets slot (0=primary, 1=secondary) and clears any conflicting action binding.
    void setBinding(KbmAction action, int slot, KbmKeyCode key) noexcept;

    SteplessKbmConfig sanitized() const noexcept;

    bool operator==(const SteplessKbmConfig&) const = default;
};

// Built-in presets: "fps" (default), "tps", "vehicle", "gta_pc".
SteplessKbmConfig makeKbmPreset(KbmPresetId id);
std::optional<KbmPresetId> kbmPresetFromId(std::string_view id) noexcept;
std::string_view kbmPresetIdString(KbmPresetId id) noexcept;

// Action & key metadata helpers (pure C++20, no Win32/Qt).
std::string_view kbmActionId(KbmAction action) noexcept;
std::optional<KbmAction> kbmActionFromId(std::string_view id) noexcept;
std::string kbmKeyLabel(KbmKeyCode key);

// Self-contained JSON serialization / deserialization (zero external dependencies).
std::string serializeKbmConfigJson(const SteplessKbmConfig& config);
std::optional<SteplessKbmConfig> deserializeKbmConfigJson(std::string_view json, std::string* errorOut = nullptr);

// Pure response-curve math shared by runtime and UI preview graphs.
// Maps normalized speed s in [0, 1] -> stick magnitude in [0, 1].
double evalSteplessResponseMagnitude(
    double normalizedSpeed, double antiDeadzone, double curveExponent, double flickBoost = 0.0) noexcept;
std::vector<std::pair<double, double>> sampleSteplessResponseCurve(
    double antiDeadzone, double curveExponent, std::size_t steps = 64, double flickBoost = 0.0);

enum class KbmKeyResult : std::uint8_t {
    Ignored = 0,
    Consumed,
    ToggleCaptureRequested,
    EmergencyReleaseRequested,
    ModeToggled,
    CheatsheetToggleRequested
};

struct SteplessKbmDiagnostics {
    bool vehicleMode = false;
    bool adsActive = false;
    bool slowWalkActive = false;
    bool emergencyChordActive = false;
    bool turnSpeedCapped = false;
    double saturationRatio = 0.0;
    double carryOverRemainingMs = 0.0;
    double rightNormX = 0.0;
    double rightNormY = 0.0;
    double leftNormX = 0.0;
    double leftNormY = 0.0;
    double rawVelocityX = 0.0;
    double rawVelocityY = 0.0;
    double smoothedVelocityX = 0.0;
    double smoothedVelocityY = 0.0;
};

// Pure C++20 stepless keyboard & mouse -> DualSense ControllerState mapper.
// Thread-safety: single-owner (UI / 250 Hz poll thread).
class SteplessKbmMapper {
public:
    explicit SteplessKbmMapper(SteplessKbmConfig config = makeKbmPreset(KbmPresetId::Fps));

    const SteplessKbmConfig& config() const noexcept { return config_; }
    void setConfig(const SteplessKbmConfig& config) noexcept;

    bool vehicleMode() const noexcept { return vehicleMode_; }
    void setVehicleMode(bool on) noexcept;

    // Input ingestion (called from Raw Input / message filter).
    // Returns whether a control action (toggle capture / emergency release / mode toggle) fired.
    KbmKeyResult onKey(std::uint32_t scanCode, bool extended, bool down, HostTime now100ns) noexcept;
    KbmKeyResult onKeyCode(KbmKeyCode key, bool down, HostTime now100ns) noexcept;
    void onMouseButton(int button, bool down, HostTime now100ns) noexcept;
    void onMouseMove(int dx, int dy, HostTime now100ns) noexcept;
    void onMouseWheel(int delta, HostTime now100ns) noexcept;

    // Clear all held keys, mouse velocity, wheel pulses, and steering ramp (on release / focus loss).
    void resetInput() noexcept;

    // Evaluate current DualSense ControllerState at timestamp now100ns (monotonic 100ns ticks).
    ControllerState poll(HostTime now100ns) noexcept;

    SteplessKbmDiagnostics diagnostics() const noexcept { return diag_; }

    // Coexistence helper: merges physical gamepad state and KBM state.
    // Preserves physical DualSense gyro/accel/touchpad telemetry when both are active.
    static ControllerState merge(const ControllerState& pad, const ControllerState& kbm) noexcept;

private:
    static constexpr std::size_t kMaxHeldKeys = 32;
    static constexpr HostTime kWheelPulseDuration100ns = 480000; // 48 ms

    bool isRawKeyHeld(KbmKeyCode key) const noexcept;
    void setRawKeyHeld(KbmKeyCode key, bool down) noexcept;
    bool isActionPressed(KbmAction action, HostTime now100ns, bool suppressModifiers, KbmKeyCode suppressedKey = kKeyUnbound) const noexcept;
    bool isEmergencyModifierChordHeld() const noexcept;
    bool isCtrlHeld() const noexcept;
    bool isAltHeld() const noexcept;
    bool isShiftHeld() const noexcept;
    static bool isModifierKey(KbmKeyCode key) noexcept;

    SteplessKbmConfig config_;
    bool vehicleMode_ = false;

    std::array<KbmKeyCode, kMaxHeldKeys> heldKeys_{};
    std::size_t heldCount_ = 0;

    // Scroll wheel pulse expiration timestamps (0 = inactive).
    HostTime wheelUpUntil_ = 0;
    HostTime wheelDownUntil_ = 0;

    // Swallowed key-up tracking for hotkeys (toggle capture / cheatsheet / emergency release).
    KbmKeyCode swallowedToggleUp_ = kKeyUnbound;
    KbmKeyCode swallowedCheatsheetUp_ = kKeyUnbound;
    bool swallowedEmergencyZUp_ = false;

    // Raw mouse accumulator & velocity estimator.
    double accumDx_ = 0.0;
    double accumDy_ = 0.0;
    bool hasMouseMotion_ = false;
    HostTime lastMouseEvent_ = 0;
    HostTime lastPollTime_ = 0;
    bool hasPollTime_ = false;
    double pendingDtSec_ = 0.0;

    double smoothedVx_ = 0.0;
    double smoothedVy_ = 0.0;
    double carryX_ = 0.0;
    double carryY_ = 0.0;
    bool stickMoving_ = false;

    // Vehicle smooth steering state [-1.0, 1.0].
    double vehicleSteer_ = 0.0;

    SteplessKbmDiagnostics diag_{};
};

} // namespace veyra::remoteplay
