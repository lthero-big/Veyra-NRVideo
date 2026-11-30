// SPDX-License-Identifier: GPL-3.0-only
#pragma once
// Reusable Win32 Raw Input keyboard and mouse capture for streaming sessions (Moonlight & PS5 KBM).
// While captured, the app window's keyboard and mouse messages go to the active InputSink instead
// of Qt: the native event filter sees them first. The mouse is read as raw relative movement
// (WM_INPUT), the cursor is hidden and clipped inside the window. Ctrl+Alt+Shift+Z always releases
// capture; an optional single-key toggle hotkey (e.g. F6 for PS5 KBM) can also release capture,
// and an optional cheatsheet hotkey (e.g. F1) can toggle an overlay without interrupting capture.
// Not captured: the Windows key, Alt+Tab and Ctrl+Alt+Del (losing focus releases capture and resets input).
#include <QAbstractNativeEventFilter>
#include <QObject>
#include <windows.h>

#include <cstdint>
#include <functional>
#include <utility>

#include "veyra/moonlight/InputRouter.h"

namespace veyra::engine { class EngineController; }

namespace veyra::ui {

class MoonlightInputCapture final : public QObject, public QAbstractNativeEventFilter, private moonlight::InputSink {
    Q_OBJECT
public:
    explicit MoonlightInputCapture(engine::EngineController& engine, QObject* parent = nullptr);
    explicit MoonlightInputCapture(moonlight::InputSink* target, std::function<void()> onRelease = {}, QObject* parent = nullptr);
    ~MoonlightInputCapture() override;

    // Retarget capture output to an arbitrary InputSink (nullptr restores default Moonlight engine target).
    void setTarget(moonlight::InputSink* target, std::function<void()> onRelease = {});
    // Optional single-key capture release hotkey (PC scan code + 0x100 extended bit; 0 disables).
    void setToggleHotkey(uint32_t scanCodeWithExt) { toggleHotkey_ = scanCodeWithExt; }
    uint32_t toggleHotkey() const { return toggleHotkey_; }
    // Optional single-key overlay cheatsheet toggle hotkey (intercepted without interrupting capture; 0 disables).
    void setCheatsheetHotkey(uint32_t scanCodeWithExt) { cheatsheetHotkey_ = scanCodeWithExt; }
    uint32_t cheatsheetHotkey() const { return cheatsheetHotkey_; }

    void setWindow(HWND topLevel) { window_ = topLevel; }
    bool captured() const { return captured_; }
    // Returns false when it cannot start (no window, or the window is not in the foreground).
    bool capture(bool on);

    bool nativeEventFilter(const QByteArray& eventType, void* message, qintptr* result) override;

signals:
    void capturedChanged(bool captured);
    void releaseRequested();    // Ctrl+Alt+Shift+Z or toggle hotkey was pressed (capture is already released)
    void cheatsheetRequested(); // Cheatsheet hotkey was pressed during capture (capture stays active)
    void quitRequested();       // Ctrl+Alt+Shift+Q (Moonlight engine target only)
    void statsRequested();      // Ctrl+Alt+Shift+S (Moonlight engine target only)

private:
    void initFilter();
    void key(uint32_t virtualKey, uint32_t scanCode, bool extended, bool down) override;
    void mouseMove(int dx, int dy) override;
    void mouseButton(int button, bool down) override;
    void scroll(int delta, bool horizontal) override;
    void clipToWindow();

    engine::EngineController* engine_ = nullptr;
    moonlight::InputSink* target_ = nullptr;
    std::function<void()> onRelease_;
    moonlight::InputRouter router_;
    HWND window_ = nullptr;
    uint32_t toggleHotkey_ = 0;
    uint32_t swallowedToggleKey_ = 0;
    uint32_t cheatsheetHotkey_ = 0;
    uint32_t swallowedCheatsheetKey_ = 0;
    bool captured_ = false;
};

} // namespace veyra::ui
