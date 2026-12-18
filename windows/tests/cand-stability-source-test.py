"""Source-contract checks for Windows candidate window stability & understated dark UI."""
from pathlib import Path
import unittest

SRC = (Path(__file__).resolve().parents[1] / "tip" / "tip.cpp").read_text(encoding="utf-8")


class CandStabilitySourceTests(unittest.TestCase):
    def test_show_uses_at_most_one_setwindowpos(self):
        show = SRC.split("class CandWin {", 1)[1].split("  void Reposition(", 1)[0]
        self.assertEqual(show.count("SetWindowPos("), 1, "CandWin::Show must never teleport twice")
        self.assertIn("DpiForPoint(at)", show)

    def test_double_buffered_paint_and_no_erase(self):
        cand = SRC.split("class CandWin {", 1)[1].split("class EditSession", 1)[0]
        self.assertIn("if (m == WM_ERASEBKGND) return 1;", cand)
        self.assertIn("CreateCompatibleDC(dc)", cand)
        self.assertIn("CreateCompatibleBitmap(dc, cw, ch)", cand)
        self.assertIn("BitBlt(dc, 0, 0, cw, ch, self->memDC_, 0, 0, SRCCOPY);", cand)
        self.assertIn("RDW_INVALIDATE | RDW_UPDATENOW | RDW_NOERASE", cand)

    def test_win11_dwm_dark_rounded_styling(self):
        cand = SRC.split("class CandWin {", 1)[1].split("class EditSession", 1)[0]
        self.assertIn("DwmSetWindowAttribute", cand)
        self.assertIn("dwmSet(hwnd_, 33,", cand)
        self.assertIn("dwmSet(hwnd_, 34,", cand)
        self.assertNotIn("RGB(0xf3, 0xe2, 0xc8)", cand, "old bright cream bar must stay removed")
        self.assertIn("RGB(0x16, 0x18, 0x1d)", cand)

    def test_writing_guard_wraps_sync_request(self):
        update = SRC.split("  void Update(", 1)[1].split("  void PickCandidate(", 1)[0]
        sync_req = update.index("c->RequestEditSession(id_, es, TF_ES_SYNC | TF_ES_READWRITE, &hr);")
        inc = update.rindex("++writing_;", 0, sync_req)
        dec = update.index("--writing_;", sync_req)
        self.assertLess(inc, sync_req)
        self.assertGreater(dec, sync_req)

    def test_layout_sink_and_shift_noop_guard(self):
        self.assertIn("public ITfTextLayoutSink", SRC)
        self.assertIn("OnLayoutChange(", SRC)
        self.assertIn("IID_ITfTextLayoutSink", SRC)
        process = SRC.split("  bool Process(", 1)[1].split("  bool ToggleAscii(", 1)[0]
        handle = SRC.split("  bool Handle(", 1)[1].split("  void Update(", 1)[0]
        self.assertIn("noUpdate_ = true;", process)
        self.assertIn("if (!skipUpdate) Update(c);", handle)

    def test_layout_change_ignores_small_same_line_micro_shift(self):
        layout = SRC.split("  STDMETHODIMP OnLayoutChange(", 1)[1].split("  STDMETHODIMP OnEndEdit(", 1)[0]
        self.assertIn("tsfAnchored_", layout)
        self.assertIn("anchoredAt_", layout)
        self.assertIn("tolY", layout)
        self.assertIn("tolX", layout)
        self.assertIn("if (!tsfAnchored_ || dy > tolY || dx > tolX)", layout)


if __name__ == "__main__":
    unittest.main(verbosity=2)
