// KINFX Input TSF text service (keyboard TIP, zh-TW). No Weasel / 小狼毫 involved.
#include <windows.h>
#include <msctf.h>
#include <olectl.h>
#include <cmath>
#include <cstdlib>
#include <functional>
#include <memory>
#include <string>
#include <vector>
#include "chord.h"
#include "core.h"
#include "display-caret.h"
#include "cand-place.h"
#include "caret-origin.h"
#include "langbar.h"

HINSTANCE g_hinst;
static LONG g_refs = 0;

// {42EBBC99-2AAD-4AF6-A8D9-2552AD948ED3}
static const CLSID CLSID_KX = {0x42ebbc99, 0x2aad, 0x4af6, {0xa8, 0xd9, 0x25, 0x52, 0xad, 0x94, 0x8e, 0xd3}};
// {35BE04B0-E9E0-4E06-8438-10BFDCAE9E41}
static const GUID PROFILE_KX = {0x35be04b0, 0xe9e0, 0x4e06, {0x84, 0x38, 0x10, 0xbf, 0xdc, 0xae, 0x9e, 0x41}};
static const LANGID LANG_KX = MAKELANGID(LANG_CHINESE, SUBLANG_CHINESE_TRADITIONAL);  // 0x0404
static const wchar_t *NAME = L"KINFX Input";

// ---------- trace (KX_TRACE=1 or file "trace-on" in the user dir) ----------
static bool TraceOn() {
  static int on = -1;
  if (on < 0) on = GetFileAttributesW((kx::UserDir() + L"\\trace-on").c_str()) != INVALID_FILE_ATTRIBUTES;
  return on == 1;
}
static void Trace(const std::string &s) {
  if (!TraceOn()) return;
  // One handle kept open: re-opening per line fails whenever a scanner holds the file, and a
  // dropped line is worse than a leaked handle in a process that traces anyway.
  static HANDLE h = INVALID_HANDLE_VALUE;
  if (h == INVALID_HANDLE_VALUE)
    h = CreateFileW((kx::UserDir() + L"\\log\\kx-trace.log").c_str(), FILE_APPEND_DATA,
                    FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_ALWAYS, 0, nullptr);
  if (h == INVALID_HANDLE_VALUE) return;
  std::string line = s + "\r\n";
  DWORD n;
  WriteFile(h, line.data(), (DWORD)line.size(), &n, nullptr);
}

static std::string Hex(const std::string &s) {
  std::string o;
  char b[4];
  for (unsigned char c : s.substr(0, 24)) { snprintf(b, sizeof b, "%02x", c); o += b; }
  return o;
}

// ---------- key mapping: Windows virtual key -> Rime keysym + mask ----------
static const int kShift = 1, kLock = 2, kControl = 4, kAlt = 8, kRelease = 1 << 30;

static int Mask() {
  int m = 0;
  if (GetKeyState(VK_SHIFT) & 0x8000) m |= kShift;
  if (GetKeyState(VK_CAPITAL) & 1) m |= kLock;
  if (GetKeyState(VK_CONTROL) & 0x8000) m |= kControl;
  if (GetKeyState(VK_MENU) & 0x8000) m |= kAlt;
  return m;
}

// KINFX only sees these keys because core.cpp switches Windows' own bindings off (PreserveKey
// registers fine but OnPreservedKey is never dispatched, so there is nothing to claim).
static int ChordBit(WPARAM w) {
  switch (w) {
    case VK_SHIFT: case VK_LSHIFT: case VK_RSHIFT: return KxChord::kShift;
    case VK_CONTROL: case VK_LCONTROL: case VK_RCONTROL: return KxChord::kCtrl;
    case VK_MENU: case VK_LMENU: case VK_RMENU: return KxChord::kAlt;
  }
  return 0;  // Win and every other key cancel a chord
}

static int KeySym(WPARAM vk, LPARAM lp) {
  const unsigned scan = (unsigned)((lp >> 16) & 0xff);
  switch (vk) {
    case VK_RETURN: return 0xff0d;
    case VK_BACK: return 0xff08;
    case VK_ESCAPE: return 0xff1b;
    case VK_TAB: return 0xff09;
    case VK_SPACE: return 0x20;
    case VK_LEFT: return 0xff51;
    case VK_UP: return 0xff52;
    case VK_RIGHT: return 0xff53;
    case VK_DOWN: return 0xff54;
    case VK_PRIOR: return 0xff55;
    case VK_NEXT: return 0xff56;
    case VK_HOME: return 0xff50;
    case VK_END: return 0xff57;
    case VK_DELETE: return 0xffff;
    case VK_SHIFT: return scan == 0x36 ? 0xffe2 : 0xffe1;
    case VK_LSHIFT: return 0xffe1;
    case VK_RSHIFT: return 0xffe2;
    case VK_MULTIPLY: return 0xffaa;
    case VK_ADD: return 0xffab;
    case VK_SUBTRACT: return 0xffad;
    case VK_DECIMAL: return 0xffae;
    case VK_DIVIDE: return 0xffaf;
  }
  if (vk >= VK_NUMPAD0 && vk <= VK_NUMPAD9) return 0xffb0 + (int)(vk - VK_NUMPAD0);
  BYTE ks[256];
  if (!GetKeyboardState(ks)) return 0;
  ks[VK_CONTROL] = ks[VK_MENU] = 0;  // Rime wants the base character
  wchar_t buf[4];
  int n = ToUnicode((UINT)vk, scan, ks, buf, 4, 4 /* no dead-key state change */);
  if (n == 1 && buf[0] >= 0x20 && buf[0] < 0x7f) return buf[0];
  return 0;
}

static int NormalizeMenuDigitSym(WPARAM vk, LPARAM lp, int sym, int mask) {
  const unsigned scan = (unsigned)((lp >> 16) & 0xff);
  const bool ext = ((lp >> 24) & 1) != 0;
  const bool shifted = (mask & kShift) != 0;
  const bool plainMods = (mask & (kControl | kAlt)) == 0;
  if (!ext && shifted && plainMods) {
    switch (scan) {
      case 0x4f: return vk == VK_END ? 0xffb1 : sym;
      case 0x50: return vk == VK_DOWN ? 0xffb2 : sym;
      case 0x51: return vk == VK_NEXT ? 0xffb3 : sym;
      case 0x4b: return vk == VK_LEFT ? 0xffb4 : sym;
      case 0x4c: return vk == VK_CLEAR ? 0xffb5 : sym;
      case 0x4d: return vk == VK_RIGHT ? 0xffb6 : sym;
      case 0x47: return vk == VK_HOME ? 0xffb7 : sym;
      case 0x48: return vk == VK_UP ? 0xffb8 : sym;
      case 0x49: return vk == VK_PRIOR ? 0xffb9 : sym;
      case 0x52: return vk == VK_INSERT ? 0xffb0 : sym;
    }
  }
  if (!shifted && plainMods && vk >= '1' && vk <= '9') return (int)vk;
  return sym;
}

// Left Shift (VK_SHIFT scan 0x2a, or VK_LSHIFT). Right Shift is scan 0x36.
static bool IsLeftShift(WPARAM vk, LPARAM lp) {
  if (vk == VK_LSHIFT) return true;
  return vk == VK_SHIFT && ((lp >> 16) & 0xff) == 0x2a;
}

// Bare Left Shift is armed, not sent, until release — the macOS LeftShiftTracker.
// A tap (press 0xffe1 mask 0, then release with kRelease) is english_mix's commit.
// Any other key disarms it. 0xffe1 is pressed only when a real shifted key is
// forwarded to Rime; an unmapped key (KeySym()==0: F1–F12, Win, PrintScreen)
// disarms and sends nothing, so Shift+F1 / Shift+Win never commits English.
struct LeftShiftTracker {
  enum Step { Idle, Arm, Tap, Release, Drop };
  bool armed = false;
  bool sent = false;
  void reset() { armed = sent = false; }
  // True when blur must send the owed Shift_L release (a key already used this Shift).
  bool cancel() {
    bool owed = sent;
    armed = sent = false;
    return owed;
  }
  void disarmTap() { armed = false; }  // mouse / chord: drop a pending tap, keep an owed release
  Step flags(bool down, bool bare, bool chordCompleted) {
    if (chordCompleted) {
      bool owed = sent;
      armed = sent = false;
      return owed ? Release : Drop;
    }
    if (down && bare) {
      if (sent) return Idle;  // auto-repeat after a forwarded key: the release is still owed
      armed = true;
      sent = false;
      return Arm;
    }
    if (!down && armed && bare) {
      armed = sent = false;
      return Tap;
    }
    if (!down && sent) {
      armed = sent = false;
      return Release;
    }
    armed = false;
    return Drop;
  }
  // True when the caller must send Shift_L press (0xffe1, mask 0) before this key.
  // plain=false disarms without sending (unmapped, shortcut, other modifier).
  bool consumeKey(bool plain) {
    bool send = armed && plain;
    if (send) sent = true;
    armed = false;
    return send;
  }
};

// ---------- candidate window ----------
struct CandItem {
  std::wstring index;
  std::wstring text;
  std::wstring comment;
  CandItem() = default;
  CandItem(std::wstring t) : text(std::move(t)) {}
  CandItem(std::wstring idx, std::wstring t, std::wstring cm)
      : index(std::move(idx)), text(std::move(t)), comment(std::move(cm)) {}
  bool operator==(const CandItem &o) const {
    return index == o.index && text == o.text && comment == o.comment;
  }
  bool operator!=(const CandItem &o) const { return !(*this == o); }
};

class CandWin {
 public:
  void Show(const std::vector<CandItem> &items, POINT at, int lineAbove, bool vertical, int pageSize,
            std::function<void(int)> pick = {}, int pageNo = 0, bool isLast = true, int highlighted = -1,
            std::function<void(bool)> page = {}) {
    if (!hwnd_) Create();
    hintOn_ = false;  // a real candidate list takes the window back from the mode hint
    KillTimer(hwnd_, 1);  // ... and the hint's 400 ms timer must not hide the list later
    origVertical_ = vertical;
    pageSize_ = pageSize;
    // Measure against the destination monitor's DPI without moving a visible window first.
    const int dpi = DpiForPoint(at);
    const int oldDpi = dpi_;
    if (dpi != dpi_ || !font_) {
      if (font_) DeleteObject(font_);
      if (indexFont_) DeleteObject(indexFont_);
      if (commentFont_) DeleteObject(commentFont_);
      dpi_ = dpi;
      font_ = CreateFontW(-S(kFontPx), 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET, 0, 0, CLEARTYPE_QUALITY, 0, L"Microsoft JhengHei UI");
      indexFont_ = CreateFontW(-S(kIndexPx), 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET, 0, 0, CLEARTYPE_QUALITY, 0, L"Microsoft JhengHei UI");
      commentFont_ = CreateFontW(-S(kCommentPx), 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET, 0, 0, CLEARTYPE_QUALITY, 0, L"Microsoft JhengHei UI");
      HDC dc = GetDC(hwnd_);
      HGDIOBJ old = SelectObject(dc, font_);
      SIZE sz = {};
      GetTextExtentPoint32W(dc, L"中1", 2, &sz);
      textH_ = sz.cy > 0 ? (int)sz.cy : S(kFontPx);
      SelectObject(dc, indexFont_);
      GetTextExtentPoint32W(dc, L"1.", 2, &sz);
      indexH_ = sz.cy > 0 ? (int)sz.cy : S(kIndexPx);
      SelectObject(dc, commentFont_);
      GetTextExtentPoint32W(dc, L"第1頁", 3, &sz);
      commentH_ = sz.cy > 0 ? (int)sz.cy : S(kCommentPx);
      SelectObject(dc, old);
      ReleaseDC(hwnd_, dc);
    }
    lineH_ = textH_ + S(7);
    int ww = 0, wh = 0;
    std::vector<int> widths;
    std::vector<ItemMetric> metrics;
    metrics.reserve(items.size());
    widths.reserve(items.size());
    int nextColIndexW = 0;
    const bool showPager = (pageNo > 0 || !isLast) && !items.empty();
    const int nextFooterH = showPager ? commentH_ + S(12) : 0;
    const int refFooterH = pageSize > 1 ? commentH_ + S(12) : 0;
    int nextPagerMin = pageSize > 1 ? S(156) : 0;
    int nextLabelW = 0;
    const int nextArrowW = showPager ? S(28) : 0;
    std::wstring nextPageLabel;
    {
      HDC dc = GetDC(hwnd_);
      HGDIOBJ old = SelectObject(dc, font_);
      for (const auto &s : items) {
        ItemMetric m;
        SIZE sz = {};
        if (!s.index.empty()) {
          SelectObject(dc, indexFont_);
          GetTextExtentPoint32W(dc, s.index.c_str(), (int)s.index.size(), &sz);
          m.indexW = (int)sz.cx;
          if (m.indexW > nextColIndexW) nextColIndexW = m.indexW;
        }
        if (!s.text.empty()) {
          SelectObject(dc, font_);
          GetTextExtentPoint32W(dc, s.text.c_str(), (int)s.text.size(), &sz);
          m.textW = (int)sz.cx;
        }
        if (!s.comment.empty()) {
          SelectObject(dc, commentFont_);
          GetTextExtentPoint32W(dc, s.comment.c_str(), (int)s.comment.size(), &sz);
          m.commentW = (int)sz.cx;
        }
        metrics.push_back(m);
      }
      for (const auto &m : metrics) {
        int w = 0;
        if (vertical) w = (nextColIndexW > 0 ? nextColIndexW + S(6) : 0) + m.textW + (m.commentW > 0 ? S(8) + m.commentW : 0);
        else w = (m.indexW > 0 ? m.indexW + S(4) : 0) + m.textW + (m.commentW > 0 ? S(6) + m.commentW : 0);
        widths.push_back(w);
      }
      if (showPager) {
        SelectObject(dc, commentFont_);
        nextPageLabel = L"第 " + std::to_wstring(pageNo < 0 ? 1 : pageNo + 1) + L" 頁";
        SIZE ls = {};
        GetTextExtentPoint32W(dc, nextPageLabel.c_str(), (int)nextPageLabel.size(), &ls);
        nextLabelW = (int)ls.cx;
        nextPagerMin = nextArrowW + S(8) + nextLabelW + S(8) + nextArrowW + S(16);
      }
      SelectObject(dc, old);
      ReleaseDC(hwnd_, dc);
    }
    // Paint and hit-test share one cell layout (kx::FitCandidates), so a panel short of room
    // re-flows its candidates into that room instead of clipping them (Mac review 2026-11-06 P2).
    RECT wr0, cr0;
    GetWindowRect(hwnd_, &wr0); GetClientRect(hwnd_, &cr0);
    const int inset = max(0, (int)((wr0.right - wr0.left) - cr0.right) / 2);  // WS_BORDER per side
    const kx::CandGeom geom{lineH_, S(14), S(6), S(20), S(4), inset, nextFooterH, nextPagerMin, refFooterH};
    const bool oldVert = vertical_;
    const int oldFooterH = footerH_;
    const std::vector<kx::Rect> oldCells = cells_;
    vertical_ = vertical;
    cells_ = kx::LayoutCells(widths, lineH_, vertical_, 1 << 30, 1 << 30, geom.padX, geom.padY, geom.gapX, &ww, &wh);
    if (nextPagerMin > ww) ww = nextPagerMin;
    ww += 2 * inset; wh += nextFooterH + 2 * inset;
    MONITORINFO mi = {sizeof mi};
    if (GetMonitorInfoW(MonitorFromPoint(at, MONITOR_DEFAULTTONEAREST), &mi)) {
      RECT wa = mi.rcWork;
      const kx::Rect area{wa.left, wa.top, wa.right, wa.bottom};
      const kx::Rect caretLine{at.x, at.y - 2 - lineAbove, at.x + 8, at.y - 2};
      const bool sameLine = stickyHow_ == 0 || stickyHow_ == 1 || stickyHow_ == 2;
      const bool stick = hwnd_ && IsWindowVisible(hwnd_) && sameLine &&
                         abs(caretLine.top - stickyTop_) <= S(8) && abs(caretLine.bottom - stickyBottom_) <= S(8);
      POINT at2 = at;
      int how = -1, shown = 0;
      bool vert = vertical_;
      const int natW = ww, natH = wh;
      kx::Rect placed = kx::FitCandidates(widths, vertical_, caretLine, area, geom, &cells_, &shown, &how, &vert,
                                         pageSize, stick ? stickyHow_ : -1);
      vertical_ = vert;
      if (placed.Width() != natW || placed.Height() != natH || shown != (int)items.size())
        Trace("cand relayout " + std::to_string(natW) + "x" + std::to_string(natH) + " -> " +
              std::to_string(placed.Width()) + "x" + std::to_string(placed.Height()) + " shown=" +
              std::to_string(shown) + "/" + std::to_string(items.size()));
      at2.x = placed.left;
      at2.y = placed.top;
      at = at2;
      ww = placed.Width();
      wh = placed.Height();
      Trace("cand place=" + std::to_string(how) + " at=" + std::to_string(at.x) + "," + std::to_string(at.y) +
            " wh=" + std::to_string(ww) + "x" + std::to_string(wh));
      if (how == 0 || how == 1 || how == 2) {
        stickyHow_ = how;
        stickyTop_ = caretLine.top;
        stickyBottom_ = caretLine.bottom;
      } else {
        stickyHow_ = -1;
      }
    }
    const bool wasVisible = IsWindowVisible(hwnd_) != FALSE;
    const RECT nextRect{at.x, at.y, at.x + ww, at.y + wh};
    const bool sameRect = wasVisible && EqualRect(&lastWinRect_, &nextRect);
    const bool contentChanged = !wasVisible || items != items_ || pageNo != pageNo_ || isLast != isLast_ ||
                                vertical_ != oldVert || nextFooterH != oldFooterH || dpi != oldDpi ||
                                !SameCells(cells_, oldCells);
    const bool sameVisual = !contentChanged && highlighted == highlighted_;
    items_ = items;
    metrics_ = std::move(metrics);
    colIndexW_ = nextColIndexW;
    pageNo_ = pageNo; isLast_ = isLast; highlighted_ = highlighted;
    footerH_ = nextFooterH; arrowW_ = nextArrowW; labelW_ = nextLabelW; pagerMin_ = nextPagerMin;
    pageLabel_ = std::move(nextPageLabel);
    pick_ = std::move(pick); page_ = std::move(page); pressed_ = -1;
    if (contentChanged) hovered_ = -1;
    if (page_) ArmWheel(); else DisarmWheel();
    // Some hosts (WebView2 panels such as Raycast's search, browser popups) hide their window
    // without a TSF focus change, so OnSetFocus(FALSE) never arrives and this topmost list stays
    // on screen over other apps (reported 2026-10-27). While the list is visible, watch the
    // host's foreground root and hide when it is no longer ours.
    HWND fg = GetForegroundWindow();
    fgRoot_ = fg ? GetAncestor(fg, GA_ROOT) : nullptr;
    if (fgRoot_) SetTimer(hwnd_, 2, 250, nullptr);
    if (sameRect && sameVisual) return;
    lastWinRect_ = nextRect;
    Present(at.x, at.y, ww, wh, !wasVisible);
  }
  void Reposition(POINT at, int lineAbove) {
    if (!hwnd_ || !IsWindowVisible(hwnd_) || items_.empty() || hintOn_) return;
    auto items = items_;
    auto pick = pick_;
    auto page = page_;
    Show(items, at, lineAbove, origVertical_, pageSize_, std::move(pick), pageNo_, isLast_, highlighted_, std::move(page));
  }
  int Dpi() const { return dpi_ ? dpi_ : 96; }
  void Hide(bool force = false) {
    if (!hwnd_ || (hintOn_ && !force)) return;  // focus loss also cancels a mode hint
    pick_ = {}; page_ = {}; pressed_ = -1; hovered_ = -1; trackingLeave_ = false;
    footerH_ = 0;
    lastWinRect_ = {};
    DisarmWheel();
    if (force) { hintOn_ = false; KillTimer(hwnd_, 1); items_.clear(); metrics_.clear(); }
    KillTimer(hwnd_, 2);
    stickyHow_ = -1;
    ShowWindow(hwnd_, SW_HIDE);
  }
  // Mode hint ("中"/"英"): the candidate window for 400 ms, so the switch is visible without
  // a second window class and without touching the keyboard. The modifier-up that follows the
  // switch runs Update() -> Hide(), so the window is held until the timer fires.
  void Hint(const std::wstring &s, POINT at) {
    Show({s}, at, 20, true, 1);
    hintOn_ = true;
    if (hwnd_) SetTimer(hwnd_, 1, 400, nullptr);
  }
  void Destroy() {
    pick_ = {}; page_ = {}; pressed_ = -1; hovered_ = -1; trackingLeave_ = false;
    lastWinRect_ = {};
    DisarmWheel();
    if (hwnd_) { KillTimer(hwnd_, 1); KillTimer(hwnd_, 2); DestroyWindow(hwnd_); }
    hwnd_ = nullptr;
    ReleaseBackBuffer();
    if (font_) DeleteObject(font_); font_ = nullptr;
    if (indexFont_) DeleteObject(indexFont_); indexFont_ = nullptr;
    if (commentFont_) DeleteObject(commentFont_); commentFont_ = nullptr;
    if (brBg_) DeleteObject(brBg_); brBg_ = nullptr;
    if (brSel_) DeleteObject(brSel_); brSel_ = nullptr;
    if (brHover_) DeleteObject(brHover_); brHover_ = nullptr;
    if (brAccent_) DeleteObject(brAccent_); brAccent_ = nullptr;
    if (brHair_) DeleteObject(brHair_); brHair_ = nullptr;
    if (penSel_) DeleteObject(penSel_); penSel_ = nullptr;
    if (penHover_) DeleteObject(penHover_); penHover_ = nullptr;
  }

 private:
  struct ItemMetric { int indexW = 0, textW = 0, commentW = 0; };
  static bool SameCells(const std::vector<kx::Rect> &a, const std::vector<kx::Rect> &b) {
    if (a.size() != b.size()) return false;
    for (size_t i = 0; i < a.size(); ++i)
      if (a[i].left != b[i].left || a[i].top != b[i].top || a[i].right != b[i].right || a[i].bottom != b[i].bottom)
        return false;
    return true;
  }
  int DpiForPoint(POINT pt) const {
    using GetCtxFn = HANDLE(WINAPI *)(HWND);
    using GetAwareFn = int(WINAPI *)(HANDLE);
    using GetSysDpiFn = UINT(WINAPI *)();
    using GetMonDpiFn = HRESULT(WINAPI *)(HMONITOR, int, UINT *, UINT *);
    static HMODULE u32 = GetModuleHandleW(L"user32.dll");
    static auto getCtx = u32 ? (GetCtxFn)GetProcAddress(u32, "GetWindowDpiAwarenessContext") : nullptr;
    static auto getAware = u32 ? (GetAwareFn)GetProcAddress(u32, "GetAwarenessFromDpiAwarenessContext") : nullptr;
    static auto getSysDpi = u32 ? (GetSysDpiFn)GetProcAddress(u32, "GetDpiForSystem") : nullptr;
    static HMODULE shcore = LoadLibraryW(L"shcore.dll");
    static auto getMonDpi = shcore ? (GetMonDpiFn)GetProcAddress(shcore, "GetDpiForMonitor") : nullptr;
    if (hwnd_ && getCtx && getAware) {
      int aw = getAware(getCtx(hwnd_));
      if (aw == 0) return 96;  // DPI_AWARENESS_UNAWARE
      if (aw == 1) return getSysDpi ? (int)getSysDpi() : 96;  // DPI_AWARENESS_SYSTEM_AWARE
      if (aw == 2 && getMonDpi) {  // DPI_AWARENESS_PER_MONITOR_AWARE
        HMONITOR mon = MonitorFromPoint(pt, MONITOR_DEFAULTTONEAREST);
        UINT dx = 0, dy = 0;
        if (mon && SUCCEEDED(getMonDpi(mon, 0 /* MDT_EFFECTIVE_DPI */, &dx, &dy)) && dx > 0) return (int)dx;
      }
    }
    int d = hwnd_ ? (int)GetDpiForWindow(hwnd_) : 96;
    return d > 0 ? d : 96;
  }
  void EnsureBrushes() {
    if (!brBg_) brBg_ = CreateSolidBrush(RGB(0x16, 0x18, 0x1d));
    if (!brSel_) brSel_ = CreateSolidBrush(RGB(0x25, 0x2a, 0x34));
    if (!brHover_) brHover_ = CreateSolidBrush(RGB(0x1e, 0x22, 0x2a));
    if (!brAccent_) brAccent_ = CreateSolidBrush(RGB(0xd4, 0xa8, 0x62));
    if (!brHair_) brHair_ = CreateSolidBrush(RGB(0x26, 0x2b, 0x34));
    if (!penSel_) penSel_ = CreatePen(PS_SOLID, 1, RGB(0x36, 0x3d, 0x4b));
    if (!penHover_) penHover_ = CreatePen(PS_SOLID, 1, RGB(0x29, 0x2e, 0x38));
  }
  bool EnsureBackBuffer(int cw, int ch) {
    if (cw <= 0 || ch <= 0) return false;
    if (memDC_ && memW_ == cw && memH_ == ch && memBits_) return true;
    ReleaseBackBuffer();
    memDC_ = CreateCompatibleDC(nullptr);
    if (!memDC_) return false;
    BITMAPINFO bi = {};
    bi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bi.bmiHeader.biWidth = cw;
    bi.bmiHeader.biHeight = -ch;  // top-down 32-bit DIB
    bi.bmiHeader.biPlanes = 1;
    bi.bmiHeader.biBitCount = 32;
    bi.bmiHeader.biCompression = BI_RGB;
    void *bits = nullptr;
    memBmp_ = CreateDIBSection(memDC_, &bi, DIB_RGB_COLORS, &bits, nullptr, 0);
    if (!memBmp_ || !bits) { ReleaseBackBuffer(); return false; }
    memOldBmp_ = SelectObject(memDC_, memBmp_);
    memBits_ = (DWORD *)bits;
    memW_ = cw;
    memH_ = ch;
    return true;
  }
  void FinalizeRoundedAlpha(int w, int h) {
    if (!memBits_ || w <= 0 || h <= 0) return;
    GdiFlush();
    const float r = (float)S(8) < 0.5f * (float)(w < h ? w : h) ? (float)S(8) : 0.5f * (float)(w < h ? w : h);
    const int ir = (int)ceilf(r);
    const int brR = 0x2d, brG = 0x32, brB = 0x3c;
    const DWORD brPx = 0xFF000000u | (DWORD)(brR << 16) | (DWORD)(brG << 8) | (DWORD)brB;
    auto clamp01 = [](float v) { return v < 0.0f ? 0.0f : (v > 1.0f ? 1.0f : v); };
    for (int y = 0; y < h; ++y) {
      DWORD *row = memBits_ + y * w;
      const int ly = y < ir ? y : (y >= h - ir ? h - 1 - y : -1);
      for (int x = 0; x < w; ++x) {
        const int lx = x < ir ? x : (x >= w - ir ? w - 1 - x : -1);
        if (lx >= 0 && ly >= 0) {
          const float dx = r - ((float)lx + 0.5f);
          const float dy = r - ((float)ly + 0.5f);
          if (dx > 0.0f && dy > 0.0f) {
            const float d = sqrtf(dx * dx + dy * dy) - r;
            const float cov = clamp01(0.5f - d);
            if (cov <= 0.0f) { row[x] = 0; continue; }
            const float bMix = clamp01(1.0f - fabsf(d + 0.5f));
            const DWORD p = row[x];
            const float pR = (float)((p >> 16) & 0xFF);
            const float pG = (float)((p >> 8) & 0xFF);
            const float pB = (float)(p & 0xFF);
            const float mR = pR + ((float)brR - pR) * bMix;
            const float mG = pG + ((float)brG - pG) * bMix;
            const float mB = pB + ((float)brB - pB) * bMix;
            const unsigned int a = (unsigned int)(cov * 255.0f + 0.5f);
            const unsigned int outR = (unsigned int)(mR * cov + 0.5f);
            const unsigned int outG = (unsigned int)(mG * cov + 0.5f);
            const unsigned int outB = (unsigned int)(mB * cov + 0.5f);
            row[x] = (a << 24) | ((outR < a ? outR : a) << 16) | ((outG < a ? outG : a) << 8) | (outB < a ? outB : a);
            continue;
          }
        }
        if (x == 0 || x == w - 1 || y == 0 || y == h - 1) row[x] = brPx;
        else row[x] |= 0xFF000000u;
      }
    }
  }
  void Present(int x, int y, int w, int h, bool showIfHidden) {
    if (!hwnd_ || w <= 0 || h <= 0 || !EnsureBackBuffer(w, h)) return;
    PaintContent(memDC_, RECT{0, 0, w, h});
    FinalizeRoundedAlpha(w, h);
    POINT ptDst{x, y};
    POINT ptSrc{0, 0};
    SIZE sz{w, h};
    BLENDFUNCTION bf{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
    UpdateLayeredWindow(hwnd_, nullptr, &ptDst, &sz, memDC_, &ptSrc, 0, &bf, ULW_ALPHA);
    if (showIfHidden)
      SetWindowPos(hwnd_, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW);
  }
  void ReleaseBackBuffer() {
    if (memDC_) {
      if (memOldBmp_) SelectObject(memDC_, memOldBmp_);
      DeleteDC(memDC_);
    }
    if (memBmp_) DeleteObject(memBmp_);
    memDC_ = nullptr; memBmp_ = nullptr; memOldBmp_ = nullptr; memBits_ = nullptr; memW_ = 0; memH_ = 0;
  }
  int HitItem(POINT pt) {
    if (hintOn_ || !pick_ || !IsWindowVisible(hwnd_) || !ScreenToClient(hwnd_, &pt)) return -1;
    RECT rc; GetClientRect(hwnd_, &rc);
    for (size_t i = 0; i < cells_.size() && i < items_.size(); ++i) {
      const kx::Rect &c = cells_[i];
      // Hidden cells are empty; a cell cut by the window edge only counts where it is visible.
      if (!kx::IsEmpty(c) && pt.x >= c.left && pt.x < c.right && pt.x < rc.right && pt.y >= c.top && pt.y < c.bottom && pt.y < rc.bottom)
        return (int)i;
    }
    // Footer arrows are not candidates. A code >= 0 keeps NCHITTEST as HTCLIENT so the
    // click does not fall through; Pick is not called for these (see WM_LBUTTONUP).
    if (footerH_ > 0 && page_) {
      RECT prev, next, label;
      if (FooterRects(rc, &prev, &next, &label)) {
        if (pt.x >= prev.left && pt.x < prev.right && pt.y >= prev.top && pt.y < prev.bottom) return kPagePrev;
        if (pt.x >= next.left && pt.x < next.right && pt.y >= next.top && pt.y < next.bottom) return kPageNext;
      }
    }
    return -1;
  }
  void Create() {
    static bool reg = false;
    if (!reg) {
      WNDCLASSW wc = {};
      wc.lpfnWndProc = Proc;
      wc.hInstance = g_hinst;
      wc.lpszClassName = L"KINFXInputCand";
      wc.hCursor = LoadCursor(nullptr, IDC_ARROW);
      RegisterClassW(&wc);
      reg = true;
    }
    hwnd_ = CreateWindowExW(WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED,
                            L"KINFXInputCand", L"", WS_POPUP,
                            0, 0, 10, 10, nullptr, nullptr, g_hinst, nullptr);
    SetWindowLongPtrW(hwnd_, GWLP_USERDATA, (LONG_PTR)this);
    EnsureBrushes();
  }
  void PaintContent(HDC dc, const RECT &rc) {
    EnsureBrushes();
    FillRect(dc, &rc, brBg_);
    SetBkMode(dc, TRANSPARENT);
    const bool singleCol = vertical_ && (cells_.size() <= 1 || cells_.back().left == cells_[0].left);
    HGDIOBJ oldFont = SelectObject(dc, font_);
    HGDIOBJ oldPen = SelectObject(dc, GetStockObject(NULL_PEN));
    HGDIOBJ oldBrush = SelectObject(dc, GetStockObject(NULL_BRUSH));
    for (size_t i = 0; i < items_.size() && i < cells_.size(); ++i) {
      if (kx::IsEmpty(cells_[i])) continue;  // hidden: does not fit even after re-flow
      const kx::Rect &cell = cells_[i];
      const bool isSel = (int)i == highlighted_;
      const bool isHov = !isSel && (int)i == hovered_ && !hintOn_;
      if (isSel || isHov) {
        RECT hr;
        hr.top = cell.top + S(1);
        hr.bottom = cell.bottom - S(1);
        if (singleCol) {
          hr.left = S(6);
          hr.right = rc.right - S(6);
        } else if (vertical_) {
          hr.left = cell.left - S(6) > S(4) ? cell.left - S(6) : S(4);
          hr.right = cell.right + S(6) < rc.right - S(4) ? cell.right + S(6) : rc.right - S(4);
        } else {
          const ItemMetric m = i < metrics_.size() ? metrics_[i] : ItemMetric{};
          const int itemW = (m.indexW > 0 ? m.indexW + S(4) : 0) + m.textW + (m.commentW > 0 ? S(6) + m.commentW : 0);
          const int contentRight = cell.left + itemW < cell.right ? cell.left + itemW : cell.right;
          hr.left = cell.left - S(6) > S(4) ? cell.left - S(6) : S(4);
          hr.right = contentRight + S(6) < rc.right - S(4) ? contentRight + S(6) : rc.right - S(4);
        }
        if (hr.right > hr.left && hr.bottom > hr.top) {
          SelectObject(dc, isSel ? penSel_ : penHover_);
          SelectObject(dc, isSel ? brSel_ : brHover_);
          RoundRect(dc, hr.left, hr.top, hr.right, hr.bottom, S(6), S(6));
          if (isSel) {
            if (vertical_) {
              RECT bar{hr.left + S(2), hr.top + S(5), hr.left + S(5), hr.bottom - S(5)};
              if (bar.bottom > bar.top) FillRect(dc, &bar, brAccent_);
            } else {
              RECT bar{hr.left + S(6), hr.bottom - S(3), hr.right - S(6), hr.bottom - S(1)};
              if (bar.right > bar.left) FillRect(dc, &bar, brAccent_);
            }
          }
        }
      }
      const CandItem &item = items_[i];
      if (hintOn_ || (items_.size() == 1 && item.index.empty() && item.comment.empty())) {
        SelectObject(dc, font_);
        SetTextColor(dc, RGB(0xf2, 0xf4, 0xf8));
        RECT tr = rc;
        DrawTextW(dc, item.text.c_str(), (int)item.text.size(), &tr, DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
        continue;
      }
      const ItemMetric m = i < metrics_.size() ? metrics_[i] : ItemMetric{};
      const int rowH = cell.bottom - cell.top;
      int x = cell.left;
      if (!item.index.empty()) {
        SelectObject(dc, indexFont_);
        SetTextColor(dc, isSel ? RGB(0xd4, 0xa8, 0x62) : RGB(0x76, 0x7f, 0x8e));
        const int yIdx = cell.top + max(0, (rowH - indexH_) / 2);
        TextOutW(dc, x, yIdx, item.index.c_str(), (int)item.index.size());
        x += (vertical_ ? colIndexW_ + S(6) : m.indexW + S(4));
      }
      if (!item.text.empty()) {
        SelectObject(dc, font_);
        SetTextColor(dc, isSel ? RGB(0xf2, 0xf4, 0xf8) : RGB(0xdc, 0xe0, 0xe6));
        const int yTxt = cell.top + max(0, (rowH - textH_) / 2);
        TextOutW(dc, x, yTxt, item.text.c_str(), (int)item.text.size());
        x += m.textW;
      }
      if (!item.comment.empty()) {
        SelectObject(dc, commentFont_);
        SetTextColor(dc, isSel ? RGB(0x9a, 0xa4, 0xb4) : RGB(0x7e, 0x88, 0x98));
        const int yCom = cell.top + max(0, (rowH - commentH_) / 2);
        x += vertical_ ? S(8) : S(6);
        TextOutW(dc, x, yCom, item.comment.c_str(), (int)item.comment.size());
      }
    }
    if (footerH_ > 0) PaintFooter(dc, rc);
    SelectObject(dc, oldBrush);
    SelectObject(dc, oldPen);
    SelectObject(dc, oldFont);
  }
  static LRESULT CALLBACK Proc(HWND h, UINT m, WPARAM w, LPARAM l) {
    auto *self = (CandWin *)GetWindowLongPtrW(h, GWLP_USERDATA);
    if (m == WM_ERASEBKGND) return 1;
    if (m == WM_NCHITTEST) {
      POINT pt = {(short)LOWORD(l), (short)HIWORD(l)};
      return self && self->HitItem(pt) >= 0 ? HTCLIENT : HTTRANSPARENT;
    }
    if (m == WM_MOUSEACTIVATE) return MA_NOACTIVATE;
    if (m == WM_MOUSEMOVE && self) {
      if (!self->trackingLeave_) {
        TRACKMOUSEEVENT tme = {sizeof tme, TME_LEAVE, h, 0};
        if (TrackMouseEvent(&tme)) self->trackingLeave_ = true;
      }
      POINT pt = {(short)LOWORD(l), (short)HIWORD(l)};
      ClientToScreen(h, &pt);
      int hit = self->HitItem(pt);
      if (hit != self->hovered_) {
        self->hovered_ = hit;
        const int lw = self->lastWinRect_.right - self->lastWinRect_.left;
        const int lh = self->lastWinRect_.bottom - self->lastWinRect_.top;
        if (IsWindowVisible(h) && lw > 0 && lh > 0)
          self->Present(self->lastWinRect_.left, self->lastWinRect_.top, lw, lh, false);
      }
      return 0;
    }
    if (m == WM_MOUSELEAVE && self) {
      self->trackingLeave_ = false;
      if (self->hovered_ != -1) {
        self->hovered_ = -1;
        const int lw = self->lastWinRect_.right - self->lastWinRect_.left;
        const int lh = self->lastWinRect_.bottom - self->lastWinRect_.top;
        if (IsWindowVisible(h) && lw > 0 && lh > 0)
          self->Present(self->lastWinRect_.left, self->lastWinRect_.top, lw, lh, false);
      }
      return 0;
    }
    if (m == WM_LBUTTONDOWN) {
      POINT pt; GetCursorPos(&pt); if (self) self->pressed_ = self->HitItem(pt); return 0;
    }
    if (m == WM_LBUTTONUP) {
      POINT pt; GetCursorPos(&pt);
      if (self) {
        int item = self->HitItem(pt), pressed = self->pressed_; self->pressed_ = -1;
        if (item == kPagePrev || item == kPageNext) {
          auto page = self->page_;
          bool down = item == kPageNext;
          if (item == pressed && self->footerH_ > 0 && page) page(down);
          return 0;
        }
        auto pick = self->pick_;  // callback may replace/destroy the window; no self access afterwards
        if (item >= 0 && item == pressed && pick) pick(item);
      }
      return 0;
    }
    if (m == WM_MOUSEWHEEL && self && self->page_ && self->footerH_ > 0) {
      int delta = (short)HIWORD(w);
      if (delta) self->PageByWheel(delta < 0);
      return 0;
    }
    if (m == WM_TIMER) {
      if (w == 1) {
        if (self) { self->hintOn_ = false; self->lastWinRect_ = {}; self->hovered_ = -1; self->trackingLeave_ = false; }
        KillTimer(h, 1);
        KillTimer(h, 2);
        ShowWindow(h, SW_HIDE);
        return 0;  // end of the mode hint's 400 ms
      }
      if (w == 2 && self) {
        HWND fg = GetForegroundWindow();
        // A hidden host can still be the foreground window (Windows only moves it when another
        // window activates), so the window's own visibility counts as lost focus too.
        bool lost = !fg || GetAncestor(fg, GA_ROOT) != self->fgRoot_ || !IsWindowVisible(self->fgRoot_) || IsIconic(self->fgRoot_);
        if (lost) {
          KillTimer(h, 2);
          self->hintOn_ = false;
          self->hovered_ = -1;
          self->trackingLeave_ = false;
          self->lastWinRect_ = {};
          self->stickyHow_ = -1;
          self->DisarmWheel();
          ShowWindow(h, SW_HIDE);
          Trace("cand hidden: app lost foreground");
        }
        return 0;  // foreground watchdog
      }
      return 0;
    }
    if (m == WM_PAINT) {
      PAINTSTRUCT ps;
      BeginPaint(h, &ps);
      EndPaint(h, &ps);
      return 0;
    }
    return DefWindowProcW(h, m, w, l);
  }
  HWND hwnd_ = nullptr;
  HFONT font_ = nullptr, indexFont_ = nullptr, commentFont_ = nullptr;
  HBRUSH brBg_ = nullptr, brSel_ = nullptr, brHover_ = nullptr, brAccent_ = nullptr, brHair_ = nullptr;
  HPEN penSel_ = nullptr, penHover_ = nullptr;
  HDC memDC_ = nullptr;
  HBITMAP memBmp_ = nullptr;
  HGDIOBJ memOldBmp_ = nullptr;
  DWORD *memBits_ = nullptr;
  int memW_ = 0, memH_ = 0;
  std::vector<CandItem> items_;
  std::vector<ItemMetric> metrics_;
  std::vector<kx::Rect> cells_;  // client-space cell per item: the one layout paint and hit-test share
  std::function<void(int)> pick_;
  int pressed_ = -1, hovered_ = -1;
  bool trackingLeave_ = false;
  bool vertical_ = true, origVertical_ = true;
  bool hintOn_ = false;  // the window is showing 中/英 and must survive the next Hide()
  HWND fgRoot_ = nullptr;  // foreground root the list was shown for (timer 2 hides when it changes)
  int lineH_ = 24, textH_ = 21, indexH_ = 16, commentH_ = 15, colIndexW_ = 0;
  int dpi_ = 0;
  int pageSize_ = 9;
  int stickyHow_ = -1;  // last side (0 below / 1 above / 2 right) while the panel stayed visible; cleared in Hide()
  int stickyTop_ = 0, stickyBottom_ = 0;  // caret line that side was chosen for
  RECT lastWinRect_ = {};
  static const int kFontPx = 19, kIndexPx = 14, kCommentPx = 13;
  static const int kPagePrev = 1000, kPageNext = 1001;  // HitItem codes; not candidate indexes
  int S(int px) const { return MulDiv(px, dpi_ ? dpi_ : 96, 96); }
  // Shared by paint and hit-test. Arrows are a fixed hit target; the label is centered between them.
  bool FooterRects(const RECT &rc, RECT *prev, RECT *next, RECT *label) const {
    if (footerH_ <= 0 || arrowW_ <= 0) return false;
    const int clientW = rc.right - rc.left, clientH = rc.bottom - rc.top;
    if (clientW <= 0 || clientH < footerH_) return false;
    const int group = arrowW_ + S(8) + labelW_ + S(8) + arrowW_;
    int x = max(S(4), (clientW - group) / 2);
    const int y = clientH - footerH_ + S(4);
    const int h = max(1, footerH_ - S(6));
    *prev = RECT{x, y, x + arrowW_, y + h};
    x += arrowW_ + S(8);
    *label = RECT{x, y, x + labelW_, y + h};
    x += labelW_ + S(8);
    *next = RECT{x, y, x + arrowW_, y + h};
    return true;
  }
  void PaintFooter(HDC dc, const RECT &rc) const {
    RECT prev, next, label;
    if (!FooterRects(rc, &prev, &next, &label)) return;
    const int yLine = rc.bottom - footerH_;
    RECT line{S(8), yLine, rc.right - S(8), yLine + 1};
    if (line.right > line.left) FillRect(dc, &line, brHair_);
    SelectObject(dc, commentFont_);
    auto arrow = [&](const RECT &r, const wchar_t *glyph, bool hov) {
      if (hov) {
        SelectObject(dc, penHover_);
        SelectObject(dc, brHover_);
        RoundRect(dc, r.left, r.top, r.right, r.bottom, S(4), S(4));
      }
      SetTextColor(dc, hov ? RGB(0xf2, 0xf4, 0xf8) : RGB(0xa8, 0xb2, 0xc0));
      DrawTextW(dc, glyph, -1, const_cast<RECT *>(&r), DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
    };
    arrow(prev, L"◀", hovered_ == kPagePrev);
    arrow(next, L"▶", hovered_ == kPageNext);
    SetTextColor(dc, RGB(0x7e, 0x88, 0x98));
    DrawTextW(dc, pageLabel_.c_str(), (int)pageLabel_.size(), &label, DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
  }
  void PageByWheel(bool down) {
    if (paging_ || !page_ || footerH_ <= 0) return;
    auto page = page_;
    paging_ = true;
    page(down);
    paging_ = false;
  }
  // A NOACTIVATE popup does not get WM_MOUSEWHEEL (that goes to the focus window).
  // A thread hook, only while this list is up, pages when the cursor is over it and
  // leaves every other wheel event alone. Not a machine-wide hook.
  void ArmWheel() {
    if (wheelHook_ && wheelSelf_ == this) return;
    DisarmWheel();
    wheelSelf_ = this;
    wheelHook_ = SetWindowsHookExW(WH_MOUSE, WheelProc, g_hinst, GetCurrentThreadId());
    if (!wheelHook_) wheelSelf_ = nullptr;
  }
  void DisarmWheel() {
    if (wheelSelf_ == this) wheelSelf_ = nullptr;
    if (!wheelHook_ || wheelSelf_) return;  // another panel still owns the hook
    HHOOK h = wheelHook_;
    wheelHook_ = nullptr;
    UnhookWindowsHookEx(h);
  }
  static LRESULT CALLBACK WheelProc(int code, WPARAM w, LPARAM l) {
    if (code >= 0 && l && w == WM_MOUSEWHEEL && wheelSelf_ && wheelSelf_->page_ && wheelSelf_->footerH_ > 0 &&
        wheelSelf_->hwnd_ && IsWindowVisible(wheelSelf_->hwnd_)) {
      auto *ex = (MOUSEHOOKSTRUCTEX *)l;
      if (WindowFromPoint(ex->pt) == wheelSelf_->hwnd_) {
        int delta = (short)HIWORD(ex->mouseData);
        if (delta) wheelSelf_->PageByWheel(delta < 0);
        return 1;  // the list ate it; the app must not also scroll
      }
    }
    return CallNextHookEx(wheelHook_, code, w, l);
  }
  std::function<void(bool)> page_;
  std::wstring pageLabel_;
  int pageNo_ = 0;
  int highlighted_ = -1;
  int footerH_ = 0, arrowW_ = 0, labelW_ = 0, pagerMin_ = 0;
  bool isLast_ = true;
  bool paging_ = false;
  static HHOOK wheelHook_;
  static CandWin *wheelSelf_;
};

HHOOK CandWin::wheelHook_ = nullptr;
CandWin *CandWin::wheelSelf_ = nullptr;

// ---------- edit session helper ----------
class EditSession : public ITfEditSession {
 public:
  explicit EditSession(std::function<void(TfEditCookie)> f) : f_(std::move(f)) { InterlockedIncrement(&g_refs); }
  ~EditSession() { InterlockedDecrement(&g_refs); }
  STDMETHODIMP QueryInterface(REFIID r, void **p) override {
    if (r == IID_IUnknown || r == IID_ITfEditSession) { *p = this; AddRef(); return S_OK; }
    *p = nullptr;
    return E_NOINTERFACE;
  }
  STDMETHODIMP_(ULONG) AddRef() override { return ++ref_; }
  STDMETHODIMP_(ULONG) Release() override { ULONG r = --ref_; if (!r) delete this; return r; }
  STDMETHODIMP DoEditSession(TfEditCookie ec) override { f_(ec); return S_OK; }

 private:
  std::function<void(TfEditCookie)> f_;
  ULONG ref_ = 1;
};

// ---------- the text service ----------
class Tip : public ITfTextInputProcessorEx, public ITfKeyEventSink, public ITfCompositionSink,
            public ITfThreadMgrEventSink, public ITfTextEditSink, public ITfTextLayoutSink {
 public:
  Tip() { InterlockedIncrement(&g_refs); }
  ~Tip() { InterlockedDecrement(&g_refs); }

  STDMETHODIMP QueryInterface(REFIID r, void **p) override {
    if (r == IID_IUnknown || r == IID_ITfTextInputProcessor || r == IID_ITfTextInputProcessorEx) *p = (ITfTextInputProcessorEx *)this;
    else if (r == IID_ITfKeyEventSink) *p = (ITfKeyEventSink *)this;
    else if (r == IID_ITfCompositionSink) *p = (ITfCompositionSink *)this;
    else if (r == IID_ITfThreadMgrEventSink) *p = (ITfThreadMgrEventSink *)this;
    else if (r == IID_ITfTextEditSink) *p = (ITfTextEditSink *)this;
    else if (r == IID_ITfTextLayoutSink) *p = (ITfTextLayoutSink *)this;
    else { *p = nullptr; return E_NOINTERFACE; }
    AddRef();
    return S_OK;
  }
  STDMETHODIMP_(ULONG) AddRef() override { return ++ref_; }
  STDMETHODIMP_(ULONG) Release() override { ULONG r = --ref_; if (!r) delete this; return r; }

  STDMETHODIMP Activate(ITfThreadMgr *tm, TfClientId id) override { return ActivateEx(tm, id, 0); }
  STDMETHODIMP ActivateEx(ITfThreadMgr *tm, TfClientId id, DWORD) override {
    tm_ = tm; tm_->AddRef();
    id_ = id;
    ITfKeystrokeMgr *km;
    if (SUCCEEDED(tm_->QueryInterface(IID_ITfKeystrokeMgr, (void **)&km))) {
      km->AdviseKeyEventSink(id_, (ITfKeyEventSink *)this, TRUE);
      km->Release();
    }
    bool ok = kx::Start();
    ITfSource *source = nullptr;
    if (SUCCEEDED(tm_->QueryInterface(IID_ITfSource, (void **)&source))) {
      source->AdviseSink(IID_ITfThreadMgrEventSink, (ITfThreadMgrEventSink *)this, &threadCookie_);
      source->Release();
    }
    RefreshFocus();
    Trace(std::string("activate started=") + (ok ? "1" : "0"));
    // Language bar button (中/英). The manager advises its ITfLangBarItemSink during AddItem, so the
    // item must already be alive: Init() is called on our own reference.
    ITfLangBarItemMgr *lb = nullptr;
    HRESULT lbh = tm_->QueryInterface(IID_ITfLangBarItemMgr, (void **)&lb);
    Trace("lb mgr hr=" + std::to_string((long)lbh));
    if (SUCCEEDED(lbh)) {
      lb_ = new LangBar(CLSID_KX, [this] { return sess_ && kx::AsciiMode(sess_); },
                        [this] { ClickLangBar(); }, [](const std::string &s) { Trace(s); });
      if (FAILED(lb_->Init(lb))) { lb_->Release(); lb_ = nullptr; Trace("langbar add failed"); }
      lb->Release();
    }
    if (sess_) { lbAscii_ = !kx::AsciiMode(sess_); SyncMode(); }  // initial 中/英 for the system indicator
    return S_OK;
  }
  STDMETHODIMP Deactivate() override {
    Trace("deactivate");
    Blur();
    TrackContext(nullptr);
    ITfSource *source = nullptr;
    if (tm_ && threadCookie_ != TF_INVALID_COOKIE &&
        SUCCEEDED(tm_->QueryInterface(IID_ITfSource, (void **)&source))) {
      source->UnadviseSink(threadCookie_);
      source->Release();
    }
    threadCookie_ = TF_INVALID_COOKIE;
    if (lb_) {
      ITfLangBarItemMgr *lb;
      if (tm_ && SUCCEEDED(tm_->QueryInterface(IID_ITfLangBarItemMgr, (void **)&lb))) {
        lb_->Uninit(lb);
        lb->Release();
      }
      lb_->Release();
      lb_ = nullptr;
    }
    ITfKeystrokeMgr *km;
    if (tm_ && SUCCEEDED(tm_->QueryInterface(IID_ITfKeystrokeMgr, (void **)&km))) {
      km->UnadviseKeyEventSink(id_);
      km->Release();
    }
    if (sess_) { kx_flush(sess_); kx_destroy(sess_); sess_ = 0; }
    cand_.Destroy();

    if (tm_) { tm_->Release(); tm_ = nullptr; }
    return S_OK;
  }

  // ITfKeyEventSink. Rime is stateful, so the key is processed once in OnTest* and the
  // result reused by the following On* call for the same key.
  STDMETHODIMP OnSetFocus(BOOL fg) override {
    if (fg) { kx::ReloadIfChanged(); RefreshFocus(); }
    else { Blur(); TrackContext(nullptr); }
    return S_OK;
  }
  STDMETHODIMP OnTestKeyDown(ITfContext *c, WPARAM w, LPARAM l, BOOL *eaten) override {
    EnsureContext(c);
    *eaten = Process(w, l, false);
    Tail(c, *eaten != FALSE, w, false);
    // Paste: claim it here so OnKeyDown runs (sync edit session commits the held text), then OnKeyDown passes it to the app.
    if (paste_) *eaten = TRUE;
    return S_OK;
  }
  STDMETHODIMP OnTestKeyUp(ITfContext *c, WPARAM w, LPARAM l, BOOL *eaten) override {
    EnsureContext(c);
    *eaten = Process(w, l, true);
    Tail(c, *eaten != FALSE, w, true);
    return S_OK;
  }
  STDMETHODIMP OnKeyDown(ITfContext *c, WPARAM w, LPARAM l, BOOL *eaten) override { *eaten = Handle(c, w, l, false); return S_OK; }
  STDMETHODIMP OnKeyUp(ITfContext *c, WPARAM w, LPARAM l, BOOL *eaten) override { *eaten = Handle(c, w, l, true); return S_OK; }
  // No preserved keys are claimed (see the note at ChordBit); the interface still needs this.
  STDMETHODIMP OnPreservedKey(ITfContext *, REFGUID, BOOL *eaten) override {
    *eaten = FALSE;
    return S_OK;
  }

  STDMETHODIMP OnCompositionTerminated(TfEditCookie ec, ITfComposition *composition) override {
    // Late notifications for a detached/ended composition must not clear the new field's Rime state.
    if (comp_ && Same(composition, comp_)) Blur(true, ec);
    return S_OK;
  }

  // ITfThreadMgrEventSink: document changes alone are insufficient (WinForms can reuse a context).
  STDMETHODIMP OnInitDocumentMgr(ITfDocumentMgr *) override { return S_OK; }
  STDMETHODIMP OnUninitDocumentMgr(ITfDocumentMgr *doc) override {
    ITfDocumentMgr *owner = nullptr;
    if (focus_ && SUCCEEDED(focus_->GetDocumentMgr(&owner)) && owner) {
      if (Same(doc, owner)) { Blur(); TrackContext(nullptr); }
      owner->Release();
    }
    return S_OK;
  }
  STDMETHODIMP OnSetFocus(ITfDocumentMgr *doc, ITfDocumentMgr *) override {
    ITfContext *c = nullptr;
    if (doc && FAILED(doc->GetTop(&c))) c = nullptr;
    EnsureContext(c);
    if (c) c->Release();
    return S_OK;
  }
  STDMETHODIMP OnPushContext(ITfContext *) override { RefreshFocus(); return S_OK; }
  STDMETHODIMP OnPopContext(ITfContext *c) override {
    if (Same(c, focus_)) { Blur(); TrackContext(nullptr); }
    RefreshFocus();
    return S_OK;
  }

  STDMETHODIMP OnLayoutChange(ITfContext *c, TfLayoutCode lcode, ITfContextView *) override {
    if (lcode != TF_LC_CHANGE || writing_ || !cands_ || !Same(c, focus_)) return S_OK;
    const auto generation = generation_;
    AddRef(); auto lifetime = Adopt(static_cast<ITfTextInputProcessorEx *>(this));
    c->AddRef(); auto ctxRef = Adopt(c);
    auto *es = new EditSession([this, lifetime, ctxRef, generation](TfEditCookie ec) {
      if (generation != generation_ || !Same(ctxRef.get(), focus_) || !cands_) return;
      gotAt_ = false;
      POINT p = {0, 0};
      int lh = 0;
      if (comp_ && Same(ctxRef.get(), owner_)) {
        ITfRange *r = nullptr;
        if (SUCCEEDED(comp_->GetRange(&r)) && r) {
          Below(ec, ctxRef.get(), r, &p, &lh);
          r->Release();
        }
      } else {
        TF_SELECTION sel = {};
        ULONG n = 0;
        if (SUCCEEDED(ctxRef->GetSelection(ec, TF_DEFAULT_SELECTION, 1, &sel, &n)) && n == 1 && sel.range) {
          Below(ec, ctxRef.get(), sel.range, &p, &lh);
          sel.range->Release();
        }
      }
      if (gotAt_ && generation == generation_ && Same(ctxRef.get(), focus_) && cands_) {
        const int dx = abs(p.x - anchoredAt_.x);
        const int dy = abs(p.y - anchoredAt_.y);
        const int tolY = MulDiv(8, cand_.Dpi(), 96);
        const int tolX = MulDiv(64, cand_.Dpi(), 96);
        if (!tsfAnchored_ || dy > tolY || dx > tolX) {
          tsfAnchored_ = true;
          anchoredAt_ = p;
          if (comp_) { compAnchored_ = true; compAnchor_ = p; compLineH_ = lh; }
          cand_.Reposition(p, lh);
        }
      }
    });
    HRESULT hr = E_FAIL;
    ctxRef->RequestEditSession(id_, es, TF_ES_ASYNC | TF_ES_READ, &hr);
    es->Release();
    return S_OK;
  }

  STDMETHODIMP OnEndEdit(ITfContext *c, TfEditCookie ec, ITfEditRecord *record) override {
    if (writing_ || !Same(c, focus_)) return S_OK;
    if (ignoreOwnEndEdit_) { ignoreOwnEndEdit_ = false; return S_OK; }
    const auto generation = generation_;
    // Every edit OnEndEdit triggers must be async (the app still holds the lock; MS docs for
    // ITfTextEditSink::OnEndEdit). That includes the blur a view/HWND change makes EnsureContext do.
    EnsureContext(c, true);
    if (generation != generation_ || !Same(c, focus_)) return S_OK;
    BOOL changed = FALSE;
    if (!comp_ || !Same(c, owner_)) return S_OK;
    comp_->AddRef();
    auto composition = Adopt(comp_);
    if (FAILED(record->GetSelectionStatus(&changed)) || !changed || generation != generation_) return S_OK;
    TF_SELECTION sel = {};
    ULONG count = 0;
    ITfRange *range = nullptr;
    if (SUCCEEDED(c->GetSelection(ec, TF_DEFAULT_SELECTION, 1, &sel, &count)) && count == 1 && sel.range) {
      LONG start = 0, end = 0;
      if (generation == generation_ && Same(composition.get(), comp_) &&
          SUCCEEDED(composition->GetRange(&range)) && range) {
        bool outside = FAILED(range->CompareStart(ec, sel.range, TF_ANCHOR_START, &start)) ||
                       FAILED(range->CompareEnd(ec, sel.range, TF_ANCHOR_END, &end)) || start > 0 || end < 0;
        range->Release();
        // OnEndEdit runs while the app still holds the document lock: a TF_ES_SYNC request is
        // refused here (TF_E_LOCKED/TF_E_SYNCHRONOUS) and the preedit would stay behind.
        if (outside && generation == generation_ && Same(composition.get(), comp_)) Blur(false, 0, true);
      }
      sel.range->Release();
    }
    return S_OK;
  }

 private:
  // Compare canonical COM identities, not interface addresses.
  static bool Same(IUnknown *a, IUnknown *b) {
    if (!a || !b) return a == b;
    IUnknown *x = nullptr, *y = nullptr;
    a->QueryInterface(IID_IUnknown, (void **)&x);
    b->QueryInterface(IID_IUnknown, (void **)&y);
    bool same = x && x == y;
    if (x) x->Release();
    if (y) y->Release();
    return same;
  }
  template<class T> static std::shared_ptr<T> Adopt(T *p) {
    return std::shared_ptr<T>(p, [](T *v) { if (v) v->Release(); });
  }

  void ResetInput() {
    ++generation_;
    pending_ = pendUp_ = pendEaten_ = paste_ = switch_ = hint_ = cands_ = newline_ = newlineExt_ = endFailed_ = commitWritten_ = commitFailed_ = noUpdate_ = ignoreOwnEndEdit_ = hasLast_ = gotAt_ = tsfAnchored_ = compAnchored_ = false;
    pendW_ = 0;
    shownPre_.clear();
    shownPreCaret_ = -1;
    chord_ = KxChord();
    leftShift_.reset();
    last_ = POINT{-1, -1}; lastH_ = 0;
    anchoredAt_.x = anchoredAt_.y = 0;
    compAnchor_.x = compAnchor_.y = 0;
    compLineH_ = 24;
    cand_.Hide(true);
  }

  void Blur(bool terminated = false, TfEditCookie ec = 0, bool deferred = false) {
    // Detach BEFORE requesting a lock/ending a composition: TSF can reenter any sink here.
    auto composition = Adopt(comp_);
    auto context = Adopt(owner_);
    comp_ = nullptr; owner_ = nullptr;
    const std::wstring shown = shownPre_;
    shownPre_.clear();
    std::wstring commit;
    if (sess_) {
      if (leftShift_.cancel()) kx_key(sess_, 0xffe1, kRelease);  // owed Shift_L, not a tap
      kx_key(sess_, 0xffe0, 0);  // existing F35 blur policy, not a new candidate/space policy
      char *raw = kx_take_commit(sess_);
      commit = raw ? kx::Wide(raw) : L"";
      free(raw);
      kx_clear(sess_);
      kx_flush(sess_);
    }
    const auto generation = generation_ + 1;
    ResetInput();
    if (generation != generation_ || !composition || !context) return;
    // Synchronous by default: a delayed range can follow a reused context into another field.
    // Only the in-field caret move (OnEndEdit, lock still held) defers; that write is bound to
    // this blur's generation and its own composition object, so any later focus/context change
    // (EnsureContext -> Blur -> ResetInput) cancels it instead of writing into the wrong field.
    // If the write lock fails, leave the existing document preedit untouched. The host owns
    // its eventual termination; the F35 conversion is not guaranteed in that case.
    AddRef(); auto lifetime = Adopt(static_cast<ITfTextInputProcessorEx *>(this));
    auto finish = [this, lifetime, composition, context, commit, terminated, generation, deferred](TfEditCookie cookie) {
      if (generation != generation_) return;
      if (deferred && (comp_ && Same(composition.get(), comp_))) return;  // re-adopted: not ours to end
      ITfRange *range = nullptr;
      if (!commit.empty() && SUCCEEDED(composition->GetRange(&range)) && range) {
        if (generation == generation_)
          range->SetText(cookie, 0, commit.c_str(), (LONG)commit.size());
        range->Release();
      }
      if (!terminated && generation == generation_) composition->EndComposition(cookie);
    };
    // The app ended the composition itself (Chromium/Electron finalizes the preedit on blur and
    // keeps it). When the blur result is exactly that preedit, the document already holds it:
    // writing it again from the termination callback lands in the newly focused field because
    // Chromium uses one text store per window.
    if (terminated && commit == shown) { Trace("blur terminated: app kept preedit, no write"); return; }
    if (terminated) { Trace("blur terminated: write commit"); finish(ec); return; }
    auto *edit = new EditSession(finish);
    HRESULT result = E_FAIL;
    HRESULT request = context->RequestEditSession(id_, edit, (deferred ? TF_ES_ASYNC : TF_ES_SYNC) | TF_ES_READWRITE, &result);
    Trace("blur owner request=" + std::to_string((long)request) + " result=" + std::to_string((long)result));
    edit->Release();
  }

  void TrackContext(ITfContext *c) {
    if (Same(c, focus_)) return;
    // Detach the members before UnadviseSink: TSF may reenter a sink there, and a nested
    // TrackContext must not see (and release) the context this call is about to drop.
    ITfContext *old = focus_;
    const DWORD oldCookie = editCookie_;
    const DWORD oldLayoutCookie = layoutCookie_;
    focus_ = nullptr; editCookie_ = TF_INVALID_COOKIE; layoutCookie_ = TF_INVALID_COOKIE;
    if (old) {
      ITfSource *source = nullptr;
      if (SUCCEEDED(old->QueryInterface(IID_ITfSource, (void **)&source))) {
        if (oldCookie != TF_INVALID_COOKIE) source->UnadviseSink(oldCookie);
        if (oldLayoutCookie != TF_INVALID_COOKIE) source->UnadviseSink(oldLayoutCookie);
        source->Release();
      }
      old->Release();
    }
    if (focus_) return;  // a reentrant transition already installed the newer context
    focus_ = c;
    if (view_) { view_->Release(); view_ = nullptr; }
    focusHwnd_ = nullptr; viewHwnd_ = nullptr;
    if (focus_) {
      focus_->AddRef();
      ITfSource *source = nullptr;
      if (SUCCEEDED(focus_->QueryInterface(IID_ITfSource, (void **)&source))) {
        source->AdviseSink(IID_ITfTextEditSink, (ITfTextEditSink *)this, &editCookie_);
        source->AdviseSink(IID_ITfTextLayoutSink, (ITfTextLayoutSink *)this, &layoutCookie_);
        source->Release();
      }
    }
  }

  void EnsureContext(ITfContext *c, bool fromEndEdit = false) {
    const auto generation = generation_;
    ITfContextView *view = nullptr;
    HWND hwnd = GetFocus(), viewHwnd = nullptr;
    if (c && SUCCEEDED(c->GetActiveView(&view)) && view) view->GetWnd(&viewHwnd);
    if (generation_ != generation) { if (view) view->Release(); return; }
    bool changed = !Same(c, focus_) || (focusHwnd_ && hwnd && focusHwnd_ != hwnd) ||
                   (viewHwnd_ && viewHwnd && viewHwnd_ != viewHwnd) ||
                   (view_ && view && !Same(view_, view));
    Trace("ensure ctx=" + std::to_string((uintptr_t)c) + " focus=" + std::to_string((uintptr_t)focus_) + " hwnd=" + std::to_string((uintptr_t)hwnd) + " prev=" + std::to_string((uintptr_t)focusHwnd_) + " changed=" + std::to_string(changed));
    if (changed) Blur(false, 0, fromEndEdit);
    // Blur resets once; any further reset means a nested focus transition won.
    const auto expected = generation + (changed ? 1 : 0);
    if (generation_ != expected) { if (view) view->Release(); return; }
    TrackContext(c);
    if (generation_ != expected) { if (view) view->Release(); return; }
    if (view_) view_->Release();
    view_ = view;
    focusHwnd_ = hwnd; viewHwnd_ = viewHwnd;
  }

  void RefreshFocus() {
    ITfDocumentMgr *doc = nullptr;
    ITfContext *c = nullptr;
    if (tm_ && SUCCEEDED(tm_->GetFocus(&doc)) && doc) {
      if (FAILED(doc->GetTop(&c))) c = nullptr;
      doc->Release();
    }
    EnsureContext(c);
    if (c) c->Release();
  }
  bool Session() {
    if (!kx::Started()) return false;
    if (!sess_ || !kx_alive(sess_)) sess_ = kx_session("kinfx_quick");
    return sess_ != 0;
  }

  // A switch the sink ate in its own test path gets no OnKeyDown/OnKeyUp (TSF stops after the
  // eaten test), so the commit and the hint have to happen right there: an open preedit would
  // otherwise be cancelled by the app and the typed text lost.
  void Tail(ITfContext *c, bool eaten, WPARAM w, bool up) {
    if (switch_) {
      switch_ = false;
      Update(c);
      if (hint_) { hint_ = false; ShowHint(); }
      return;
    }
    if (!eaten && cands_ && !comp_ && sess_) {
      if (!up && w == VK_TAB) kx_clear(sess_);
      char *raw = kx_context(sess_);
      std::string ctx = raw ? raw : "";
      free(raw);
      int sep = 0;
      for (char ch : ctx) if (ch == '\x1f') ++sep;
      if (sep < 6) {
        cands_ = false;
        tsfAnchored_ = false;
        cand_.Hide();
      }
    }
  }

  bool Process(WPARAM w, LPARAM l, bool up) {
    // The remembered result belongs to the On* call that follows its OnTest* — and an eaten switch
    // gets none (TSF stops after the test), so a pending Ctrl+Space must not answer the next one.
    if (pending_) {
      bool same = pendW_ == w && pendUp_ == up;
      pending_ = false;
      if (same) return pendEaten_;
    }
    newline_ = false;  // only the key that set it (test + real call of one Return) may use it
    noUpdate_ = false;
    ignoreOwnEndEdit_ = false;
    int sym = KeySym(w, l), mask = Mask();
    if (cands_ && !up) sym = NormalizeMenuDigitSym(w, l, sym, mask);
    const bool leftShift = IsLeftShift(w, l);
    // Unmapped keys (F1–F12, Win, PrintScreen: KeySym()==0) and other modifiers disarm a
    // pending Left Shift tap without sending 0xffe1. Idle Tab is not a shifted key either;
    // the one-line return below must stay so the host still gets focus navigation.
    if (!up && !leftShift && (sym == 0 || sym >= 0xffe1)) leftShift_.consumeKey(false);
    if (!up && !leftShift && sym == 0xff09 && !comp_) leftShift_.consumeKey(false);
    // Tab is the shared "expand" key (Linux/macOS behave the same): with an open composition it
    // goes to Rime, where win_quick toggles the multi-column list and the text stays in preedit
    // in the same field. With nothing composing Rime does not eat it, so the host still gets its
    // own Tab/Shift+Tab focus navigation. Focus leaving the field commits through Blur as usual.
    if (sym == 0xff09 && !comp_ && !(mask & (kControl | kAlt))) return false;
    bool modKey = sym >= 0xffe1 && sym <= 0xffe2;
    // Shortcuts with Ctrl/Alt go to the app; Shift taps reach Rime (english_mix).
    // Ctrl+V while a preedit shows goes to Rime first (0.1.2): held top-outs commit, letters drop, app pastes.
    // No preedit (e.g. association list after a pick) keeps the app paste, so Lua never shells out for the clipboard.
    bool paste = comp_ && (sym == 'v' || sym == 'V') && (mask & (kControl | kAlt)) == kControl;
    paste_ = paste && !up;
    // Bare Ctrl+Shift: the chord is complete on the last modifier release. Nothing synthetic is
    // sent: Rime's key_binder is fed Control+space directly.
    bool chord = chord_.Event(ChordBit(w), up);
    if (chord) Trace("chord toggles ascii");
    // Ctrl+Space is the Chinese/English switch: key_binder owns it, the shell only passes the key.
    bool toggle = sym == 0x20 && (mask & kControl) && !(mask & kAlt);
    bool eaten = false;
    const bool bare = !(mask & (kControl | kAlt));
    if (leftShift) {
      // Arm on press. A clean release is the tap (0xffe1 down + up). A chord, or Shift that
      // was already used, never becomes a second tap. Do not fall through: the general path
      // would send 0xffe1 immediately, which is the misfire this tracker exists to stop.
      LeftShiftTracker::Step step = leftShift_.flags(!up, bare, chord);
      bool sentShift = false;
      if (step == LeftShiftTracker::Tap && Session()) {
        kx_key(sess_, 0xffe1, 0);
        eaten = kx_key(sess_, 0xffe1, kRelease) != 0;
        sentShift = true;
        Trace("left-shift tap");
      } else if (step == LeftShiftTracker::Release && Session()) {
        eaten = kx_key(sess_, 0xffe1, kRelease) != 0;
        sentShift = true;
        Trace("left-shift release");
      } else if (step == LeftShiftTracker::Arm) {
        eaten = true;
        Trace("left-shift armed");
      }
      if (!chord) {
        // Own the whole press, including auto-repeat and a disarmed release. The general
        // path must not send 0xffe1 again. A completing chord falls through to the toggle.
        if (!sentShift) { eaten = true; noUpdate_ = true; }
        pending_ = true; pendW_ = w; pendUp_ = up; pendEaten_ = eaten;
        return eaten;
      }
    }
    if (chord || (toggle && !up)) {
      if (!up) leftShift_.consumeKey(false);  // a chord is not a shifted key
      eaten = ToggleAscii();
      switch_ = true;  // committed and hinted in Tail: this key never reaches OnKeyDown
      pending_ = true; pendW_ = w; pendUp_ = up; pendEaten_ = eaten;
    } else if (sym == 0xffe2) {
      // Bare Right Shift is not a mode switch. Forwarding it arms ascii_composer's
      // shared shift timer and flips into English. Shift+key still arrives as the key.
      eaten = true;
      noUpdate_ = true;
      pending_ = true; pendW_ = w; pendUp_ = up; pendEaten_ = eaten;
    } else if (sym && (paste || !(mask & (kControl | kAlt))) && Session() && (!up || modKey)) {
      // A still-armed Left Shift must be pressed into Rime before this key, so the later
      // release is "used" and does not commit English. Unmapped keys never reach here.
      if (!up && !leftShift && leftShift_.consumeKey(bare)) kx_key(sess_, 0xffe1, 0);
      int m = modKey ? mask & ~kShift : mask;  // Rime gets the Shift key itself, not Shift as a modifier
      // 全形/半形 is held user-wide: another app's Shift+Space, or this app's new session (the
      // schema resets full_shape), must not flip it back. Apply before the key, publish after.
      if (kx::ApplyShape(sess_)) Trace("shape applied");
      eaten = kx_key(sess_, sym, m | (up ? kRelease : 0)) != 0;
      // A Return Rime lets through while a preedit is open (deferred "hello." / "hello-") is a
      // genuine newline (shared hello-dot-return): Rime committed the held text. Passed on with
      // our composition still open, the app spends it ending the composition (no CR LF). Letting
      // it through after a sync commit is not enough either: IMM32/CUAS hosts (WinForms) apply
      // the result after the key, so the newline lands before the text (VM fd02caa). Claim it;
      // FinishNewline re-sends one tagged Return once the commit is really in the document.
      newline_ = sym == 0xff0d && !up && !eaten && comp_ != nullptr && GetMessageExtraInfo() != kNewlineTag;
      if (newline_) { eaten = true; endFailed_ = commitWritten_ = commitFailed_ = false; }
      newlineExt_ = newline_ && ((l >> 24) & 1);
      // key_bindings: Shift+space toggles full_shape (the Ctrl chords never reach Rime here).
      if (kx::NoteShape(sess_, sym == 0x20 && (m & kShift) && !up)) Trace("shape held");
      Trace("key sym=" + std::to_string(sym) + " m=" + std::to_string(m) + (up ? " up" : "") + " eaten=" + (eaten ? "1" : "0"));
      pending_ = true; pendW_ = w; pendUp_ = up; pendEaten_ = eaten;
    } else if (!up && !leftShift) {
      leftShift_.consumeKey(false);  // not forwarded (shortcut, no session): disarm, no 0xffe1
    }
    return eaten;
  }

  // Rime owns ascii_mode. A live composition must be closed first: with one open,
  // ascii_composer keeps the key inline, so the first letters typed after the switch
  // were swallowed. Return commits the preedit (confirm; Space pages the Sucheng list),
  // Escape closes the association list a commit leaves open.
  bool ToggleAscii() {
    if (!Session()) return false;
    bool pre = comp_ != nullptr;
    if (pre) kx_key(sess_, 0xff0d, 0);
    else {
      // Hidden Lua hold (digit_tail / latin / tracking) has no TSF composition.
      // F35 commits it; skipping it left ascii_mode && IsComposing().
      char *hold = kx_property(sess_, "kinfx_mode_hold");
      bool hidden = hold && hold[0];
      if (hold) free(hold);
      if (hidden) kx_key(sess_, 0xffe0, 0);
    }
    // Preserve shared association/inline state: a synthetic Escape disables v8 held ASCII.
    bool eaten = kx_key(sess_, 0x20, kControl) != 0;
    hint_ = true;  // 中 / 英 for 400 ms: the user cannot see the mode anywhere else
    Trace(std::string("toggle ascii preedit=") + (pre ? "1" : "0") + " list=" + (cands_ ? "1" : "0") + " eaten=" + (eaten ? "1" : "0"));
    return eaten;
  }

  // Language bar click: same switch as Ctrl+Space, plus the hint (there is no key to trigger it).
  void ClickLangBar() {
    if (!Session()) return;
    ToggleAscii();
    hint_ = false;
    ShowHint();
    SyncMode();
  }

  // 中/英 in the language bar follows ascii_mode whatever changed it (Ctrl+Space, Ctrl+Shift,
  // Shift+Space inside Rime, or a click on the button). Only a real change notifies the manager.
  void SyncMode() {
    if (!sess_) return;
    bool a = kx::AsciiMode(sess_);
    if (a == lbAscii_) return;
    lbAscii_ = a;
    SetConversion(a);
    if (lb_) lb_->Refresh();
    Trace(std::string("langbar ") + (a ? "en" : "zh"));
  }

  // The system's own indicator (tray box, and the 中/英 badge next to the caret) reads the
  // conversion-mode compartment; with it unset Windows keeps the profile icon (the K tile).
  void SetConversion(bool ascii) {
    if (!tm_) return;
    ITfCompartmentMgr *cm = nullptr;
    ITfCompartment *c = nullptr;
    if (FAILED(tm_->QueryInterface(IID_ITfCompartmentMgr, (void **)&cm)) || !cm) return;
    if (SUCCEEDED(cm->GetCompartment(GUID_COMPARTMENT_KEYBOARD_INPUTMODE_CONVERSION, &c)) && c) {
      VARIANT v;
      VariantInit(&v);
      if (SUCCEEDED(c->GetValue(&v))) {
        LONG f = v.vt == VT_I4 ? v.lVal : 0;
        VariantClear(&v);
        v.vt = VT_I4;
        v.lVal = ascii ? (f & ~TF_CONVERSIONMODE_NATIVE) : (f | TF_CONVERSIONMODE_NATIVE);
        Trace("conversion " + std::to_string((long)v.lVal) + " hr=" + std::to_string((long)c->SetValue(id_, &v)));
        VariantClear(&v);
      }
      c->Release();
    }
    cm->Release();
  }

  // Screen point under the caret, for when TSF gave no text extent.
  bool CaretAt(POINT *out, int *lineH) {
    GUITHREADINFO gi = {sizeof gi};
    if (GetGUIThreadInfo(GetCurrentThreadId(), &gi) && gi.hwndCaret && gi.rcCaret.bottom > gi.rcCaret.top) {
      POINT pt = {gi.rcCaret.left, gi.rcCaret.bottom};
      if (ClientToScreen(gi.hwndCaret, &pt)) {
        *out = POINT{pt.x, pt.y + 2};
        *lineH = gi.rcCaret.bottom - gi.rcCaret.top;
        return true;
      }
    }
    POINT pt = {};
    HWND fw = GetFocus();
    if (fw && GetCaretPos(&pt) && (pt.x != 0 || pt.y != 0) && ClientToScreen(fw, &pt)) {
      *out = POINT{pt.x, pt.y + 24};
      *lineH = 24;
      return true;
    }
    if (fw) {
      RECT wr = {};
      if (GetWindowRect(fw, &wr) && wr.right > wr.left && wr.bottom > wr.top) {
        *out = POINT{wr.left + 16, wr.bottom - 48};
        *lineH = 24;
        return true;
      }
    }
    return false;
  }

  void ShowHint() {
    std::wstring s = kx::AsciiMode(sess_) ? L"英" : L"中";
    POINT at = {};
    int h = 24;
    if (hasLast_) { at = last_; h = lastH_ > 0 ? lastH_ : 24; }
    else if (!CaretAt(&at, &h)) {
      GetCursorPos(&at);
      at.y += 24;
    }
    cand_.Hint(s, at);
    Trace("hint [" + kx::Utf8(s) + "]");
  }

  // The claimed Return (see Process), after Handle's Update. Only a commit that is really in the
  // document (sync lock granted, the commit's SetText accepted, EndComposition succeeded, our
  // composition closed) gets the newline:
  // one Return is re-sent, tagged so it can never be claimed again, queued behind the app's own
  // handling of the commit. Otherwise (lock refused -> commit only queued async, or the end was
  // refused) the Return stays swallowed: text kept, that newline lost, never newline-before-text.
  // A failed SendInput is traced; the newline is then lost too (the text is not).
  bool FinishNewline() {
    if (!newline_) return false;
    newline_ = false;
    if (comp_ || endFailed_ || commitFailed_ || !commitWritten_) {
      Trace("newline: commit not confirmed, Return swallowed");
      return true;
    }
    // The user's Return is normally still down here. A re-sent key-down on a held key carries the
    // previous-state bit (lParam bit 30), and Chromium/Electron drop such a '\r' until the field has
    // seen a fresh Return (crbug.com/319100: accept_carriage_return_), so the first newline in every
    // field was lost (E40 host f19f39f). Release it first so the re-sent Return is a fresh press.
    INPUT in[3] = {};
    const DWORD ext = newlineExt_ ? KEYEVENTF_EXTENDEDKEY : 0;  // keypad Enter stays keypad Enter
    for (int i = 0; i < 3; i++) {
      in[i].type = INPUT_KEYBOARD; in[i].ki.wVk = VK_RETURN;
      in[i].ki.dwFlags = ext | (i != 1 ? KEYEVENTF_KEYUP : 0); in[i].ki.dwExtraInfo = (ULONG_PTR)kNewlineTag;
    }
    const UINT lead = (GetAsyncKeyState(VK_RETURN) & 0x8000) ? 1 : 0;  // release only a held Return
    const UINT want = 2 + lead;  // [up] down up
    const UINT sent = SendInput(want, &in[1 - lead], sizeof(INPUT));
    if (sent == want) Trace(lead ? "newline: committed, held Return released, re-sent" : "newline: committed, Return re-sent");
    else if (sent == want - 1) {
      // Only the key-down went in (the newline is delivered); never leave Return logically held.
      const UINT up = SendInput(1, &in[2], sizeof(INPUT));
      Trace(up == 1 ? "newline: re-sent, key-up retried" : "newline: re-sent, key-up lost");
    } else Trace("newline: SendInput failed, newline lost");
    return true;
  }

  bool Handle(ITfContext *c, WPARAM w, LPARAM l, bool up) {
    EnsureContext(c);
    bool eaten = Process(w, l, up);
    pending_ = false;
    const bool skipUpdate = noUpdate_;
    noUpdate_ = false;
    // Update the document even for keys Rime let through: e.g. Return after a pick
    // closes the association list (Rime state changed) and must still reach the app.
    if (!skipUpdate) Update(c);
    if (hint_) { hint_ = false; ShowHint(); }
    if (!up && FinishNewline()) return true;
    if (paste_ && !up) {
      // TSF already ate this Ctrl+V (OnTestKeyDown); the held text is written, composition closed,
      // so a re-sent V reaches the app as a plain paste (paste_ needs comp_, now null).
      paste_ = false;
      INPUT in[4] = {};
      int n = 0;
      bool ctrl = (GetAsyncKeyState(VK_CONTROL) & 0x8000) != 0;  // async: a fast Ctrl release is already queued ahead of us
      if (!ctrl) { in[n].type = INPUT_KEYBOARD; in[n++].ki.wVk = VK_CONTROL; }
      in[n].type = INPUT_KEYBOARD; in[n++].ki.wVk = 'V';
      in[n].type = INPUT_KEYBOARD; in[n].ki.wVk = 'V'; in[n++].ki.dwFlags = KEYEVENTF_KEYUP;
      if (!ctrl) { in[n].type = INPUT_KEYBOARD; in[n].ki.wVk = VK_CONTROL; in[n++].ki.dwFlags = KEYEVENTF_KEYUP; }
      SendInput(n, in, sizeof(INPUT));
      return true;
    }
    return eaten;
  }

  void Update(ITfContext *c) {
    if (!sess_ || !c || !Same(c, focus_)) return;
    const auto generation = generation_;
    SyncMode();
    if (generation != generation_) return;
    char *raw = kx_take_commit(sess_);
    std::wstring commit = raw ? kx::Wide(raw) : L"";
    free(raw);
    raw = kx_context(sess_);
    std::string ctx = raw ? raw : "";
    free(raw);
    // fields joined by 0x1f: preedit, cursor, page_size, page_no, is_last, highlighted, candidates (text 0x1e comment)
    std::vector<std::string> f;
    size_t p = 0;
    for (size_t q; (q = ctx.find('\x1f', p)) != std::string::npos; p = q + 1) f.push_back(ctx.substr(p, q - p));
    f.push_back(ctx.substr(p));
    std::wstring pre = f.empty() ? L"" : kx::Wide(f[0]);
    const LONG preCaret = f.size() > 1 ? kx::DisplayCaretUtf16(f[0], f[1]) : (LONG)pre.size();
    std::vector<CandItem> cands;
    for (size_t i = 6; i < f.size(); i++) {
      std::string t = f[i], cm;
      size_t s = t.find('\x1e');
      if (s != std::string::npos) { cm = t.substr(s + 1); t = t.substr(0, s); }
      cands.emplace_back(std::to_wstring((cands.size() + 1) % 10) + L".", kx::Wide(t), kx::Wide(cm));
    }
    if (!commit.empty()) Trace("commit [" + kx::Utf8(commit) + "]");
    if (!cands.empty()) Trace("view page=" + (f.size() > 2 ? f[2] : "") + " n=" + std::to_string(cands.size()) + " pre=[" + f[0] + "] raw=[" + Hex(f.size() > 6 ? f[6] : "") + "]");
    cands_ = !cands.empty();  // the association list a pick leaves open counts as candidates
    POINT at = {0, 0};
    int lineH = 0;
    gotAt_ = false;
    const bool needWrite = !commit.empty() || (pre.empty() ? (comp_ != nullptr) : (!comp_ || pre != shownPre_ || preCaret != shownPreCaret_));
    if (!needWrite) {
      if (cands.empty()) { cand_.Hide(); return; }
      if (!hasLast_ || comp_) {
        auto *rs = new EditSession([&](TfEditCookie ec) {
          if (generation != generation_ || !Same(c, focus_)) return;
          TF_SELECTION sel = {};
          ULONG n = 0;
          if (SUCCEEDED(c->GetSelection(ec, TF_DEFAULT_SELECTION, 1, &sel, &n)) && n == 1 && sel.range) {
            Below(ec, c, sel.range, &at, &lineH);
            sel.range->Release();
          }
        });
        HRESULT rhr = E_FAIL;
        c->RequestEditSession(id_, rs, TF_ES_SYNC | TF_ES_READ, &rhr);
        rs->Release();
        if (generation != generation_) return;
      }
    } else {
      auto *es = new EditSession([&](TfEditCookie ec) {
        if (generation != generation_ || !Same(c, focus_)) return;
        Write(ec, c, commit, pre, preCaret, &at, &lineH, generation);
      });
      HRESULT hr = E_FAIL;
      ++writing_;
      HRESULT request = c->RequestEditSession(id_, es, TF_ES_SYNC | TF_ES_READWRITE, &hr);
      --writing_;
      es->Release();
      if (generation != generation_) return;
      if (FAILED(request) || FAILED(hr)) {
        // The engine already gave up this commit (kx_take_commit). A refused sync lock — reachable from
        // a mouse pick, which is not a keystroke — must not drop it: queue the same write async, bound
        // to this generation and context so a later focus change cancels it instead of misplacing it.
        if (!commit.empty() || !pre.empty() || comp_) {
          AddRef(); auto lifetime = Adopt(static_cast<ITfTextInputProcessorEx *>(this));
          c->AddRef(); auto ctxRef = Adopt(c);
          auto *later = new EditSession([this, lifetime, ctxRef, commit, pre, preCaret, generation](TfEditCookie ec) {
            if (generation != generation_ || !Same(ctxRef.get(), focus_)) return;
            POINT p = {0, 0}; int lh = 0;
            gotAt_ = false;
            ++writing_;
            Write(ec, ctxRef.get(), commit, pre, preCaret, &p, &lh, generation);
            --writing_;
            if (commitWritten_ || comp_) ignoreOwnEndEdit_ = true;
            if (gotAt_ && generation == generation_ && Same(ctxRef.get(), focus_) && cands_) {
              const int dx = abs(p.x - anchoredAt_.x);
              const int dy = abs(p.y - anchoredAt_.y);
              const int tolY = MulDiv(8, cand_.Dpi(), 96);
              const int tolX = MulDiv(64, cand_.Dpi(), 96);
              if (!tsfAnchored_ || dy > tolY || dx > tolX) {
                tsfAnchored_ = true;
                anchoredAt_ = p;
                if (comp_) { compAnchored_ = true; compAnchor_ = p; compLineH_ = lh; }
                cand_.Reposition(p, lh);
              }
            }
          });
          HRESULT hr2 = E_FAIL;
          HRESULT r2 = c->RequestEditSession(id_, later, TF_ES_ASYNC | TF_ES_READWRITE, &hr2);
          later->Release();
          Trace("update sync refused request=" + std::to_string((long)request) + " hr=" + std::to_string((long)hr) +
                " async=" + std::to_string((long)r2));
        }
        if (cands.empty() || !hasLast_) {
          tsfAnchored_ = false;
          cand_.Hide(true);
          return;
        }
      }
    }
    if (cands.empty()) { tsfAnchored_ = false; compAnchored_ = false; cand_.Hide(); return; }
    bool fromTsf = gotAt_ || hasLast_;
    if (!gotAt_ && hasLast_) { at = last_; lineH = lastH_; gotAt_ = true; }  // TSF gave no extent: stay where the preedit was
    if (!gotAt_) gotAt_ = CaretAt(&at, &lineH);
    if (!gotAt_) { GetCursorPos(&at); at.y += 24; lineH = 24; }
    if (comp_ && compAnchored_) {
      // Pin the candidate panel to the opening anchor for the entire composition (v -> vd -> vdh)
      // so unstable mid-SetText extents never make the panel jump or creep horizontally.
      at = compAnchor_;
      lineH = compLineH_;
      gotAt_ = true;
      fromTsf = true;
    } else if (comp_ && !compAnchored_ && fromTsf) {
      compAnchored_ = true;
      compAnchor_ = at;
      compLineH_ = lineH;
    } else if (!comp_) {
      compAnchored_ = false;
    }
    tsfAnchored_ = fromTsf;
    anchoredAt_ = at;
    auto it = kx::Current().find("candidate_layout");
    c->AddRef(); auto context = Adopt(c);
    HWND hwnd = GetFocus();
    int pageSize = 9;
    if (f.size() > 2) { char *end = nullptr; long v = strtol(f[2].c_str(), &end, 10); if (end != f[2].c_str() && v > 0) pageSize = (int)v; }
    int pageNo = 0, highlighted = 0;
    bool isLast = true;
    if (f.size() > 3) { char *end = nullptr; long v = strtol(f[3].c_str(), &end, 10); if (end != f[3].c_str()) pageNo = (int)v; }
    if (f.size() > 4) isLast = f[4] != "0";
    if (f.size() > 5) { char *end = nullptr; long v = strtol(f[5].c_str(), &end, 10); if (end != f[5].c_str()) highlighted = (int)v; }
    cand_.Show(cands, at, lineH, it == kx::Current().end() || it->second != "horizontal", pageSize,
               [this, context, generation, hwnd, ctx](int item) { PickCandidate(context.get(), generation, hwnd, ctx, item); },
               pageNo, isLast, highlighted,
               [this, context, generation, hwnd, ctx](bool down) { PageCandidates(context.get(), generation, hwnd, ctx, down); });
  }

  static bool FocusMatches(HWND cur, HWND want) {
    if (!want || cur == want || !cur) return true;
    return GetAncestor(cur, GA_ROOT) == GetAncestor(want, GA_ROOT);
  }
  void PickCandidate(ITfContext *c, unsigned long long generation, HWND hwnd, const std::string &menu, int item) {
    AddRef(); auto lifetime = Adopt(this);
    if (!sess_ || item < 0 || item >= 9 || generation != generation_ || !FocusMatches(GetFocus(), hwnd) || !Same(c, focus_)) return;
    EnsureContext(c);
    if (generation != generation_ || !FocusMatches(GetFocus(), hwnd) || !Same(c, focus_)) return;
    char *raw = kx_context(sess_); std::string current = raw ? raw : ""; free(raw);
    if (menu != current) return;  // page, highlight and preedit must still be the displayed snapshot
    pending_ = false; chord_ = KxChord();
    leftShift_.disarmTap();
    kx_select_candidate_on_current_page(sess_, item);  // explicit mouse selection, not Shift+9 punctuation policy
    Update(c);
  }

  // Footer ◀ / ▶ and the wheel: same Page_Up / Page_Down the keyboard already sends.
  void PageCandidates(ITfContext *c, unsigned long long generation, HWND hwnd, const std::string &menu, bool down) {
    AddRef(); auto lifetime = Adopt(this);
    if (!sess_ || generation != generation_ || !FocusMatches(GetFocus(), hwnd) || !Same(c, focus_)) return;
    EnsureContext(c);
    if (generation != generation_ || !FocusMatches(GetFocus(), hwnd) || !Same(c, focus_)) return;
    char *raw = kx_context(sess_); std::string current = raw ? raw : ""; free(raw);
    if (menu != current) return;
    pending_ = false; chord_ = KxChord();
    leftShift_.disarmTap();
    kx_key(sess_, down ? 0xff56 : 0xff55, 0);
    Update(c);
  }

  // Commit text and/or preedit through one TSF composition.
  void Write(TfEditCookie ec, ITfContext *c, const std::wstring &commit, const std::wstring &pre, LONG preCaret, POINT *at, int *lineH,
             unsigned long long generation) {
    if (generation != generation_ || !Same(c, focus_) || (comp_ && !Same(c, owner_))) return;
    if (!commit.empty()) {
      if (!comp_) Begin(ec, c);
      if (generation != generation_ || !Same(c, owner_)) return;
      if (!comp_) commitFailed_ = true;
      if (comp_) {
        comp_->AddRef();
        auto composition = Adopt(comp_);
        ITfRange *r = nullptr;
        if (SUCCEEDED(composition->GetRange(&r)) && r) {
          // Only a commit the document really accepted may release a claimed Return (FinishNewline).
          if (SUCCEEDED(r->SetText(ec, 0, commit.c_str(), (LONG)commit.size()))) commitWritten_ = true;
          else commitFailed_ = true;
          if (generation != generation_ || !Same(composition.get(), comp_)) { r->Release(); return; }
          r->Collapse(ec, TF_ANCHOR_END);
          SetSel(ec, c, r);
          r->Release();
        } else {
          commitFailed_ = true;
        }
        if (generation != generation_ || !Same(composition.get(), comp_)) return;
        End(ec);
      }
    }
    if (generation != generation_ || !Same(c, focus_)) return;
    if (pre.empty()) {
      if (comp_) {
        comp_->AddRef();
        auto composition = Adopt(comp_);
        ITfRange *r = nullptr;
        if (SUCCEEDED(composition->GetRange(&r)) && r) { r->SetText(ec, 0, L"", 0); r->Release(); }
        if (generation != generation_ || !Same(composition.get(), comp_)) return;
        End(ec);
      }
      TF_SELECTION sel = {};
      ULONG n = 0;
      if (SUCCEEDED(c->GetSelection(ec, TF_DEFAULT_SELECTION, 1, &sel, &n)) && n == 1 && sel.range) {
        Below(ec, c, sel.range, at, lineH);
        sel.range->Release();
      }
      return;
    }
    if (generation != generation_ || !Same(c, focus_)) return;
    if (!comp_) {
      Begin(ec, c);
      if (comp_ && generation == generation_ && Same(c, owner_)) {
        ITfRange *prePos = nullptr;
        if (SUCCEEDED(comp_->GetRange(&prePos)) && prePos) {
          Below(ec, c, prePos, at, lineH);
          prePos->Release();
        }
      }
    }
    if (!comp_ || generation != generation_ || !Same(c, owner_)) return;
    comp_->AddRef();
    auto composition = Adopt(comp_);
    ITfRange *r = nullptr;
    if (FAILED(composition->GetRange(&r)) || !r) return;
    const HRESULT set = r->SetText(ec, 0, pre.c_str(), (LONG)pre.size());
    if (generation != generation_ || !Same(composition.get(), comp_)) { r->Release(); return; }
    // Only a preedit the document really holds, for the composition still ours, may suppress a blur write.
    if (SUCCEEDED(set)) shownPre_ = pre;
    ITfRange *caret = nullptr;
    if (SUCCEEDED(r->Clone(&caret)) && caret) {
      LONG shifted = 0;
      if (SUCCEEDED(caret->Collapse(ec, TF_ANCHOR_START)) &&
          SUCCEEDED(caret->ShiftEnd(ec, preCaret, &shifted, nullptr)) && shifted == preCaret &&
          generation == generation_ && Same(c, owner_)) {
        caret->Collapse(ec, TF_ANCHOR_END); SetSel(ec, c, caret);
        if (SUCCEEDED(set)) shownPreCaret_ = preCaret;
        if (generation == generation_ && Same(c, focus_)) Below(ec, c, caret, at, lineH);
      }
      caret->Release();
    }
    r->Release();
  }

  // Screen point just below a text range, from the app's TSF view.
  void Below(TfEditCookie ec, ITfContext *c, ITfRange *r, POINT *at, int *lineH) {
    const auto generation = generation_;
    ITfContextView *v = nullptr;
    if (FAILED(c->GetActiveView(&v)) || !v) return;
    // Full preedit bounds can start far left of the caret in a scrolled input.
    // Query a collapsed clone, leaving the live composition range unchanged.
    ITfRange *caret = nullptr;
    if (generation == generation_ && Same(c, focus_) && SUCCEEDED(r->Clone(&caret)) && caret) {
      RECT rc;
      BOOL clipped;
      if (SUCCEEDED(caret->Collapse(ec, TF_ANCHOR_END)) && generation == generation_ &&
          Same(c, focus_) && SUCCEEDED(v->GetTextExt(ec, caret, &rc, &clipped)) &&
          (rc.left || rc.top || rc.right || rc.bottom) && (rc.bottom > rc.top || rc.bottom != 0) &&
          generation == generation_ && Same(c, focus_)) {
        at->x = rc.left; at->y = rc.bottom + 2;
        const int lh = rc.bottom - rc.top;
        *lineH = lh > 0 ? lh : (hasLast_ && lastH_ > 0 ? lastH_ : 24);
        // Native EDIT can return a successful but left-wrapped TSF extent after horizontal scroll.
        // Never substitute a browser/system caret or a caret belonging to another context/view.
        HWND fw = GetFocus(), viewWindow = nullptr;
        GUITHREADINFO gi = {sizeof gi};
        wchar_t cls[128] = {};
        if (fw && SUCCEEDED(v->GetWnd(&viewWindow)) &&
            GetGUIThreadInfo(GetCurrentThreadId(), &gi) && GetClassNameW(fw, cls, 128)) {
          RECT client = {};
          POINT cp = {gi.rcCaret.left, gi.rcCaret.bottom};
          const bool editHost = _wcsicmp(cls, L"Edit") == 0 || wcsncmp(cls, L"WindowsForms10.EDIT.", 20) == 0;
          const bool valid = GetClientRect(fw, &client) && gi.rcCaret.bottom > gi.rcCaret.top &&
              gi.rcCaret.left >= client.left && gi.rcCaret.right <= client.right &&
              gi.rcCaret.top >= client.top && gi.rcCaret.bottom <= client.bottom && ClientToScreen(fw, &cp);
          if (kx::PreferEditCaret(editHost, gi.hwndFocus == fw, gi.hwndCaret == fw, viewWindow == fw,
                                  valid, rc.left, cp.x, 48) && generation == generation_ && Same(c, focus_)) {
            at->x = cp.x; at->y = cp.y + 2;
            *lineH = gi.rcCaret.bottom - gi.rcCaret.top;
          }
        }
        if (generation != generation_ || !Same(c, focus_)) { caret->Release(); v->Release(); return; }
        last_ = *at; lastH_ = *lineH;
        hasLast_ = true; gotAt_ = true;
      }
      caret->Release();
    }
    v->Release();
  }

  void Begin(TfEditCookie ec, ITfContext *c) {
    const auto generation = generation_;
    ITfInsertAtSelection *ins = nullptr;
    ITfContextComposition *cc = nullptr;
    if (FAILED(c->QueryInterface(IID_ITfInsertAtSelection, (void **)&ins))) return;
    ITfRange *r = nullptr;
    if (SUCCEEDED(ins->InsertTextAtSelection(ec, TF_IAS_QUERYONLY, nullptr, 0, &r)) && r &&
        SUCCEEDED(c->QueryInterface(IID_ITfContextComposition, (void **)&cc))) {
      ITfComposition *composition = nullptr;
      cc->StartComposition(ec, r, (ITfCompositionSink *)this, &composition);
      if (composition) {
        if (generation == generation_ && Same(c, focus_) && !comp_) {
          comp_ = composition;
          owner_ = c; owner_->AddRef();
        } else {
          // A focus callback reentered StartComposition. Never publish that stale range.
          composition->EndComposition(ec);
          composition->Release();
        }
      }
      cc->Release();
    }
    if (r) r->Release();
    ins->Release();
  }

  void End(TfEditCookie ec) {
    auto composition = Adopt(comp_);
    auto context = Adopt(owner_);
    comp_ = nullptr; owner_ = nullptr;
    shownPre_.clear();
    shownPreCaret_ = -1;
    compAnchored_ = false;
    if (composition && FAILED(composition->EndComposition(ec))) endFailed_ = true;
  }

  static void SetSel(TfEditCookie ec, ITfContext *c, ITfRange *r) {
    TF_SELECTION s = {};
    s.range = r;
    s.style.ase = TF_AE_NONE;
    s.style.fInterimChar = FALSE;
    c->SetSelection(ec, 1, &s);
  }

  ULONG ref_ = 1;
  ITfThreadMgr *tm_ = nullptr;
  TfClientId id_ = 0;
  uintptr_t sess_ = 0;
  ITfComposition *comp_ = nullptr;
  ITfContext *owner_ = nullptr;  // the ONLY context whose edit cookie can touch comp_'s range
  std::wstring shownPre_;  // preedit last written into comp_'s range
  LONG shownPreCaret_ = -1;
  ITfContext *focus_ = nullptr;
  ITfContextView *view_ = nullptr;
  HWND focusHwnd_ = nullptr, viewHwnd_ = nullptr;
  DWORD threadCookie_ = TF_INVALID_COOKIE, editCookie_ = TF_INVALID_COOKIE, layoutCookie_ = TF_INVALID_COOKIE;
  unsigned long long generation_ = 0;
  unsigned writing_ = 0;
  POINT last_ = {-1, -1};
  int lastH_ = 0;
  bool hasLast_ = false, gotAt_ = false;
  bool tsfAnchored_ = false;
  POINT anchoredAt_ = {0, 0};
  bool compAnchored_ = false;
  POINT compAnchor_ = {0, 0};
  int compLineH_ = 24;
  CandWin cand_;
  LangBar *lb_ = nullptr;
  bool lbAscii_ = false;  // mode the language bar is showing
  KxChord chord_;
  LeftShiftTracker leftShift_;
  bool hint_ = false;  // a mode switch is waiting to be shown after the next Update
  bool switch_ = false;  // a mode switch happened in the test path: Tail() commits it
  bool pending_ = false, pendUp_ = false, pendEaten_ = false, paste_ = false;
  bool noUpdate_ = false, ignoreOwnEndEdit_ = false;
  bool newline_ = false, newlineExt_ = false;  // claimed Return: FinishNewline re-sends it after the commit
  bool endFailed_ = false;  // the host refused EndComposition since the claim
  bool commitWritten_ = false, commitFailed_ = false;  // commit SetText accepted / refused since the claim
  static constexpr LPARAM kNewlineTag = 0x4B584E4C;  // 'KXNL' in dwExtraInfo: our own re-sent Return
  bool cands_ = false;  // candidates (incl. the association list) were showing on the last update
  WPARAM pendW_ = 0;
};

// ---------- COM plumbing ----------
class Factory : public IClassFactory {
 public:
  STDMETHODIMP QueryInterface(REFIID r, void **p) override {
    if (r == IID_IUnknown || r == IID_IClassFactory) { *p = this; return S_OK; }
    *p = nullptr;
    return E_NOINTERFACE;
  }
  STDMETHODIMP_(ULONG) AddRef() override { return 2; }
  STDMETHODIMP_(ULONG) Release() override { return 1; }
  STDMETHODIMP CreateInstance(IUnknown *outer, REFIID r, void **p) override {
    if (outer) return CLASS_E_NOAGGREGATION;
    Tip *t = new Tip();
    HRESULT hr = t->QueryInterface(r, p);
    t->Release();
    return hr;
  }
  STDMETHODIMP LockServer(BOOL lock) override { lock ? InterlockedIncrement(&g_refs) : InterlockedDecrement(&g_refs); return S_OK; }
};
static Factory g_factory;

BOOL WINAPI DllMain(HINSTANCE h, DWORD reason, LPVOID) {
  if (reason == DLL_PROCESS_ATTACH) { g_hinst = h; DisableThreadLibraryCalls(h); }
  return TRUE;
}

STDAPI DllGetClassObject(REFCLSID c, REFIID r, void **p) {
  if (c == CLSID_KX) return g_factory.QueryInterface(r, p);
  *p = nullptr;
  return CLASS_E_CLASSNOTAVAILABLE;
}

STDAPI DllCanUnloadNow() { return g_refs ? S_FALSE : S_OK; }

static std::wstring ClsidKey() {
  wchar_t g[64];
  StringFromGUID2(CLSID_KX, g, 64);
  return std::wstring(L"CLSID\\") + g;
}

STDAPI DllRegisterServer() {
  wchar_t path[MAX_PATH];
  GetModuleFileNameW(g_hinst, path, MAX_PATH);
  HKEY k;
  if (RegCreateKeyExW(HKEY_CLASSES_ROOT, (ClsidKey() + L"\\InprocServer32").c_str(), 0, nullptr, 0, KEY_WRITE, nullptr, &k, nullptr))
    return SELFREG_E_CLASS;
  RegSetValueExW(k, nullptr, 0, REG_SZ, (BYTE *)path, (DWORD)(wcslen(path) + 1) * 2);
  RegSetValueExW(k, L"ThreadingModel", 0, REG_SZ, (BYTE *)L"Apartment", 20);
  RegCloseKey(k);

  ITfInputProcessorProfileMgr *pm;
  if (FAILED(CoCreateInstance(CLSID_TF_InputProcessorProfiles, nullptr, CLSCTX_INPROC_SERVER, IID_ITfInputProcessorProfileMgr, (void **)&pm)))
    return E_FAIL;
  HRESULT hr = pm->RegisterProfile(CLSID_KX, LANG_KX, PROFILE_KX, NAME, (ULONG)wcslen(NAME), path, (ULONG)wcslen(path), 0, nullptr, 0, TRUE, 0);
  pm->Release();
  if (FAILED(hr)) return hr;

  ITfCategoryMgr *cm;
  if (FAILED(CoCreateInstance(CLSID_TF_CategoryMgr, nullptr, CLSCTX_INPROC_SERVER, IID_ITfCategoryMgr, (void **)&cm))) return E_FAIL;
  for (const GUID *cat : {&GUID_TFCAT_TIP_KEYBOARD, &GUID_TFCAT_TIPCAP_IMMERSIVESUPPORT, &GUID_TFCAT_TIPCAP_SYSTRAYSUPPORT,
                          &GUID_TFCAT_TIPCAP_SECUREMODE, &GUID_TFCAT_TIPCAP_COMLESS})
    cm->RegisterCategory(CLSID_KX, *cat, CLSID_KX);
  cm->Release();
  return S_OK;
}

STDAPI DllUnregisterServer() {
  kx::RestoreHotkeys();  // give Ctrl+Space / Ctrl+Shift / Alt+Shift back to Windows
  ITfInputProcessorProfileMgr *pm;
  if (SUCCEEDED(CoCreateInstance(CLSID_TF_InputProcessorProfiles, nullptr, CLSCTX_INPROC_SERVER, IID_ITfInputProcessorProfileMgr, (void **)&pm))) {
    pm->UnregisterProfile(CLSID_KX, LANG_KX, PROFILE_KX, 0);
    pm->Release();
  }
  ITfCategoryMgr *cm;
  if (SUCCEEDED(CoCreateInstance(CLSID_TF_CategoryMgr, nullptr, CLSCTX_INPROC_SERVER, IID_ITfCategoryMgr, (void **)&cm))) {
    for (const GUID *cat : {&GUID_TFCAT_TIP_KEYBOARD, &GUID_TFCAT_TIPCAP_IMMERSIVESUPPORT, &GUID_TFCAT_TIPCAP_SYSTRAYSUPPORT,
                            &GUID_TFCAT_TIPCAP_SECUREMODE, &GUID_TFCAT_TIPCAP_COMLESS})
      cm->UnregisterCategory(CLSID_KX, *cat, CLSID_KX);
    cm->Release();
  }
  RegDeleteTreeW(HKEY_CLASSES_ROOT, ClsidKey().c_str());
  return S_OK;
}
