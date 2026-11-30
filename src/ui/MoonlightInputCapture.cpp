// SPDX-License-Identifier: GPL-3.0-only
#include "veyra/ui/MoonlightInputCapture.h"

#include <QCoreApplication>
#include <QGuiApplication>

#include "veyra/Log.h"
#include "veyra/engine/EngineController.h"

namespace veyra::ui {

namespace {
uint32_t messageScanKey(LPARAM lParam) {
    const uint32_t scan = uint32_t((lParam >> 16) & 0xFF);
    const bool extended = ((lParam >> 24) & 1) != 0;
    return scan | (extended ? 0x100u : 0u);
}
} // namespace

MoonlightInputCapture::MoonlightInputCapture(engine::EngineController& engine, QObject* parent)
    : QObject(parent), engine_(&engine), router_(*this) {
    initFilter();
}

MoonlightInputCapture::MoonlightInputCapture(moonlight::InputSink* target, std::function<void()> onRelease, QObject* parent)
    : QObject(parent), target_(target), onRelease_(std::move(onRelease)), router_(*this) {
    initFilter();
}

void MoonlightInputCapture::initFilter() {
    if (auto* app = QCoreApplication::instance()) app->installNativeEventFilter(this);
    // Focus lost (Alt+Tab, another window on top): give the keyboard and mouse back at once.
    if (qGuiApp) {
        connect(qGuiApp, &QGuiApplication::applicationStateChanged, this, [this](Qt::ApplicationState state) {
            if (state != Qt::ApplicationActive && captured_) capture(false);
        });
    }
}

MoonlightInputCapture::~MoonlightInputCapture() {
    capture(false);
    if (auto* app = QCoreApplication::instance()) app->removeNativeEventFilter(this);
}

void MoonlightInputCapture::setTarget(moonlight::InputSink* target, std::function<void()> onRelease) {
    if (captured_) capture(false);
    target_ = target;
    onRelease_ = std::move(onRelease);
}

bool MoonlightInputCapture::capture(bool on) {
    if (on == captured_) return true;
    if (on) {
        if (!window_ || GetForegroundWindow() != window_) return false;
        RAWINPUTDEVICE device{0x01, 0x02, 0, window_};   // generic desktop / mouse
        if (!RegisterRawInputDevices(&device, 1, sizeof(device))) {
            veyra::log::warn("window-input", "RegisterRawInputDevices failed; mouse capture not started");
            return false;
        }
        captured_ = true;
        swallowedToggleKey_ = 0;
        swallowedCheatsheetKey_ = 0;
        router_.reset();
        clipToWindow();
        SetCursor(nullptr);
    } else {
        captured_ = false;
        RAWINPUTDEVICE device{0x01, 0x02, RIDEV_REMOVE, nullptr};
        RegisterRawInputDevices(&device, 1, sizeof(device));
        ClipCursor(nullptr);
        SetCursor(LoadCursorW(nullptr, IDC_ARROW));
        router_.reset();
        if (onRelease_) {
            onRelease_();
        }
#ifdef VEYRA_ENABLE_MOONLIGHT
        else if (engine_) {
            engine_->moonlightReleaseInput();   // nothing stays pressed on the host
        }
#endif
    }
    emit capturedChanged(captured_);
    return true;
}

void MoonlightInputCapture::clipToWindow() {
    RECT client{};
    if (!window_ || !GetClientRect(window_, &client)) return;
    POINT topLeft{client.left, client.top}, bottomRight{client.right, client.bottom};
    ClientToScreen(window_, &topLeft);
    ClientToScreen(window_, &bottomRight);
    const RECT screen{topLeft.x, topLeft.y, bottomRight.x, bottomRight.y};
    ClipCursor(&screen);
}

bool MoonlightInputCapture::nativeEventFilter(const QByteArray& eventType, void* message, qintptr* result) {
    if (eventType != "windows_generic_MSG") return false;
    const MSG* msg = static_cast<const MSG*>(message);

    // Swallow the matching key-up of a toggle-release or cheatsheet hotkey after capture ended.
    if (!captured_) {
        if (msg->message == WM_KEYUP || msg->message == WM_SYSKEYUP) {
            const uint32_t scanKey = messageScanKey(msg->lParam);
            if (swallowedToggleKey_ != 0 && scanKey == swallowedToggleKey_) {
                swallowedToggleKey_ = 0;
                if (result) *result = 0;
                return true;
            }
            if (swallowedCheatsheetKey_ != 0 && scanKey == swallowedCheatsheetKey_) {
                swallowedCheatsheetKey_ = 0;
                if (result) *result = 0;
                return true;
            }
        }
        return false;
    }

    if (!msg->hwnd || GetAncestor(msg->hwnd, GA_ROOT) != window_) return false;

    switch (msg->message) {
    case WM_INPUT: {
        alignas(8) BYTE buffer[128];
        UINT size = sizeof(buffer);
        const UINT got = GetRawInputData(reinterpret_cast<HRAWINPUT>(msg->lParam), RID_INPUT, buffer, &size, sizeof(RAWINPUTHEADER));
        if (got != UINT(-1)) {
            const auto* raw = reinterpret_cast<const RAWINPUT*>(buffer);
            if (raw->header.dwType == RIM_TYPEMOUSE && (raw->data.mouse.usFlags & MOUSE_MOVE_ABSOLUTE) == 0)
                router_.rawMouse(raw->data.mouse.lLastX, raw->data.mouse.lLastY);
        }
        if (result) *result = 0;
        return true;
    }
    case WM_SETCURSOR:
        SetCursor(nullptr);
        if (result) *result = TRUE;
        return true;
    case WM_SIZE: case WM_MOVE:
        clipToWindow();
        return false;   // the UI still needs the resize
    case WM_ACTIVATE:
        if (LOWORD(msg->wParam) == WA_INACTIVE) capture(false);
        return false;
    case WM_KILLFOCUS:
        capture(false);
        return false;
    case WM_KEYDOWN: case WM_SYSKEYDOWN: {
        if (toggleHotkey_ != 0 || cheatsheetHotkey_ != 0) {
            const uint32_t scanKey = messageScanKey(msg->lParam);
            const bool ctrlDown = (GetKeyState(VK_CONTROL) & 0x8000) != 0;
            const bool altDown = (GetKeyState(VK_MENU) & 0x8000) != 0;
            if (!ctrlDown && !altDown) {
                if (toggleHotkey_ != 0 && scanKey == toggleHotkey_) {
                    const bool repeat = (msg->lParam & (1L << 30)) != 0;
                    if (!repeat) {
                        swallowedToggleKey_ = scanKey;
                        capture(false);
                        emit releaseRequested();
                    }
                    if (result) *result = 0;
                    return true;
                }
                if (cheatsheetHotkey_ != 0 && scanKey == cheatsheetHotkey_) {
                    const bool repeat = (msg->lParam & (1L << 30)) != 0;
                    if (!repeat) {
                        swallowedCheatsheetKey_ = scanKey;
                        emit cheatsheetRequested();
                    }
                    if (result) *result = 0;
                    return true;
                }
            }
        }
        break;
    }
    case WM_KEYUP: case WM_SYSKEYUP: {
        const uint32_t scanKey = messageScanKey(msg->lParam);
        if (swallowedToggleKey_ != 0 && scanKey == swallowedToggleKey_) {
            swallowedToggleKey_ = 0;
            if (result) *result = 0;
            return true;
        }
        if (swallowedCheatsheetKey_ != 0 && scanKey == swallowedCheatsheetKey_) {
            swallowedCheatsheetKey_ = 0;
            if (result) *result = 0;
            return true;
        }
        break;
    }
    default:
        break;
    }

    const bool consumed = router_.message(msg->message, msg->wParam, msg->lParam);
    if (consumed && result) *result = 0;
    if (const auto reserved = router_.takeReserved(); reserved != moonlight::Reserved::None) {
        switch (reserved) {
        case moonlight::Reserved::ReleaseCapture:
            capture(false);
            emit releaseRequested();
            break;
        case moonlight::Reserved::Quit:
            if (!target_) { capture(false); emit quitRequested(); }
            break;
        case moonlight::Reserved::ToggleStats:
            if (!target_) emit statsRequested();
            break;
        case moonlight::Reserved::None:
            break;
        }
    }
    return consumed;
}

void MoonlightInputCapture::key(uint32_t virtualKey, uint32_t scanCode, bool extended, bool down) {
    if (target_) { target_->key(virtualKey, scanCode, extended, down); return; }
#ifdef VEYRA_ENABLE_MOONLIGHT
    if (engine_) engine_->moonlightKey(virtualKey, scanCode, extended, down);
#else
    (void)virtualKey; (void)scanCode; (void)extended; (void)down;
#endif
}

void MoonlightInputCapture::mouseMove(int dx, int dy) {
    if (target_) { target_->mouseMove(dx, dy); return; }
#ifdef VEYRA_ENABLE_MOONLIGHT
    if (engine_) engine_->moonlightMouseMove(dx, dy);
#else
    (void)dx; (void)dy;
#endif
}

void MoonlightInputCapture::mouseButton(int button, bool down) {
    if (target_) { target_->mouseButton(button, down); return; }
#ifdef VEYRA_ENABLE_MOONLIGHT
    if (engine_) engine_->moonlightMouseButton(button, down);
#else
    (void)button; (void)down;
#endif
}

void MoonlightInputCapture::scroll(int delta, bool horizontal) {
    if (target_) { target_->scroll(delta, horizontal); return; }
#ifdef VEYRA_ENABLE_MOONLIGHT
    if (engine_) engine_->moonlightScroll(delta, horizontal);
#else
    (void)delta; (void)horizontal;
#endif
}

} // namespace veyra::ui
