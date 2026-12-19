// Native contract for kx::PlaceCandidate (no GUI, no TSF).
#include "cand-place.h"
#include <cstdio>
#include <cstdlib>

static int fails = 0;
static void Check(const char *name, bool ok) {
  std::printf("%s %s\n", ok ? "PASS" : "FAIL", name);
  if (!ok) ++fails;
}
int main() {
  using namespace kx;
  const Rect area{0, 0, 1920, 1040};
  const Rect caret{100, 100, 400, 130};  // single-line edit, caret line 30 px tall
  int how = -1;

  // 1. Room below: below the caret, never overlapping it.
  Rect r = PlaceCandidate(caret, 120, 300, area, 2, false, &how);
  Check("below: sits under the caret", r.top >= caret.bottom && how == 0 && !Intersects(r, caret));
  Check("below: x follows caret", r.left == caret.left && r.right == caret.left + 120);

  // 2. No room below (caret at the bottom edge): goes above, still clear of the caret.
  const Rect lowCaret{100, 980, 400, 1010};
  r = PlaceCandidate(lowCaret, 120, 300, area, 2, false, &how);
  Check("bottom edge: above", how == 1 && r.bottom <= lowCaret.top && !Intersects(r, lowCaret));
  Check("bottom edge: inside work area", r.top >= area.top && r.bottom <= area.bottom);

  // 3. Neither side holds the full panel: it shrinks into the larger side, still inside the area.
  const Rect small{0, 0, 640, 300};
  const Rect mid{40, 120, 200, 150};
  r = PlaceCandidate(mid, 200, 280, small, 2, false, &how);
  Check("tiny area: shrinks below", how == 0 && r.Height() < 280);
  Check("tiny area: inside", r.left >= small.left && r.right <= small.right && r.top >= small.top && r.bottom <= small.bottom);
  Check("tiny area: does not cover caret line", !Intersects(r, mid));

  // 4. Never cover the caret line even when clamped.
  const Rect edge{0, 0, 300, 300};
  const Rect c2{260, 140, 300, 170};
  r = PlaceCandidate(c2, 180, 200, edge, 2, false, &how);
  Check("edge clamp: stays inside", r.left >= edge.left && r.right <= edge.right && r.top >= edge.top && r.bottom <= edge.bottom);
  Check("edge clamp: caret still visible", !Intersects(r, c2));

  // 5. Taller-than-area panel is shrunk into the area rather than spilling out.
  r = PlaceCandidate(caret, 120, 5000, area, 2, false, &how);
  Check("oversized: clamped to area height", r.Height() <= area.Height());


  // 6. A tall list prefers the space above the text line (keeps the next field clickable).
  const Rect lowerCaret{100, 500, 400, 530};
  r = PlaceCandidate(lowerCaret, 120, 300, area, 2, true, &how);
  Check("tall list: above when it fits", how == 1 && r.bottom <= lowerCaret.top && !Intersects(r, lowerCaret));
  // 7. Short lists keep the familiar below placement.
  r = PlaceCandidate(caret, 120, 30, area, 2, false, &how);
  Check("short list: below", how == 0 && r.top >= caret.bottom);
  // 8. Tall list with no room above and no room beside: falls back below, clear of the caret line.
  const Rect topCaret{100, 4, 400, 34};
  r = PlaceCandidate(topCaret, 1600, 300, area, 2, true, &how);
  Check("tall list, no room above or beside: below", how == 0 && r.top >= topCaret.bottom && !Intersects(r, topCaret));
  // 9. When no room above even with preferAbove, place below (never beside the caret blocking the typing line).
  const Rect highCaret{100, 40, 400, 70};
  r = PlaceCandidate(highCaret, 120, 300, area, 2, true, &how);
  Check("tall list, no room above: falls back below", how == 0 && r.top >= highCaret.bottom && !Intersects(r, highCaret));
  Check("tall list, no room above: inside area", r.right <= area.right && r.bottom <= area.bottom);
  // 10. LayoutCells: natural vertical list is one column; every cell inside the panel.
  {
    std::vector<int> w9(9, 60);
    int W = 0, H = 0;
    auto c = LayoutCells(w9, 30, true, 1 << 30, 1 << 30, 14, 6, 20, &W, &H);
    Check("layout natural: one column, 9 rows", c.size() == 9 && H == 12 + 9 * 30 && W == 28 + 60 && c[8].top == 6 + 8 * 30);
    // 11. Shrunk to 150 px: wraps into columns, every cell fully inside the shrunk panel.
    c = LayoutCells(w9, 30, true, 1 << 30, 150, 14, 6, 20, &W, &H);
    bool inside = true, distinct = true;
    for (size_t i = 0; i < c.size(); ++i) {
      if (c[i].left < 0 || c[i].top < 0 || c[i].right > W || c[i].bottom > H) inside = false;
      for (size_t j = 0; j < i; ++j) if (Intersects(c[i], c[j])) distinct = false;
    }
    Check("layout shrunk vertical: fits height", H <= 150 && c.size() == 9);
    Check("layout shrunk vertical: all cells visible and disjoint", inside && distinct);
    Check("layout shrunk vertical: wrapped into columns", c[8].left > c[0].left);
    // 12. Horizontal row shrunk in width wraps into rows, still all inside.
    std::vector<int> w6(6, 80);
    c = LayoutCells(w6, 30, false, 300, 1 << 30, 14, 6, 20, &W, &H);
    inside = true;
    for (auto &r : c) if (r.right > W || r.bottom > H || r.right > 300) inside = false;
    Check("layout shrunk row: wraps, fits width", W <= 300 && H > 12 + 30 && inside);
    // 13. Too small for even one row: still one row (never zero), no crash.
    c = LayoutCells(w9, 30, true, 1 << 30, 10, 14, 6, 20, &W, &H);
    Check("layout degenerate: one row of columns", c.size() == 9 && c[1].left > c[0].left);
    // 14. Shrink + placement end to end: re-flowed panel fits the room and leaves the caret line clear.
    const Rect tiny{0, 0, 1920, 300};
    const Rect midCaret{100, 120, 400, 150};
    c = LayoutCells(w9, 30, true, 1 << 30, 1 << 30, 14, 6, 20, &W, &H);
    Rect p = PlaceCandidate(midCaret, W, H, tiny, 2, true, &how);
    if (p.Height() < H) {
      c = LayoutCells(w9, 30, true, tiny.Width(), p.Height(), 14, 6, 20, &W, &H);
      p = PlaceCandidate(midCaret, W, H, tiny, 2, true, &how);
    }
    Check("relayout: placed panel holds the re-flowed size", p.Width() == W && p.Height() == H);
    Check("relayout: caret line clear and inside area", !Intersects(p, midCaret) && p.top >= tiny.top && p.bottom <= tiny.bottom);
  }
  // 15+. FitCandidates = the whole production Show placement path (orientation fallback, re-flow,
  // final size, hidden cells). ok(): every non-hidden cell is inside the final client area, the
  // panel is inside the work area and clear of the caret line, and cells are disjoint.
  auto ok = [](const Rect &p, const std::vector<Rect> &c, const Rect &a, const Rect &caretR, int inset) {
    const int cw = p.Width() - 2 * inset, ch = p.Height() - 2 * inset;
    if (p.left < a.left || p.top < a.top || p.right > a.right || p.bottom > a.bottom) return false;
    if (Intersects(p, caretR)) return false;
    for (size_t i = 0; i < c.size(); ++i) {
      if (IsEmpty(c[i])) continue;
      if (c[i].left < 0 || c[i].top < 0 || c[i].right > cw || c[i].bottom > ch) return false;
      for (size_t j = 0; j < i; ++j) if (!IsEmpty(c[j]) && Intersects(c[i], c[j])) return false;
    }
    return true;
  };
  auto hitLast = [](const std::vector<Rect> &c) {  // production HitItem predicate at the last cell's centre
    const Rect &l = c.back();
    if (IsEmpty(l)) return false;
    const int x = (l.left + l.right) / 2, y = (l.top + l.bottom) / 2;
    for (size_t i = 0; i < c.size(); ++i)
      if (!IsEmpty(c[i]) && x >= c[i].left && x < c[i].right && y >= c[i].top && y < c[i].bottom) return i + 1 == c.size();
    return false;
  };
  {
    // Hermes 71f7d0d reproducer: 200% DPI, nine 380-px items, caret mid-screen in a 1280x640 area.
    const Rect a{0, 0, 1280, 640};
    const Rect cr{100, 300, 108, 348};
    const CandGeom g{72, 28, 12, 40, 2, 0};
    std::vector<int> w(9, 380);
    std::vector<Rect> c; int shown = -1; bool vert = false;
    Rect p = FitCandidates(w, true, cr, a, g, &c, &shown, &how, &vert, 9);
    Check("fit hermes repro: all 9 shown", shown == 9 && c.size() == 9);
    Check("fit hermes repro: inside, caret clear, disjoint", ok(p, c, a, cr, 0));
    Check("fit hermes repro: last item hit-testable", hitLast(c));
    // Same with a 2-px border: client = window - border, still nothing clipped.
    const CandGeom gb{72, 28, 12, 40, 2, 2};
    p = FitCandidates(w, true, cr, a, gb, &c, &shown, &how, &vert, 9);
    Check("fit with border: all shown, inside client", shown == 9 && ok(p, c, a, cr, 2) && hitLast(c));
  }
  {
    // Ordinary case: room below -> natural column below the caret.
    const CandGeom g{30, 14, 6, 20, 2, 1};
    std::vector<int> w(9, 60);
    std::vector<Rect> c; int shown = -1; bool vert = false;
    Rect p = FitCandidates(w, true, Rect{100, 500, 108, 530}, area, g, &c, &shown, &how, &vert, 9);
    Check("fit natural: unchanged column below", vert && how == 0 && p.top >= 530 && p.Height() == 12 + 9 * 30 + 2 && shown == 9);
    // Short list near top: below the caret (never beside blocking the typing line).
    std::vector<int> w3(3, 60);
    p = FitCandidates(w3, true, caret, area, g, &c, &shown, &how, &vert, 9);
    Check("fit short page, pageSize 9: below caret", how == 0 && vert && shown == 3 && p.top >= caret.bottom);
    // Tall list fitting neither side becomes one row (the familiar fallback).
    const Rect strip{0, 0, 1920, 300};
    p = FitCandidates(w, true, Rect{100, 130, 108, 160}, strip, g, &c, &shown, &how, &vert, 9);
    Check("fit strip: one row", !vert && shown == 9 && c[8].top == c[0].top && ok(p, c, strip, Rect{100, 130, 108, 160}, 1));
    // Narrow + short room: rows wrap, then columns, all shown.
    const Rect narrow{0, 0, 400, 300};
    std::vector<int> w12(12, 50);
    p = FitCandidates(w12, true, Rect{20, 130, 28, 160}, narrow, g, &c, &shown, &how, &vert, 9);
    Check("fit narrow: all 12 shown and inside", shown == 12 && ok(p, c, narrow, Rect{20, 130, 28, 160}, 1) && hitLast(c));
    // Degenerate: room smaller than one row -> defined fallback, no crash, no clipped visible cell.
    const Rect tinyA{0, 0, 300, 40};
    p = FitCandidates(w, true, Rect{0, 5, 8, 35}, tinyA, g, &c, &shown, &how, &vert, 9);
    Check("fit degenerate: defined fallback, inside area", shown >= 0 && shown < 9 && p.top >= tinyA.top && p.bottom <= tinyA.bottom);
    bool clipped = false; const int cw = p.Width() - 2, ch = p.Height() - 2;
    for (auto &r : c) if (!IsEmpty(r) && (r.right > cw || r.bottom > ch)) clipped = true;
    Check("fit degenerate: hidden instead of half-drawn", !clipped);
    // One item wider than the screen: hidden, the others still shown.
    std::vector<int> wl{60, 5000, 60};
    p = FitCandidates(wl, true, caret, area, g, &c, &shown, &how, &vert, 9);
    Check("fit long item: cut at the edge, all 3 shown and inside", shown == 3 && ok(p, c, area, caret, 1) && hitLast(c));
    // Empty list: no cells, no crash.
    std::vector<int> w0;
    p = FitCandidates(w0, true, caret, area, g, &c, &shown, &how, &vert, 9);
    Check("fit empty: no cells", c.empty() && shown == 0);
    // Same caret, page capacity 9, room on both sides: n=1 then n=9 then n=3 stay on one side (below).
    const Rect both{100, 500, 108, 530};
    int how1 = -1, how9 = -1, how3 = -1;
    FitCandidates(std::vector<int>(1, 60), true, both, area, g, &c, &shown, &how1, &vert, 9);
    FitCandidates(std::vector<int>(9, 60), true, both, area, g, &c, &shown, &how9, &vert, 9);
    FitCandidates(std::vector<int>(3, 60), true, both, area, g, &c, &shown, &how3, &vert, 9);
    Check("fit pageSize 9: n=1/9/3 same side", how1 == how9 && how9 == how3 && how1 == 0);
    // Stickiness: visible above, same caret line, list still fits above -> stays above.
    int howSticky = -1;
    Rect stuck = FitCandidates(std::vector<int>(9, 60), true, both, area, g, &c, &shown, &howSticky, &vert, 9, 1);
    Check("sticky above: stays above while it fits", howSticky == 1 && stuck.bottom <= both.top);
    // Same sticky side, but the natural panel no longer fits below -> moves above.
    const Rect lowLine{100, 980, 108, 1010};
    int howMoved = -1;
    Rect moved = FitCandidates(std::vector<int>(9, 60), true, lowLine, area, g, &c, &shown, &howMoved, &vert, 9, 0);
    Check("sticky below: moves when it no longer fits", howMoved != 0 && moved.bottom <= lowLine.top);
    // Different caret line: sticky 1 (above) keeps above when honoured, while dropping it (-1) chooses below.
    int howStuck = -1, howOther = -1;
    const Rect other{100, 500, 108, 530};
    FitCandidates(std::vector<int>(1, 60), true, other, area, g, &c, &shown, &howStuck, &vert, 9, 1);
    FitCandidates(std::vector<int>(1, 60), true, other, area, g, &c, &shown, &howOther, &vert, 9, -1);
    Check("different caret line: sticky ignored", howStuck == 1 && howOther == 0 && howOther != howStuck);
    // Top edge / browser address bar: n=1, n=9, n=3 MUST all sit BELOW the caret line, never right of it.
    const Rect topLine{91, 62, 99, 92};
    const Rect topArea{0, 0, 1024, 728};
    const CandGeom gt{38, 14, 6, 20, 2, 1};
    int howT1 = -1, howT9 = -1, howT3 = -1;
    Rect rT1 = FitCandidates(std::vector<int>(1, 40), true, topLine, topArea, gt, &c, &shown, &howT1, &vert, 9);
    Rect rT9 = FitCandidates(std::vector<int>(9, 40), true, topLine, topArea, gt, &c, &shown, &howT9, &vert, 9);
    Rect rT3 = FitCandidates(std::vector<int>(3, 40), true, topLine, topArea, gt, &c, &shown, &howT3, &vert, 9);
    Check("fit top edge, pageSize 9: n=1/9/3 same side (below)",
          howT1 == 0 && howT9 == 0 && howT3 == 0 && rT1.top >= topLine.bottom && rT9.top >= topLine.bottom && rT3.top >= topLine.bottom);
    // Bottom edge: only room above. A short list used to drop below; a full page cannot, so both stay above.
    const Rect botLine{100, 980, 108, 1010};
    int howB1 = -1, howB9 = -1;
    FitCandidates(std::vector<int>(1, 60), true, botLine, area, g, &c, &shown, &howB1, &vert, 9);
    FitCandidates(std::vector<int>(9, 60), true, botLine, area, g, &c, &shown, &howB9, &vert, 9);
    Check("fit bottom edge, pageSize 9: n=1/9 same side", howB1 == howB9 && howB1 == 1);
    // Short page (5) with room both ways: n=1 and n=5 share the side a full page of 5 would take.
    int howP1 = -1, howP5 = -1;
    FitCandidates(std::vector<int>(1, 60), true, both, area, g, &c, &shown, &howP1, &vert, 5);
    FitCandidates(std::vector<int>(5, 60), true, both, area, g, &c, &shown, &howP5, &vert, 5);
    Check("fit pageSize 5, room both ways: n=1 and n=5 same side", howP1 == howP5 && howP1 != -1);
    // stickySide 2: visible on the right, same caret, list grows but the right still holds it.
    // Mid-screen (room above): without sticky 2 a page of 9 goes above, so this must stay right
    // only because stickySide 2 is honoured.
    int howR = -1;
    Rect stayed = FitCandidates(std::vector<int>(3, 60), true, both, area, g, &c, &shown, &howR, &vert, 9, 2);
    Check("sticky right: stays right while it fits", howR == 2 && stayed.left >= both.right);
  }
  {
    // P3 (Hermes 26cbc89): caret at the right edge of a strip with no room above/below.
    const Rect strip{0, 0, 300, 40};
    const Rect cr{292, 0, 300, 40};
    Rect p = PlaceCandidate(cr, 130, 40, strip, 2, false, &how);
    Check("P3 right edge: goes left, clear of caret", how == 3 && !Intersects(p, cr) && p.left >= 0 && p.right <= 290);
    const Rect cl{0, 0, 8, 40};
    p = PlaceCandidate(cl, 500, 40, strip, 2, false, &how);
    Check("P3 left edge, too wide: right side shrunk, clear of caret", how == 2 && !Intersects(p, cl) && p.right <= 300);
    const CandGeom g{30, 14, 6, 20, 2, 1};
    std::vector<int> w3(3, 60);
    std::vector<Rect> c; int shown = -1; bool vert = false;
    p = FitCandidates(w3, true, cr, strip, g, &c, &shown, &how, &vert);
    bool clipped = false; const int cw = p.Width() - 2, ch = p.Height() - 2;
    for (auto &r : c) if (!IsEmpty(r) && (r.right > cw || r.bottom > ch)) clipped = true;
    Check("P3 via FitCandidates: caret clear, no clipped visible cell", !Intersects(p, cr) && !clipped);
  }
  {
    // refFooterH keeps 1-page (footerH=0) and multi-page (footerH=38) on the same side near the bottom edge.
    // Caret at y=710..740 in area bottom 1040: 9*30 + 12 + 2 = 284 fits below (298 px),
    // but 284 + 38 = 322 does NOT fit below, so both 1-page and 9-page go above (how == 1).
    const Rect boundary{100, 710, 108, 740};
    const CandGeom g1{30, 14, 6, 20, 2, 1, 0, 0, 38};
    const CandGeom g9{30, 14, 6, 20, 2, 1, 38, 160, 38};
    std::vector<kx::Rect> c; int shown = -1; bool vert = false;
    int howSingle = -1, howMulti = -1;
    FitCandidates(std::vector<int>(1, 60), true, boundary, area, g1, &c, &shown, &howSingle, &vert, 9);
    FitCandidates(std::vector<int>(9, 60), true, boundary, area, g9, &c, &shown, &howMulti, &vert, 9);
    Check("refFooterH boundary: 1-page and multi-page share the same side", howSingle == howMulti && howSingle == 1);
  }
  {
    // Browser address bar regression: caret at y=50..78 must always place candidates BELOW,
    // never beside the caret blocking the URL text being typed.
    const Rect addrCaret{220, 50, 228, 78};
    const CandGeom ga{30, 14, 6, 20, 4, 0, 30, 156, 30};
    std::vector<kx::Rect> c; int shown = -1; bool vert = false;
    int howA1 = -1, howA9 = -1;
    Rect p1 = FitCandidates(std::vector<int>(1, 60), true, addrCaret, area, ga, &c, &shown, &howA1, &vert, 9);
    Rect p9 = FitCandidates(std::vector<int>(9, 60), true, addrCaret, area, ga, &c, &shown, &howA9, &vert, 9);
    Check("browser address bar: n=1 and n=9 both below typing line",
          howA1 == 0 && howA9 == 0 && p1.top >= addrCaret.bottom + 4 && p9.top >= addrCaret.bottom + 4 &&
          !Intersects(p1, addrCaret) && !Intersects(p9, addrCaret));
  }
  {
    // Negative-X left-side secondary monitor work area [-1920, 0].
    const Rect leftArea{-1920, 0, 0, 1040};
    const Rect leftCaret{-1600, 500, -1592, 530};
    const CandGeom g{30, 14, 6, 20, 2, 1, 38, 160, 38};
    std::vector<kx::Rect> c; int shown = -1; bool vert = false;
    int howLeft = -1;
    Rect p = FitCandidates(std::vector<int>(9, 60), true, leftCaret, leftArea, g, &c, &shown, &howLeft, &vert, 9);
    Check("negative-X monitor: panel inside left monitor and clear of caret",
          shown == 9 && p.left >= leftArea.left && p.right <= leftArea.right &&
          p.top >= leftArea.top && p.bottom <= leftArea.bottom && !Intersects(p, leftCaret));
  }
  std::printf("%d FAIL\n", fails);
  return fails ? 1 : 0;
}
