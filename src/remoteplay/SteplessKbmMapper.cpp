// SPDX-License-Identifier: GPL-3.0-only
#include "veyra/remoteplay/SteplessKbmMapper.h"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <iomanip>
#include <limits>
#include <sstream>

namespace veyra::remoteplay {

namespace {

constexpr double kNominalPollSec = 0.004; // 250 Hz (4 ms)
constexpr double kMinDtSec = 0.001;       // 1 ms floor to prevent divide-by-tiny-dt spikes
constexpr double kMaxDtSec = 0.050;       // 50 ms ceiling across UI stalls
constexpr HostTime k100nsPerMs = 10000;
constexpr double kSecondsPer100ns = 1e-7;

double clampFinite(double value, double lo, double hi, double fallback) noexcept {
    if (!std::isfinite(value)) return fallback;
    return std::clamp(value, lo, hi);
}

std::int16_t toStickAxis(double normalized) noexcept {
    if (!std::isfinite(normalized)) return 0;
    const double clamped = std::clamp(normalized, -1.0, 1.0);
    const long rounded = std::lround(clamped * 32767.0);
    return static_cast<std::int16_t>(std::clamp<long>(rounded, -32767L, 32767L));
}

bool validKeyCode(KbmKeyCode code) noexcept {
    if (code == kKeyUnbound) return true;
    if (isKeyboardKey(code)) return (code & 0xFFu) != 0u;
    switch (code) {
    case kbm_key::MouseLeft:
    case kbm_key::MouseMiddle:
    case kbm_key::MouseRight:
    case kbm_key::MouseX1:
    case kbm_key::MouseX2:
    case kbm_key::MouseWheelUp:
    case kbm_key::MouseWheelDown:
        return true;
    default:
        return false;
    }
}

struct ActionMeta {
    KbmAction action;
    std::string_view id;
};

constexpr std::array<ActionMeta, kKbmActionCount> kActionTable{{
    {KbmAction::Cross, "cross"},
    {KbmAction::Circle, "circle"},
    {KbmAction::Square, "square"},
    {KbmAction::Triangle, "triangle"},
    {KbmAction::DpadUp, "dpadUp"},
    {KbmAction::DpadDown, "dpadDown"},
    {KbmAction::DpadLeft, "dpadLeft"},
    {KbmAction::DpadRight, "dpadRight"},
    {KbmAction::L1, "l1"},
    {KbmAction::R1, "r1"},
    {KbmAction::L2, "l2"},
    {KbmAction::R2, "r2"},
    {KbmAction::L3, "l3"},
    {KbmAction::R3, "r3"},
    {KbmAction::L3R3, "l3r3"},
    {KbmAction::Options, "options"},
    {KbmAction::Share, "share"},
    {KbmAction::Touchpad, "touchpad"},
    {KbmAction::PS, "ps"},
    {KbmAction::MoveUp, "moveUp"},
    {KbmAction::MoveDown, "moveDown"},
    {KbmAction::MoveLeft, "moveLeft"},
    {KbmAction::MoveRight, "moveRight"},
    {KbmAction::WalkSlow, "walkSlow"},
    {KbmAction::ToggleMode, "toggleMode"},
}};

// Minimal, strict, self-contained JSON parser (no third-party dependencies).
class JsonParser {
public:
    explicit JsonParser(std::string_view text) noexcept : text_(text) {}

    bool skipWs() noexcept {
        while (pos_ < text_.size()) {
            const char c = text_[pos_];
            if (c == ' ' || c == '\t' || c == '\r' || c == '\n') {
                ++pos_;
            } else {
                break;
            }
        }
        return pos_ < text_.size();
    }

    bool eof() noexcept {
        skipWs();
        return pos_ >= text_.size();
    }

    bool consume(char expected) noexcept {
        if (!skipWs() || text_[pos_] != expected) return false;
        ++pos_;
        return true;
    }

    char peek() noexcept {
        if (!skipWs()) return '\0';
        return text_[pos_];
    }

    bool parseString(std::string& out) {
        if (!consume('"')) return false;
        out.clear();
        while (pos_ < text_.size()) {
            const char c = text_[pos_++];
            if (c == '"') return true;
            if (static_cast<unsigned char>(c) < 0x20u) return false;
            if (c == '\\') {
                if (pos_ >= text_.size()) return false;
                const char esc = text_[pos_++];
                switch (esc) {
                case '"': out.push_back('"'); break;
                case '\\': out.push_back('\\'); break;
                case '/': out.push_back('/'); break;
                case 'b': out.push_back('\b'); break;
                case 'f': out.push_back('\f'); break;
                case 'n': out.push_back('\n'); break;
                case 'r': out.push_back('\r'); break;
                case 't': out.push_back('\t'); break;
                case 'u': {
                    if (pos_ + 4 > text_.size()) return false;
                    std::uint32_t cp = 0;
                    for (int k = 0; k < 4; ++k) {
                        const char h = text_[pos_++];
                        cp <<= 4;
                        if (h >= '0' && h <= '9') cp |= static_cast<std::uint32_t>(h - '0');
                        else if (h >= 'a' && h <= 'f') cp |= static_cast<std::uint32_t>(h - 'a' + 10);
                        else if (h >= 'A' && h <= 'F') cp |= static_cast<std::uint32_t>(h - 'A' + 10);
                        else return false;
                    }
                    if (cp < 0x80u) {
                        out.push_back(static_cast<char>(cp));
                    } else if (cp < 0x800u) {
                        out.push_back(static_cast<char>(0xC0u | (cp >> 6)));
                        out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
                    } else {
                        out.push_back(static_cast<char>(0xE0u | (cp >> 12)));
                        out.push_back(static_cast<char>(0x80u | ((cp >> 6) & 0x3Fu)));
                        out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
                    }
                    break;
                }
                default: return false;
                }
            } else {
                out.push_back(c);
            }
        }
        return false;
    }

    bool parseBool(bool& out) noexcept {
        if (!skipWs()) return false;
        if (text_.substr(pos_, 4) == "true") {
            pos_ += 4;
            out = true;
            return true;
        }
        if (text_.substr(pos_, 5) == "false") {
            pos_ += 5;
            out = false;
            return true;
        }
        return false;
    }

    bool parseNumber(double& out) {
        if (!skipWs()) return false;
        const std::size_t start = pos_;
        if (pos_ < text_.size() && text_[pos_] == '-') ++pos_;
        if (pos_ >= text_.size() || !std::isdigit(static_cast<unsigned char>(text_[pos_]))) return false;
        if (text_[pos_] == '0') {
            ++pos_;
        } else {
            while (pos_ < text_.size() && std::isdigit(static_cast<unsigned char>(text_[pos_]))) ++pos_;
        }
        if (pos_ < text_.size() && text_[pos_] == '.') {
            ++pos_;
            if (pos_ >= text_.size() || !std::isdigit(static_cast<unsigned char>(text_[pos_]))) return false;
            while (pos_ < text_.size() && std::isdigit(static_cast<unsigned char>(text_[pos_]))) ++pos_;
        }
        if (pos_ < text_.size() && (text_[pos_] == 'e' || text_[pos_] == 'E')) {
            ++pos_;
            if (pos_ < text_.size() && (text_[pos_] == '+' || text_[pos_] == '-')) ++pos_;
            if (pos_ >= text_.size() || !std::isdigit(static_cast<unsigned char>(text_[pos_]))) return false;
            while (pos_ < text_.size() && std::isdigit(static_cast<unsigned char>(text_[pos_]))) ++pos_;
        }
        std::string token(text_.substr(start, pos_ - start));
        char* endPtr = nullptr;
        const double val = std::strtod(token.c_str(), &endPtr);
        if (!endPtr || static_cast<std::size_t>(endPtr - token.c_str()) != token.size() || !std::isfinite(val)) {
            return false;
        }
        out = val;
        return true;
    }

    bool parseUInt32(std::uint32_t& out) {
        double v = 0.0;
        if (!parseNumber(v)) return false;
        if (v < 0.0 || v > static_cast<double>(std::numeric_limits<std::uint32_t>::max()) || std::floor(v) != v) {
            return false;
        }
        out = static_cast<std::uint32_t>(v);
        return true;
    }

    bool parseInt(int& out) {
        double v = 0.0;
        if (!parseNumber(v)) return false;
        if (v < static_cast<double>(std::numeric_limits<int>::min()) ||
            v > static_cast<double>(std::numeric_limits<int>::max()) ||
            std::floor(v) != v) {
            return false;
        }
        out = static_cast<int>(v);
        return true;
    }

    bool skipValue(int depth = 0) {
        if (depth > 32) return false;
        const char c = peek();
        if (c == '\0') return false;
        if (c == '"') {
            std::string dummy;
            return parseString(dummy);
        }
        if (c == 't' || c == 'f') {
            bool dummy = false;
            return parseBool(dummy);
        }
        if (c == 'n') {
            if (text_.substr(pos_, 4) == "null") {
                pos_ += 4;
                return true;
            }
            return false;
        }
        if (c == '{') {
            ++pos_;
            if (consume('}')) return true;
            for (;;) {
                std::string k;
                if (!parseString(k) || !consume(':') || !skipValue(depth + 1)) return false;
                if (consume('}')) return true;
                if (!consume(',')) return false;
            }
        }
        if (c == '[') {
            ++pos_;
            if (consume(']')) return true;
            for (;;) {
                if (!skipValue(depth + 1)) return false;
                if (consume(']')) return true;
                if (!consume(',')) return false;
            }
        }
        double dummy = 0.0;
        return parseNumber(dummy);
    }

private:
    std::string_view text_;
    std::size_t pos_ = 0;
};

std::string jsonEscape(std::string_view s) {
    std::string out;
    out.reserve(s.size() + 2);
    out.push_back('"');
    for (const char c : s) {
        switch (c) {
        case '"': out += "\\\""; break;
        case '\\': out += "\\\\"; break;
        case '\n': out += "\\n"; break;
        case '\r': out += "\\r"; break;
        case '\t': out += "\\t"; break;
        default:
            if (static_cast<unsigned char>(c) < 0x20u) {
                char buf[8];
                std::snprintf(buf, sizeof(buf), "\\u%04x", static_cast<unsigned>(static_cast<unsigned char>(c)));
                out += buf;
            } else {
                out.push_back(c);
            }
            break;
        }
    }
    out.push_back('"');
    return out;
}

} // namespace

void SteplessKbmConfig::setBinding(KbmAction action, int slot, KbmKeyCode key) noexcept {
    if (slot != 0 && slot != 1) return;
    const KbmKeyCode clean = validKeyCode(key) ? key : kKeyUnbound;
    if (clean != kKeyUnbound) {
        for (auto& pair : bindings) {
            if (pair.primary == clean) pair.primary = kKeyUnbound;
            if (pair.secondary == clean) pair.secondary = kKeyUnbound;
        }
    }
    auto& target = binding(action);
    if (slot == 0) target.primary = clean;
    else target.secondary = clean;
}

SteplessKbmConfig SteplessKbmConfig::sanitized() const noexcept {
    SteplessKbmConfig out = *this;
    if (out.preset != "fps" && out.preset != "tps" && out.preset != "vehicle" && out.preset != "gta_pc" && out.preset != "custom") {
        out.preset = "custom";
    }
    out.mouseDpi = clampFinite(out.mouseDpi, kMinMouseDpi, kMaxMouseDpi, kReferenceMouseDpi);
    out.sensitivityX = clampFinite(out.sensitivityX, kMinSensitivity, kMaxSensitivity, 1.20);
    out.sensitivityY = clampFinite(out.sensitivityY, kMinSensitivity, kMaxSensitivity, 1.20);
    out.antiDeadzone = clampFinite(out.antiDeadzone, kMinAntiDeadzone, kMaxAntiDeadzone, 0.14);
    out.axialDeadzone = clampFinite(out.axialDeadzone, kMinAxialDeadzone, kMaxAxialDeadzone, 0.08);
    out.curveExponent = clampFinite(out.curveExponent, kMinCurveExponent, kMaxCurveExponent, 0.85);
    out.maxSpeed = clampFinite(out.maxSpeed, kMinMaxSpeed, kMaxMaxSpeed, 4200.0);
    out.adsMultiplier = clampFinite(out.adsMultiplier, kMinAdsMultiplier, kMaxAdsMultiplier, 0.60);
    out.emaAlpha = clampFinite(out.emaAlpha, kMinEmaAlpha, kMaxEmaAlpha, 1.00);
    out.stopTimeoutMs = std::clamp(out.stopTimeoutMs, kMinStopTimeoutMs, kMaxStopTimeoutMs);
    out.carryOverMaxMs = clampFinite(out.carryOverMaxMs, kMinCarryOverMaxMs, kMaxCarryOverMaxMs, 45.0);
    out.flickBoost = clampFinite(out.flickBoost, kMinFlickBoost, kMaxFlickBoost, 0.0);
    out.walkScale = clampFinite(out.walkScale, kMinWalkScale, kMaxWalkScale, 0.50);
    out.steeringRampRate = clampFinite(out.steeringRampRate, kMinSteeringRampRate, kMaxSteeringRampRate, 5.0);
    if (!isKeyboardKey(out.toggleCaptureKey)) {
        out.toggleCaptureKey = kbm_key::F6;
    }
    if (!isKeyboardKey(out.cheatsheetKey)) {
        out.cheatsheetKey = kbm_key::F1;
    }
    if (out.cheatsheetKey == out.toggleCaptureKey) {
        out.cheatsheetKey = (out.toggleCaptureKey != kbm_key::F1) ? kbm_key::F1 : kbm_key::F2;
    }
    for (auto& pair : out.bindings) {
        if (!validKeyCode(pair.primary)) pair.primary = kKeyUnbound;
        if (!validKeyCode(pair.secondary)) pair.secondary = kKeyUnbound;
        if (pair.primary != kKeyUnbound && pair.primary == pair.secondary) {
            pair.secondary = kKeyUnbound;
        }
    }
    return out;
}

SteplessKbmConfig makeKbmPreset(KbmPresetId id) {
    SteplessKbmConfig cfg;
    using namespace kbm_key;

    // Shared V2/V3 physical speed, axial anti-deadzone & anti-negative-acceleration defaults across presets.
    cfg.mouseDpi = SteplessKbmConfig::kReferenceMouseDpi;
    cfg.axialDeadzone = 0.08;
    cfg.carryOverMaxMs = 45.0;
    cfg.flickBoost = 0.0;
    cfg.vehicleSpaceHandbrake = true;
    cfg.autoVehicleOnTriangle = false;
    cfg.toggleCaptureKey = F6;
    cfg.cheatsheetKey = F1;

    // Shared movement, D-Pad & system keys across baseline presets (GtaPc overrides where needed).
    cfg.binding(KbmAction::MoveUp) = {W, kKeyUnbound};
    cfg.binding(KbmAction::MoveDown) = {S, kKeyUnbound};
    cfg.binding(KbmAction::MoveLeft) = {A, kKeyUnbound};
    cfg.binding(KbmAction::MoveRight) = {D, kKeyUnbound};
    cfg.binding(KbmAction::L3) = {LShift, kKeyUnbound};
    cfg.binding(KbmAction::L3R3) = {CapsLock, kKeyUnbound};
    cfg.binding(KbmAction::WalkSlow) = {LAlt, kKeyUnbound};

    cfg.binding(KbmAction::DpadUp) = {Digit1, ArrowUp};
    cfg.binding(KbmAction::DpadRight) = {Digit2, ArrowRight};
    cfg.binding(KbmAction::DpadDown) = {Digit3, ArrowDown};
    cfg.binding(KbmAction::DpadLeft) = {Digit4, ArrowLeft};

    cfg.binding(KbmAction::Touchpad) = {M, Tab};
    cfg.binding(KbmAction::Options) = {Esc, kKeyUnbound};
    cfg.binding(KbmAction::Share) = {F12, kKeyUnbound};
    cfg.binding(KbmAction::PS) = {Home, kKeyUnbound};
    cfg.binding(KbmAction::ToggleMode) = {B, kKeyUnbound};

    switch (id) {
    case KbmPresetId::Tps:
        cfg.preset = "tps";
        cfg.sensitivityX = 1.00;
        cfg.sensitivityY = 0.90;
        cfg.antiDeadzone = 0.12;
        cfg.curveExponent = 1.00;
        cfg.maxSpeed = 4200.0;
        cfg.adsMultiplier = 0.65;
        cfg.emaAlpha = 0.65;
        cfg.stopTimeoutMs = 12;
        cfg.walkScale = 0.50;
        cfg.steeringRampRate = 5.0;
        cfg.vehicleMouseToBumpers = true;

        cfg.binding(KbmAction::Cross) = {E, F};
        cfg.binding(KbmAction::Circle) = {Space, LCtrl};
        cfg.binding(KbmAction::Square) = {R, kKeyUnbound};
        cfg.binding(KbmAction::Triangle) = {Q, MouseWheelUp};
        cfg.binding(KbmAction::R2) = {MouseLeft, kKeyUnbound};
        cfg.binding(KbmAction::L2) = {MouseRight, kKeyUnbound};
        cfg.binding(KbmAction::L1) = {C, MouseX1};
        cfg.binding(KbmAction::R1) = {G, MouseX2};
        cfg.binding(KbmAction::R3) = {MouseMiddle, V};
        break;

    case KbmPresetId::Vehicle:
        cfg.preset = "vehicle";
        cfg.sensitivityX = 1.00;
        cfg.sensitivityY = 1.00;
        cfg.antiDeadzone = 0.15;
        cfg.curveExponent = 0.90;
        cfg.maxSpeed = 4200.0;
        cfg.adsMultiplier = 0.65;
        cfg.emaAlpha = 0.65;
        cfg.stopTimeoutMs = 12;
        cfg.walkScale = 0.50;
        cfg.steeringRampRate = 4.5;
        cfg.vehicleMouseToBumpers = true;

        cfg.binding(KbmAction::Cross) = {Space, kKeyUnbound};
        cfg.binding(KbmAction::Circle) = {C, LCtrl};
        cfg.binding(KbmAction::Square) = {R, kKeyUnbound};
        cfg.binding(KbmAction::Triangle) = {F, E};
        cfg.binding(KbmAction::R2) = {MouseLeft, kKeyUnbound};
        cfg.binding(KbmAction::L2) = {MouseRight, kKeyUnbound};
        cfg.binding(KbmAction::L1) = {Tab, Q};
        cfg.binding(KbmAction::R1) = {G, MouseX1};
        cfg.binding(KbmAction::R3) = {V, MouseMiddle};
        cfg.binding(KbmAction::Touchpad) = {M, kKeyUnbound};
        break;

    case KbmPresetId::GtaPc:
        cfg.preset = "gta_pc";
        cfg.sensitivityX = 1.60;
        cfg.sensitivityY = 2.40;
        cfg.antiDeadzone = 0.14;
        cfg.axialDeadzone = 0.10;
        cfg.curveExponent = 0.90;
        cfg.maxSpeed = 4200.0;
        cfg.adsMultiplier = 1.40;
        cfg.emaAlpha = 1.00;
        cfg.carryOverMaxMs = 45.0;
        cfg.flickBoost = 0.0;
        cfg.stopTimeoutMs = 10;
        cfg.walkScale = 0.50;
        cfg.steeringRampRate = 4.5;
        cfg.vehicleMouseToBumpers = true;
        cfg.vehicleSpaceHandbrake = true;
        cfg.autoVehicleOnTriangle = true;

        cfg.binding(KbmAction::Cross) = {LShift, kKeyUnbound};
        cfg.binding(KbmAction::Square) = {Space, kKeyUnbound};
        cfg.binding(KbmAction::Circle) = {R, kKeyUnbound};
        cfg.binding(KbmAction::Triangle) = {F, kKeyUnbound};
        cfg.binding(KbmAction::R1) = {Q, kKeyUnbound};
        cfg.binding(KbmAction::L1) = {Tab, kKeyUnbound};
        cfg.binding(KbmAction::L2) = {MouseRight, kKeyUnbound};
        cfg.binding(KbmAction::R2) = {MouseLeft, kKeyUnbound};
        cfg.binding(KbmAction::L3) = {LCtrl, kKeyUnbound};
        cfg.binding(KbmAction::R3) = {C, kKeyUnbound};
        cfg.binding(KbmAction::L3R3) = {CapsLock, kKeyUnbound};
        cfg.binding(KbmAction::Touchpad) = {V, kKeyUnbound};
        cfg.binding(KbmAction::DpadRight) = {E, ArrowRight};
        cfg.binding(KbmAction::DpadLeft) = {G, ArrowLeft};
        cfg.binding(KbmAction::DpadUp) = {ArrowUp, MouseMiddle};
        cfg.binding(KbmAction::DpadDown) = {LAlt, ArrowDown};
        cfg.binding(KbmAction::Options) = {Esc, P};
        cfg.binding(KbmAction::Share) = {F12, kKeyUnbound};
        cfg.binding(KbmAction::PS) = {Home, kKeyUnbound};
        cfg.binding(KbmAction::ToggleMode) = {B, kKeyUnbound};
        cfg.binding(KbmAction::WalkSlow) = {Z, kKeyUnbound};
        break;

    case KbmPresetId::Fps:
    case KbmPresetId::Custom:
    default:
        cfg.preset = "fps";
        cfg.sensitivityX = 1.20;
        cfg.sensitivityY = 1.20;
        cfg.antiDeadzone = 0.14;
        cfg.curveExponent = 0.85;
        cfg.maxSpeed = 4200.0;
        cfg.adsMultiplier = 0.60;
        cfg.emaAlpha = 1.00;
        cfg.stopTimeoutMs = 10;
        cfg.walkScale = 0.50;
        cfg.steeringRampRate = 5.0;
        cfg.vehicleMouseToBumpers = true;

        cfg.binding(KbmAction::Cross) = {Space, kKeyUnbound};
        cfg.binding(KbmAction::Circle) = {LCtrl, C};
        cfg.binding(KbmAction::Square) = {R, kKeyUnbound};
        cfg.binding(KbmAction::Triangle) = {E, F};
        cfg.binding(KbmAction::R2) = {MouseLeft, kKeyUnbound};
        cfg.binding(KbmAction::L2) = {MouseRight, kKeyUnbound};
        cfg.binding(KbmAction::L1) = {Q, kKeyUnbound};
        cfg.binding(KbmAction::R1) = {G, kKeyUnbound};
        cfg.binding(KbmAction::R3) = {V, MouseMiddle};
        break;
    }

    return cfg.sanitized();
}

std::optional<KbmPresetId> kbmPresetFromId(std::string_view id) noexcept {
    if (id == "fps") return KbmPresetId::Fps;
    if (id == "tps") return KbmPresetId::Tps;
    if (id == "vehicle") return KbmPresetId::Vehicle;
    if (id == "gta_pc") return KbmPresetId::GtaPc;
    if (id == "custom") return KbmPresetId::Custom;
    return std::nullopt;
}

std::string_view kbmPresetIdString(KbmPresetId id) noexcept {
    switch (id) {
    case KbmPresetId::Fps: return "fps";
    case KbmPresetId::Tps: return "tps";
    case KbmPresetId::Vehicle: return "vehicle";
    case KbmPresetId::GtaPc: return "gta_pc";
    case KbmPresetId::Custom: return "custom";
    }
    return "fps";
}

std::string_view kbmActionId(KbmAction action) noexcept {
    const auto index = static_cast<std::size_t>(action);
    if (index >= kActionTable.size()) return "";
    return kActionTable[index].id;
}

std::optional<KbmAction> kbmActionFromId(std::string_view id) noexcept {
    for (const auto& entry : kActionTable) {
        if (entry.id == id) return entry.action;
    }
    return std::nullopt;
}

std::string kbmKeyLabel(KbmKeyCode key) {
    using namespace kbm_key;
    switch (key) {
    case kKeyUnbound: return "";
    case Esc: return "Esc";
    case Digit1: return "1";
    case Digit2: return "2";
    case Digit3: return "3";
    case Digit4: return "4";
    case Digit5: return "5";
    case 0x07u: return "6";
    case 0x08u: return "7";
    case 0x09u: return "8";
    case 0x0Au: return "9";
    case 0x0Bu: return "0";
    case 0x0Cu: return "-";
    case 0x0Du: return "=";
    case 0x0Eu: return "Backspace";
    case Tab: return "Tab";
    case Q: return "Q";
    case W: return "W";
    case E: return "E";
    case R: return "R";
    case T: return "T";
    case Y: return "Y";
    case U: return "U";
    case I: return "I";
    case O: return "O";
    case P: return "P";
    case Enter: return "Enter";
    case LCtrl: return "LCtrl";
    case A: return "A";
    case S: return "S";
    case D: return "D";
    case F: return "F";
    case G: return "G";
    case H: return "H";
    case J: return "J";
    case K: return "K";
    case L: return "L";
    case LShift: return "LShift";
    case Z: return "Z";
    case X: return "X";
    case C: return "C";
    case V: return "V";
    case B: return "B";
    case N: return "N";
    case M: return "M";
    case RShift: return "RShift";
    case LAlt: return "LAlt";
    case Space: return "Space";
    case CapsLock: return "CapsLock";
    case F1: return "F1";
    case F2: return "F2";
    case F3: return "F3";
    case F4: return "F4";
    case F5: return "F5";
    case F6: return "F6";
    case F7: return "F7";
    case F8: return "F8";
    case F9: return "F9";
    case F10: return "F10";
    case F11: return "F11";
    case F12: return "F12";
    case RCtrl: return "RCtrl";
    case RAlt: return "RAlt";
    case Home: return "Home";
    case ArrowUp: return "Up";
    case PageUp: return "PgUp";
    case ArrowLeft: return "Left";
    case ArrowRight: return "Right";
    case End: return "End";
    case ArrowDown: return "Down";
    case PageDown: return "PgDn";
    case Insert: return "Insert";
    case Delete: return "Delete";
    case MouseLeft: return "LMB";
    case MouseMiddle: return "MMB";
    case MouseRight: return "RMB";
    case MouseX1: return "Mouse4";
    case MouseX2: return "Mouse5";
    case MouseWheelUp: return "WheelUp";
    case MouseWheelDown: return "WheelDown";
    default: {
        char buf[16];
        std::snprintf(buf, sizeof(buf), "SC_0x%03X", static_cast<unsigned>(key));
        return std::string(buf);
    }
    }
}

std::string serializeKbmConfigJson(const SteplessKbmConfig& rawConfig) {
    const SteplessKbmConfig cfg = rawConfig.sanitized();
    std::ostringstream os;
    os.imbue(std::locale::classic());
    os << std::fixed << std::setprecision(4);
    os << "{\n";
    os << "  \"version\": 1,\n";
    os << "  \"configVersion\": " << SteplessKbmConfig::kCurrentConfigVersion << ",\n";
    os << "  \"preset\": " << jsonEscape(cfg.preset) << ",\n";
    os << "  \"mouseDpi\": " << cfg.mouseDpi << ",\n";
    os << "  \"sensitivityX\": " << cfg.sensitivityX << ",\n";
    os << "  \"sensitivityY\": " << cfg.sensitivityY << ",\n";
    os << "  \"invertY\": " << (cfg.invertY ? "true" : "false") << ",\n";
    os << "  \"antiDeadzone\": " << cfg.antiDeadzone << ",\n";
    os << "  \"axialDeadzone\": " << cfg.axialDeadzone << ",\n";
    os << "  \"curveExponent\": " << cfg.curveExponent << ",\n";
    os << "  \"maxSpeed\": " << cfg.maxSpeed << ",\n";
    os << "  \"adsMultiplier\": " << cfg.adsMultiplier << ",\n";
    os << "  \"emaAlpha\": " << cfg.emaAlpha << ",\n";
    os << "  \"stopTimeoutMs\": " << cfg.stopTimeoutMs << ",\n";
    os << "  \"carryOverMaxMs\": " << cfg.carryOverMaxMs << ",\n";
    os << "  \"flickBoost\": " << cfg.flickBoost << ",\n";
    os << "  \"walkScale\": " << cfg.walkScale << ",\n";
    os << "  \"steeringRampRate\": " << cfg.steeringRampRate << ",\n";
    os << "  \"vehicleMouseToBumpers\": " << (cfg.vehicleMouseToBumpers ? "true" : "false") << ",\n";
    os << "  \"vehicleSpaceHandbrake\": " << (cfg.vehicleSpaceHandbrake ? "true" : "false") << ",\n";
    os << "  \"autoVehicleOnTriangle\": " << (cfg.autoVehicleOnTriangle ? "true" : "false") << ",\n";
    os << "  \"toggleCaptureKey\": " << cfg.toggleCaptureKey << ",\n";
    os << "  \"cheatsheetKey\": " << cfg.cheatsheetKey << ",\n";
    os << "  \"bindings\": {\n";
    for (std::size_t idx = 0; idx < kActionTable.size(); ++idx) {
        const auto& meta = kActionTable[idx];
        const auto& pair = cfg.bindings[idx];
        os << "    " << jsonEscape(meta.id) << ": [" << pair.primary << ", " << pair.secondary << "]";
        if (idx + 1 < kActionTable.size()) os << ",";
        os << "\n";
    }
    os << "  }\n";
    os << "}\n";
    return os.str();
}

std::optional<SteplessKbmConfig> deserializeKbmConfigJson(std::string_view json, std::string* errorOut) {
    auto fail = [&](std::string_view msg) -> std::optional<SteplessKbmConfig> {
        if (errorOut) *errorOut = std::string(msg);
        return std::nullopt;
    };

    JsonParser p(json);
    if (!p.consume('{')) return fail("expected JSON object");

    // Start from default FPS preset so partial configs stay complete and valid.
    SteplessKbmConfig cfg = makeKbmPreset(KbmPresetId::Fps);
    bool seenVersion = false;
    int version = 1;
    int configVersion = 1;

    if (!p.consume('}')) {
        for (;;) {
            std::string key;
            if (!p.parseString(key)) return fail("expected property name");
            if (!p.consume(':')) return fail("expected ':' after property name");

            if (key == "version") {
                if (!p.parseInt(version)) return fail("invalid version");
                if (version != 1) return fail("unsupported config version");
                seenVersion = true;
            } else if (key == "configVersion") {
                if (!p.parseInt(configVersion)) return fail("invalid configVersion");
            } else if (key == "preset") {
                if (!p.parseString(cfg.preset)) return fail("invalid preset string");
            } else if (key == "mouseDpi") {
                if (!p.parseNumber(cfg.mouseDpi)) return fail("invalid mouseDpi");
            } else if (key == "sensitivityX") {
                if (!p.parseNumber(cfg.sensitivityX)) return fail("invalid sensitivityX");
            } else if (key == "sensitivityY") {
                if (!p.parseNumber(cfg.sensitivityY)) return fail("invalid sensitivityY");
            } else if (key == "invertY") {
                if (!p.parseBool(cfg.invertY)) return fail("invalid invertY");
            } else if (key == "antiDeadzone") {
                if (!p.parseNumber(cfg.antiDeadzone)) return fail("invalid antiDeadzone");
            } else if (key == "axialDeadzone") {
                if (!p.parseNumber(cfg.axialDeadzone)) return fail("invalid axialDeadzone");
            } else if (key == "curveExponent") {
                if (!p.parseNumber(cfg.curveExponent)) return fail("invalid curveExponent");
            } else if (key == "maxSpeed") {
                if (!p.parseNumber(cfg.maxSpeed)) return fail("invalid maxSpeed");
            } else if (key == "adsMultiplier") {
                if (!p.parseNumber(cfg.adsMultiplier)) return fail("invalid adsMultiplier");
            } else if (key == "emaAlpha") {
                if (!p.parseNumber(cfg.emaAlpha)) return fail("invalid emaAlpha");
            } else if (key == "stopTimeoutMs") {
                if (!p.parseInt(cfg.stopTimeoutMs)) return fail("invalid stopTimeoutMs");
            } else if (key == "carryOverMaxMs") {
                if (!p.parseNumber(cfg.carryOverMaxMs)) return fail("invalid carryOverMaxMs");
            } else if (key == "flickBoost") {
                if (!p.parseNumber(cfg.flickBoost)) return fail("invalid flickBoost");
            } else if (key == "walkScale") {
                if (!p.parseNumber(cfg.walkScale)) return fail("invalid walkScale");
            } else if (key == "steeringRampRate") {
                if (!p.parseNumber(cfg.steeringRampRate)) return fail("invalid steeringRampRate");
            } else if (key == "vehicleMouseToBumpers") {
                if (!p.parseBool(cfg.vehicleMouseToBumpers)) return fail("invalid vehicleMouseToBumpers");
            } else if (key == "vehicleSpaceHandbrake") {
                if (!p.parseBool(cfg.vehicleSpaceHandbrake)) return fail("invalid vehicleSpaceHandbrake");
            } else if (key == "autoVehicleOnTriangle") {
                if (!p.parseBool(cfg.autoVehicleOnTriangle)) return fail("invalid autoVehicleOnTriangle");
            } else if (key == "toggleCaptureKey") {
                if (!p.parseUInt32(cfg.toggleCaptureKey)) return fail("invalid toggleCaptureKey");
            } else if (key == "cheatsheetKey") {
                if (!p.parseUInt32(cfg.cheatsheetKey)) return fail("invalid cheatsheetKey");
            } else if (key == "bindings") {
                if (!p.consume('{')) return fail("expected bindings object");
                if (!p.consume('}')) {
                    for (;;) {
                        std::string actionKey;
                        if (!p.parseString(actionKey)) return fail("expected binding action name");
                        if (!p.consume(':')) return fail("expected ':' after action name");
                        const auto action = kbmActionFromId(actionKey);
                        if (!p.consume('[')) return fail("expected binding key array");
                        KbmBindingPair pair{};
                        int slot = 0;
                        if (!p.consume(']')) {
                            for (;;) {
                                std::uint32_t code = 0;
                                if (!p.parseUInt32(code)) return fail("invalid binding key code");
                                if (slot == 0) pair.primary = code;
                                else if (slot == 1) pair.secondary = code;
                                ++slot;
                                if (p.consume(']')) break;
                                if (!p.consume(',')) return fail("expected ',' or ']' in binding array");
                            }
                        }
                        if (action) cfg.binding(*action) = pair;
                        if (p.consume('}')) break;
                        if (!p.consume(',')) return fail("expected ',' or '}' in bindings");
                    }
                }
            } else {
                // Forward-compatible: skip unknown fields if syntactically valid JSON.
                if (!p.skipValue()) return fail("invalid value for unknown field");
            }

            if (p.consume('}')) break;
            if (!p.consume(',')) return fail("expected ',' or '}'");
        }
    }

    if (!p.eof()) return fail("trailing data after JSON object");
    // Smooth migration from pre-v2 configs: migrate old default F8 (conflicts with Veyra F8 record) -> F6.
    if (configVersion < 2 && cfg.toggleCaptureKey == kbm_key::F8) {
        cfg.toggleCaptureKey = kbm_key::F6;
    }
    (void)seenVersion;
    return cfg.sanitized();
}

double evalSteplessResponseMagnitude(
    double normalizedSpeed, double antiDeadzone, double curveExponent, double flickBoost) noexcept {
    if (!std::isfinite(normalizedSpeed) || normalizedSpeed <= 0.0) return 0.0;
    const double dz = clampFinite(antiDeadzone, SteplessKbmConfig::kMinAntiDeadzone, SteplessKbmConfig::kMaxAntiDeadzone, 0.0);
    const double exp = clampFinite(curveExponent, SteplessKbmConfig::kMinCurveExponent, SteplessKbmConfig::kMaxCurveExponent, 1.0);
    const double fb = clampFinite(flickBoost, SteplessKbmConfig::kMinFlickBoost, SteplessKbmConfig::kMaxFlickBoost, 0.0);
    double s = std::clamp(normalizedSpeed, 0.0, 1.0);
    constexpr double kFlickThreshold = 0.35;
    if (fb > 0.0 && s > kFlickThreshold) {
        const double t = (s - kFlickThreshold) / (1.0 - kFlickThreshold);
        s = std::clamp(s * (1.0 + fb * t * t), 0.0, 1.0);
    }
    const double curved = std::pow(s, exp);
    return std::clamp(dz + (1.0 - dz) * curved, 0.0, 1.0);
}

std::vector<std::pair<double, double>> sampleSteplessResponseCurve(
    double antiDeadzone, double curveExponent, std::size_t steps, double flickBoost) {
    const std::size_t clampedSteps = std::clamp<std::size_t>(steps, 2u, 256u);
    std::vector<std::pair<double, double>> out;
    out.reserve(clampedSteps + 1);
    for (std::size_t i = 0; i <= clampedSteps; ++i) {
        const double x = static_cast<double>(i) / static_cast<double>(clampedSteps);
        const double y = (i == 0u) ? 0.0 : evalSteplessResponseMagnitude(x, antiDeadzone, curveExponent, flickBoost);
        out.emplace_back(x, y);
    }
    return out;
}

// --- SteplessKbmMapper -------------------------------------------------------

SteplessKbmMapper::SteplessKbmMapper(SteplessKbmConfig config)
    : config_(config.sanitized()) {}

void SteplessKbmMapper::setConfig(const SteplessKbmConfig& config) noexcept {
    config_ = config.sanitized();
    const double maxCarryDisp = config_.maxSpeed * (config_.carryOverMaxMs / 1000.0);
    if (maxCarryDisp <= 1e-9) {
        carryX_ = 0.0;
        carryY_ = 0.0;
    } else {
        carryX_ = std::clamp(carryX_, -maxCarryDisp, maxCarryDisp);
        carryY_ = std::clamp(carryY_, -maxCarryDisp, maxCarryDisp);
    }
}

void SteplessKbmMapper::setVehicleMode(bool on) noexcept {
    if (vehicleMode_ == on) return;
    vehicleMode_ = on;
    vehicleSteer_ = 0.0;
    diag_.vehicleMode = vehicleMode_;
}

bool SteplessKbmMapper::isModifierKey(KbmKeyCode key) noexcept {
    using namespace kbm_key;
    return key == LCtrl || key == RCtrl || key == LAlt || key == RAlt || key == LShift || key == RShift;
}

bool SteplessKbmMapper::isRawKeyHeld(KbmKeyCode key) const noexcept {
    if (key == kKeyUnbound) return false;
    for (std::size_t i = 0; i < heldCount_; ++i) {
        if (heldKeys_[i] == key) return true;
    }
    return false;
}

void SteplessKbmMapper::setRawKeyHeld(KbmKeyCode key, bool down) noexcept {
    if (key == kKeyUnbound) return;
    if (down) {
        for (std::size_t i = 0; i < heldCount_; ++i) {
            if (heldKeys_[i] == key) return;
        }
        if (heldCount_ < kMaxHeldKeys) {
            heldKeys_[heldCount_++] = key;
        }
    } else {
        for (std::size_t i = 0; i < heldCount_; ++i) {
            if (heldKeys_[i] == key) {
                heldKeys_[i] = heldKeys_[heldCount_ - 1];
                --heldCount_;
                return;
            }
        }
    }
}

bool SteplessKbmMapper::isCtrlHeld() const noexcept {
    return isRawKeyHeld(kbm_key::LCtrl) || isRawKeyHeld(kbm_key::RCtrl);
}

bool SteplessKbmMapper::isAltHeld() const noexcept {
    return isRawKeyHeld(kbm_key::LAlt) || isRawKeyHeld(kbm_key::RAlt);
}

bool SteplessKbmMapper::isShiftHeld() const noexcept {
    return isRawKeyHeld(kbm_key::LShift) || isRawKeyHeld(kbm_key::RShift);
}

bool SteplessKbmMapper::isEmergencyModifierChordHeld() const noexcept {
    return isCtrlHeld() && isAltHeld() && isShiftHeld();
}

bool SteplessKbmMapper::isActionPressed(
    KbmAction action, HostTime now100ns, bool suppressModifiers, KbmKeyCode suppressedKey) const noexcept {
    const auto checkOne = [&](KbmKeyCode key) -> bool {
        if (key == kKeyUnbound) return false;
        if (suppressedKey != kKeyUnbound && key == suppressedKey) return false;
        if (suppressModifiers && isModifierKey(key)) return false;
        // Suppress Tab while Alt is held (Alt+Tab window switch).
        if (key == kbm_key::Tab && isAltHeld()) return false;
        if (key == kbm_key::MouseWheelUp) return wheelUpUntil_ > 0 && now100ns < wheelUpUntil_;
        if (key == kbm_key::MouseWheelDown) return wheelDownUntil_ > 0 && now100ns < wheelDownUntil_;
        return isRawKeyHeld(key);
    };
    const auto& pair = config_.binding(action);
    return checkOne(pair.primary) || checkOne(pair.secondary);
}

KbmKeyResult SteplessKbmMapper::onKey(std::uint32_t scanCode, bool extended, bool down, HostTime now100ns) noexcept {
    return onKeyCode(makeKeyboardKey(scanCode, extended), down, now100ns);
}

KbmKeyResult SteplessKbmMapper::onKeyCode(KbmKeyCode key, bool down, HostTime now100ns) noexcept {
    (void)now100ns;
    if (key == kKeyUnbound) return KbmKeyResult::Ignored;

    if (down) {
        // 1. Fixed emergency release: Ctrl+Alt+Shift+Z (never forwards Z or modifiers).
        if (key == kbm_key::Z && isEmergencyModifierChordHeld()) {
            resetInput();
            swallowedEmergencyZUp_ = true;
            return KbmKeyResult::EmergencyReleaseRequested;
        }

        // 2. Configurable toggle capture hotkey (default F6) without Ctrl/Alt modifiers.
        if (key == config_.toggleCaptureKey && !isCtrlHeld() && !isAltHeld()) {
            if (swallowedToggleUp_ != key) {
                resetInput();
                swallowedToggleUp_ = key;
                return KbmKeyResult::ToggleCaptureRequested;
            }
            return KbmKeyResult::Consumed;
        }

        // 2b. Configurable cheatsheet overlay hotkey (default F1) without Ctrl/Alt modifiers.
        // Intercepted cleanly without resetting held game inputs or interrupting capture.
        if (key == config_.cheatsheetKey && !isCtrlHeld() && !isAltHeld()) {
            if (swallowedCheatsheetUp_ != key) {
                swallowedCheatsheetUp_ = key;
                return KbmKeyResult::CheatsheetToggleRequested;
            }
            return KbmKeyResult::Consumed;
        }

        const bool wasHeld = isRawKeyHeld(key);
        setRawKeyHeld(key, true);

        // 3. Mode toggle (On-Foot <-> Vehicle), edge-triggered on key-down.
        if (!wasHeld && !isEmergencyModifierChordHeld()) {
            const auto& togglePair = config_.binding(KbmAction::ToggleMode);
            if (key == togglePair.primary || key == togglePair.secondary) {
                setVehicleMode(!vehicleMode_);
                return KbmKeyResult::ModeToggled;
            }
            // Optional enter/exit vehicle linkage: pressing Triangle still sends Triangle while flipping vehicleMode.
            if (config_.autoVehicleOnTriangle) {
                const auto& triPair = config_.binding(KbmAction::Triangle);
                if (key == triPair.primary || key == triPair.secondary) {
                    setVehicleMode(!vehicleMode_);
                    return KbmKeyResult::ModeToggled;
                }
            }
        }
        return KbmKeyResult::Consumed;
    }

    // Key-up path
    if (swallowedEmergencyZUp_ && key == kbm_key::Z) {
        swallowedEmergencyZUp_ = false;
        return KbmKeyResult::Consumed;
    }
    if (swallowedToggleUp_ != kKeyUnbound && key == swallowedToggleUp_) {
        swallowedToggleUp_ = kKeyUnbound;
        return KbmKeyResult::Consumed;
    }
    if (swallowedCheatsheetUp_ != kKeyUnbound && key == swallowedCheatsheetUp_) {
        swallowedCheatsheetUp_ = kKeyUnbound;
        return KbmKeyResult::Consumed;
    }
    setRawKeyHeld(key, false);
    return KbmKeyResult::Consumed;
}

void SteplessKbmMapper::onMouseButton(int button, bool down, HostTime now100ns) noexcept {
    (void)now100ns;
    KbmKeyCode key = kKeyUnbound;
    switch (button) {
    case 1: key = kbm_key::MouseLeft; break;
    case 2: key = kbm_key::MouseMiddle; break;
    case 3: key = kbm_key::MouseRight; break;
    case 4: key = kbm_key::MouseX1; break;
    case 5: key = kbm_key::MouseX2; break;
    default: return;
    }
    setRawKeyHeld(key, down);
}

void SteplessKbmMapper::onMouseMove(int dx, int dy, HostTime now100ns) noexcept {
    if (dx == 0 && dy == 0) return;
    accumDx_ += static_cast<double>(dx);
    accumDy_ += static_cast<double>(dy);
    hasMouseMotion_ = true;
    lastMouseEvent_ = now100ns;
}

void SteplessKbmMapper::onMouseWheel(int delta, HostTime now100ns) noexcept {
    if (delta > 0) {
        wheelUpUntil_ = now100ns + kWheelPulseDuration100ns;
    } else if (delta < 0) {
        wheelDownUntil_ = now100ns + kWheelPulseDuration100ns;
    }
}

void SteplessKbmMapper::resetInput() noexcept {
    heldCount_ = 0;
    wheelUpUntil_ = 0;
    wheelDownUntil_ = 0;
    accumDx_ = 0.0;
    accumDy_ = 0.0;
    hasMouseMotion_ = false;
    lastMouseEvent_ = 0;
    pendingDtSec_ = 0.0;
    smoothedVx_ = 0.0;
    smoothedVy_ = 0.0;
    carryX_ = 0.0;
    carryY_ = 0.0;
    stickMoving_ = false;
    vehicleSteer_ = 0.0;
    diag_ = {};
    diag_.vehicleMode = vehicleMode_;
}

ControllerState SteplessKbmMapper::poll(HostTime now100ns) noexcept {
    ControllerState out{};
    out.inputActive = true;

    double pollDtSec = kNominalPollSec;
    if (hasPollTime_ && now100ns > lastPollTime_) {
        pollDtSec = std::clamp(static_cast<double>(now100ns - lastPollTime_) * kSecondsPer100ns, kMinDtSec, kMaxDtSec);
    }
    lastPollTime_ = now100ns;
    hasPollTime_ = true;

    // Expire wheel pulses
    if (wheelUpUntil_ > 0 && now100ns >= wheelUpUntil_) wheelUpUntil_ = 0;
    if (wheelDownUntil_ > 0 && now100ns >= wheelDownUntil_) wheelDownUntil_ = 0;

    // Suppress Ctrl/Alt/Shift mapped actions while the Ctrl+Alt+Shift emergency chord is held.
    const bool emergencyChord = isEmergencyModifierChordHeld();
    // Vehicle Space handbrake: in driving mode, holding Space asserts R1 (GTA handbrake)
    // and suppresses whatever Cross/Square/face action Space is bound to.
    const bool spaceHandbrakeActive =
        vehicleMode_ && config_.vehicleSpaceHandbrake && !emergencyChord && isRawKeyHeld(kbm_key::Space);
    const KbmKeyCode suppressedDigitalKey = spaceHandbrakeActive ? kbm_key::Space : kKeyUnbound;

    // Digital buttons
    struct ButtonMap {
        KbmAction action;
        ControllerState::Button bit;
    };
    static constexpr ButtonMap kButtons[] = {
        {KbmAction::Cross, ControllerState::Cross},
        {KbmAction::Circle, ControllerState::Circle},
        {KbmAction::Square, ControllerState::Square},
        {KbmAction::Triangle, ControllerState::Triangle},
        {KbmAction::DpadUp, ControllerState::Up},
        {KbmAction::DpadDown, ControllerState::Down},
        {KbmAction::DpadLeft, ControllerState::Left},
        {KbmAction::DpadRight, ControllerState::Right},
        {KbmAction::L1, ControllerState::L1},
        {KbmAction::R1, ControllerState::R1},
        {KbmAction::L3, ControllerState::L3},
        {KbmAction::R3, ControllerState::R3},
        {KbmAction::Options, ControllerState::Options},
        {KbmAction::Share, ControllerState::Share},
        {KbmAction::Touchpad, ControllerState::Touchpad},
        {KbmAction::PS, ControllerState::PS},
    };
    for (const auto& entry : kButtons) {
        if (isActionPressed(entry.action, now100ns, emergencyChord, suppressedDigitalKey)) {
            out.buttons |= entry.bit;
        }
    }
    if (spaceHandbrakeActive) {
        out.buttons |= ControllerState::R1;
    }
    // Combo action: Special Ability / GTA 6 Slow-Mo (L3 + R3 simultaneously).
    if (isActionPressed(KbmAction::L3R3, now100ns, emergencyChord)) {
        out.buttons |= (ControllerState::L3 | ControllerState::R3);
    }

    const bool moveUp = isActionPressed(KbmAction::MoveUp, now100ns, emergencyChord);
    const bool moveDown = isActionPressed(KbmAction::MoveDown, now100ns, emergencyChord);
    const bool moveLeft = isActionPressed(KbmAction::MoveLeft, now100ns, emergencyChord);
    const bool moveRight = isActionPressed(KbmAction::MoveRight, now100ns, emergencyChord);
    const bool l2Action = isActionPressed(KbmAction::L2, now100ns, emergencyChord);
    const bool r2Action = isActionPressed(KbmAction::R2, now100ns, emergencyChord);
    const bool slowWalk = !vehicleMode_ && isActionPressed(KbmAction::WalkSlow, now100ns, emergencyChord);

    double lx = 0.0;
    double ly = 0.0;
    bool adsActive = false;

    if (!vehicleMode_) {
        // On-Foot / FPS mode: WASD -> Left Stick (unit-circle normalized, optional slow-walk scaling)
        lx = (moveRight ? 1.0 : 0.0) - (moveLeft ? 1.0 : 0.0);
        // SDL / Chiaki Y axis: Up = negative, Down = positive.
        ly = (moveDown ? 1.0 : 0.0) - (moveUp ? 1.0 : 0.0);
        const double len = std::hypot(lx, ly);
        if (len > 1.0) {
            lx /= len;
            ly /= len;
        }
        if (slowWalk) {
            lx *= config_.walkScale;
            ly *= config_.walkScale;
        }
        out.l2 = l2Action ? 255u : 0u;
        out.r2 = r2Action ? 255u : 0u;
        adsActive = l2Action;
        vehicleSteer_ = 0.0;
    } else {
        // Vehicle / Driving mode: W/S -> R2/L2 (throttle/brake), A/D -> smooth Steering Ramp
        out.r2 = moveUp ? 255u : 0u;
        out.l2 = moveDown ? 255u : 0u;
        if (config_.vehicleMouseToBumpers) {
            if (l2Action) out.buttons |= ControllerState::L1;
            if (r2Action) out.buttons |= ControllerState::R1;
        } else {
            if (l2Action) out.l2 = 255u;
            if (r2Action) out.r2 = 255u;
        }
        adsActive = l2Action;

        const double targetSteer = (moveRight ? 1.0 : 0.0) - (moveLeft ? 1.0 : 0.0);
        const double rate = (targetSteer == 0.0) ? (config_.steeringRampRate * 1.5) : config_.steeringRampRate;
        const double maxStep = rate * pollDtSec;
        const double diff = targetSteer - vehicleSteer_;
        if (std::abs(diff) <= maxStep) {
            vehicleSteer_ = targetSteer;
        } else {
            vehicleSteer_ += (diff > 0.0 ? maxStep : -maxStep);
        }
        vehicleSteer_ = std::clamp(vehicleSteer_, -1.0, 1.0);
        lx = vehicleSteer_;
        ly = 0.0;
    }

    out.leftX = toStickAxis(lx);
    out.leftY = toStickAxis(ly);

    // --- FPS Stepless Mouse -> Right Stick Engine (V2: DPI-normalized + Flick Carry-Over) ---
    const HostTime stopTimeout100ns = static_cast<HostTime>(config_.stopTimeoutMs) * k100nsPerMs;
    const double maxCarryDisp = config_.maxSpeed * (config_.carryOverMaxMs / 1000.0);
    double rawVx = 0.0;
    double rawVy = 0.0;
    bool turnSpeedCapped = false;
    double saturationRatio = 0.0;

    const auto applySmoothing = [&](double targetVx, double targetVy, double dtSec) noexcept {
        if (config_.emaAlpha >= 1.0 - 1e-9 || !stickMoving_) {
            // Zero-latency direct pass-through, and stationary-start first frame fires at 100%
            // without alphaEff attenuation.
            smoothedVx_ = targetVx;
            smoothedVy_ = targetVy;
        } else {
            // dt-invariant EMA: matches config_.emaAlpha identically at nominal 4ms (250Hz).
            const double alphaEff = 1.0 - std::pow(1.0 - config_.emaAlpha, dtSec / kNominalPollSec);
            smoothedVx_ += alphaEff * (targetVx - smoothedVx_);
            smoothedVy_ += alphaEff * (targetVy - smoothedVy_);
        }
        stickMoving_ = true;
    };

    const bool hasCarry = (std::abs(carryX_) > 1e-9) || (std::abs(carryY_) > 1e-9);

    if (hasMouseMotion_) {
        const double dx = accumDx_;
        const double dy = accumDy_;
        accumDx_ = 0.0;
        accumDy_ = 0.0;
        hasMouseMotion_ = false;

        // Time-normalized dt across 125Hz / 250Hz / 500Hz / 1000Hz polling beat offsets:
        // If empty inter-packet polls accumulated pendingDtSec_ while still moving, include them
        // so 125Hz packets (every 8ms) divide by true 8ms rather than 4ms.
        const double effectiveDt = std::clamp(stickMoving_ ? (pendingDtSec_ + pollDtSec) : pollDtSec, kMinDtSec, kMaxDtSec);
        pendingDtSec_ = 0.0;

        // Physical DPI normalization relative to 1600 DPI reference so physical cm/s stays constant across DPIs.
        const double dpiFactor = SteplessKbmConfig::kReferenceMouseDpi / config_.mouseDpi;
        const double adsFactor = adsActive ? config_.adsMultiplier : 1.0;
        const double ySign = config_.invertY ? -1.0 : 1.0;
        const double effDx = dx * dpiFactor * config_.sensitivityX * adsFactor;
        const double effDy = dy * dpiFactor * config_.sensitivityY * adsFactor * ySign;

        // Independent per-axis zero-tail reversal guard: reversing X only flushes carryX_ (keeping carryY_),
        // and reversing Y only flushes carryY_ (keeping carryX_).
        if (effDx * carryX_ < 0.0) carryX_ = 0.0;
        if (effDy * carryY_ < 0.0) carryY_ = 0.0;

        const double totalDx = effDx + carryX_;
        const double totalDy = effDy + carryY_;
        const double maxStepDisp = config_.maxSpeed * effectiveDt;

        rawVx = totalDx / effectiveDt;
        rawVy = totalDy / effectiveDt;
        if (maxStepDisp > 1e-9) {
            const double axisSat = std::max(std::abs(totalDx), std::abs(totalDy)) / maxStepDisp;
            const double vecSat = std::hypot(totalDx, totalDy) / maxStepDisp;
            saturationRatio = std::max(axisSat, vecSat);
        }

        const auto consumeAxis = [&](double totalDisp, double& carryOut) noexcept -> double {
            const double absDisp = std::abs(totalDisp);
            if (absDisp > maxStepDisp && absDisp > 1e-9) {
                turnSpeedCapped = true;
                const double excess = absDisp - maxStepDisp;
                if (maxCarryDisp > 1e-9 && excess > 1e-9) {
                    carryOut = std::copysign(std::min(excess, maxCarryDisp), totalDisp);
                } else {
                    carryOut = 0.0;
                }
                return std::copysign(config_.maxSpeed, totalDisp);
            }
            carryOut = 0.0;
            return totalDisp / effectiveDt;
        };

        const double consumedVx = consumeAxis(totalDx, carryX_);
        const double consumedVy = consumeAxis(totalDy, carryY_);

        applySmoothing(consumedVx, consumedVy, effectiveDt);
    } else if (hasCarry) {
        // Drain independent X/Y carry-over pools on subsequent frames until exhausted.
        pendingDtSec_ = 0.0;
        const double maxStepDisp = config_.maxSpeed * pollDtSec;
        rawVx = carryX_ / pollDtSec;
        rawVy = carryY_ / pollDtSec;
        if (maxStepDisp > 1e-9) {
            const double axisSat = std::max(std::abs(carryX_), std::abs(carryY_)) / maxStepDisp;
            const double vecSat = std::hypot(carryX_, carryY_) / maxStepDisp;
            saturationRatio = std::max(axisSat, vecSat);
        }

        const auto drainAxis = [&](double& carry) noexcept -> double {
            const double absCarry = std::abs(carry);
            if (absCarry <= 1e-9) {
                carry = 0.0;
                return 0.0;
            }
            if (absCarry > maxStepDisp) {
                turnSpeedCapped = true;
                const double remaining = absCarry - maxStepDisp;
                const double sign = (carry >= 0.0) ? 1.0 : -1.0;
                carry = (remaining > 1e-9) ? (sign * remaining) : 0.0;
                return sign * config_.maxSpeed;
            }
            const double v = carry / pollDtSec;
            carry = 0.0;
            return v;
        };

        const double consumedVx = drainAxis(carryX_);
        const double consumedVy = drainAxis(carryY_);

        applySmoothing(consumedVx, consumedVy, pollDtSec);
    } else if (stickMoving_) {
        const HostTime sinceLastMove = (now100ns >= lastMouseEvent_) ? (now100ns - lastMouseEvent_) : 0;
        if (sinceLastMove >= stopTimeout100ns) {
            // Zero-Coast Stop: hard snap velocity & right stick to (0, 0) immediately.
            smoothedVx_ = 0.0;
            smoothedVy_ = 0.0;
            carryX_ = 0.0;
            carryY_ = 0.0;
            pendingDtSec_ = 0.0;
            stickMoving_ = false;
        } else {
            // Brief inter-packet gap (e.g. 125Hz mouse at 250Hz poll): hold steady and accumulate dt.
            pendingDtSec_ = std::min(pendingDtSec_ + pollDtSec, kMaxDtSec);
            if (config_.maxSpeed > 1e-9) {
                const double axisSat = std::max(std::abs(smoothedVx_), std::abs(smoothedVy_)) / config_.maxSpeed;
                const double vecSat = std::hypot(smoothedVx_, smoothedVy_) / config_.maxSpeed;
                saturationRatio = std::max(axisSat, vecSat);
            }
            turnSpeedCapped = saturationRatio >= 1.0 - 1e-6;
        }
    }

    double rx = 0.0;
    double ry = 0.0;
    const double speed = std::hypot(smoothedVx_, smoothedVy_);
    if (stickMoving_ && speed > 1e-6) {
        const double ux = smoothedVx_ / speed;
        const double uy = smoothedVy_ / speed;
        const double normSpeed = std::clamp(speed / config_.maxSpeed, 0.0, 1.0);
        const double magnitude = evalSteplessResponseMagnitude(
            normSpeed, config_.antiDeadzone, config_.curveExponent, config_.flickBoost);
        rx = ux * magnitude;
        ry = uy * magnitude;

        // Axial / cross anti-deadzone compensation: lift each non-zero axis smoothly above the
        // console game's cross deadzone while preserving strict zero on idle axes (zero drift)
        // and clamping continuously onto the unit circle from (ad, ad) so minor-axis micro-aim
        // is never pushed back inside axialDeadzone.
        constexpr double kAxialEpsilon = 1e-6;
        if (config_.axialDeadzone > 1e-9) {
            const double ad = config_.axialDeadzone;
            const auto liftAxis = [ad](double v) noexcept -> double {
                const double a = std::abs(v);
                if (a <= kAxialEpsilon) return 0.0;
                return std::copysign(std::min(ad + (1.0 - ad) * a, 1.0), v);
            };
            rx = liftAxis(rx);
            ry = liftAxis(ry);
            const double liftedMag = std::hypot(rx, ry);
            if (liftedMag > 1.0) {
                if (std::abs(rx) > ad && std::abs(ry) > ad) {
                    const double dx = std::abs(rx) - ad;
                    const double dy = std::abs(ry) - ad;
                    const double aCoeff = dx * dx + dy * dy;
                    const double bCoeff = ad * (dx + dy);
                    const double cCoeff = 2.0 * ad * ad - 1.0;
                    const double disc = std::max(0.0, bCoeff * bCoeff - aCoeff * cCoeff);
                    const double t = (aCoeff > 1e-12) ? ((-bCoeff + std::sqrt(disc)) / aCoeff) : 0.0;
                    rx = std::copysign(ad + t * dx, rx);
                    ry = std::copysign(ad + t * dy, ry);
                } else {
                    rx /= liftedMag;
                    ry /= liftedMag;
                }
            }
        }
    }

    out.rightX = toStickAxis(rx);
    out.rightY = toStickAxis(ry);

    const double remainingCarryDist = std::max(std::abs(carryX_), std::abs(carryY_));
    const double remainingCarryMs =
        (config_.maxSpeed > 1e-9 && remainingCarryDist > 1e-9) ? ((remainingCarryDist / config_.maxSpeed) * 1000.0) : 0.0;

    // Snapshot diagnostics for Live Gamepad Visualizer & tests.
    diag_.vehicleMode = vehicleMode_;
    diag_.adsActive = adsActive;
    diag_.slowWalkActive = slowWalk;
    diag_.emergencyChordActive = emergencyChord;
    diag_.turnSpeedCapped = turnSpeedCapped;
    diag_.saturationRatio = saturationRatio;
    diag_.carryOverRemainingMs = remainingCarryMs;
    diag_.leftNormX = lx;
    diag_.leftNormY = ly;
    diag_.rightNormX = rx;
    diag_.rightNormY = ry;
    diag_.rawVelocityX = rawVx;
    diag_.rawVelocityY = rawVy;
    diag_.smoothedVelocityX = smoothedVx_;
    diag_.smoothedVelocityY = smoothedVy_;

    return out;
}

ControllerState SteplessKbmMapper::merge(const ControllerState& pad, const ControllerState& kbm) noexcept {
    if (!kbm.inputActive) return pad;
    if (!pad.inputActive) return kbm;

    // Start from physical controller state so DualSense gyro/accel/touchpad telemetry stays intact.
    ControllerState out = pad;
    out.inputActive = true;
    out.buttons = pad.buttons | kbm.buttons;
    out.l2 = std::max(pad.l2, kbm.l2);
    out.r2 = std::max(pad.r2, kbm.r2);

    const auto pickStick = [](std::int16_t px, std::int16_t py, std::int16_t kx, std::int16_t ky,
                              std::int16_t& ox, std::int16_t& oy) noexcept {
        const std::int64_t pMag2 = static_cast<std::int64_t>(px) * px + static_cast<std::int64_t>(py) * py;
        const std::int64_t kMag2 = static_cast<std::int64_t>(kx) * kx + static_cast<std::int64_t>(ky) * ky;
        if (kMag2 > 0 && kMag2 >= pMag2) {
            ox = kx;
            oy = ky;
        } else {
            ox = px;
            oy = py;
        }
    };

    pickStick(pad.leftX, pad.leftY, kbm.leftX, kbm.leftY, out.leftX, out.leftY);
    pickStick(pad.rightX, pad.rightY, kbm.rightX, kbm.rightY, out.rightX, out.rightY);
    return out;
}

} // namespace veyra::remoteplay
