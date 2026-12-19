"""Source-contract checks for Windows candidate window stability & understated dark UI."""
from pathlib import Path
import unittest

SRC = (Path(__file__).resolve().parents[1] / "tip" / "tip.cpp").read_text(encoding="utf-8")


class CandStabilitySourceTests(unittest.TestCase):
    def test_show_uses_zero_setwindowpos_and_present_reveals_only(self):
        cand = SRC.split("class CandWin {", 1)[1].split("class EditSession", 1)[0]
        show = SRC.split("class CandWin {", 1)[1].split("  void Reposition(", 1)[0]
        self.assertEqual(show.count("SetWindowPos("), 0, "CandWin::Show must commit atomically via UpdateLayeredWindow")
        self.assertEqual(cand.count("SetWindowPos("), 1, "Only initial reveal may call SetWindowPos")
        self.assertIn("SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW", cand)
        self.assertIn("DpiForPoint(at)", show)

    def test_atomic_layered_dib_and_no_erase(self):
        cand = SRC.split("class CandWin {", 1)[1].split("class EditSession", 1)[0]
        self.assertIn("if (m == WM_ERASEBKGND) return 1;", cand)
        self.assertIn("WS_EX_LAYERED", cand)
        self.assertIn("CreateDIBSection(", cand)
        self.assertIn("UpdateLayeredWindow(", cand)
        self.assertIn("ULW_ALPHA", cand)
        self.assertIn("AC_SRC_ALPHA", cand)
        self.assertIn("GdiFlush();", cand)

    def test_dark_rounded_palette_and_compact_height(self):
        cand = SRC.split("class CandWin {", 1)[1].split("class EditSession", 1)[0]
        self.assertNotIn("RGB(0xf3, 0xe2, 0xc8)", cand, "old bright cream bar must stay removed")
        self.assertIn("RGB(0x16, 0x18, 0x1d)", cand)
        self.assertIn("FinalizeRoundedAlpha(", cand)
        self.assertIn("int nextPagerMin = pageSize > 1 ? S(156) : 0;", cand)
        self.assertIn("kFontPx = 19", cand)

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

    def test_composition_anchor_pins_v_to_vd(self):
        update = SRC.split("  void Update(", 1)[1].split("  void PickCandidate(", 1)[0]
        end = SRC.split("  void End(", 1)[1].split("  static void SetSel(", 1)[0]
        reset = SRC.split("  void ResetInput() {", 1)[1].split("}", 1)[0]
        layout = SRC.split("  STDMETHODIMP OnLayoutChange(", 1)[1].split("  STDMETHODIMP OnEndEdit(", 1)[0]
        self.assertIn("if (comp_ && compAnchored_)", update)
        self.assertIn("at = compAnchor_;", update)
        self.assertIn("compAnchored_ = false;", end)
        self.assertIn("compAnchored_ = false", reset)
        self.assertIn("compAnchor_ = p;", layout)


if __name__ == "__main__":
    unittest.main(verbosity=2)
