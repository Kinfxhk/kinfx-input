"""Linux self-test: the packaged core types vd1 -> 好 and page size 5/9 takes effect.

Run: KX_SHARE=<staged share dir> KX_USER=<empty tmp dir> python3 selftest.py
"""
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import kxcore  # noqa: E402

E = kxcore.Engine()
assert E.start(), "kx_start failed"
fails = 0


def check(name, got, want):
    global fails
    ok = got == want
    fails += not ok
    print("%s %s: got %r want %r" % ("PASS" if ok else "FAIL", name, got, want))


def type_keys(keys):
    s = E.session()
    out = ""
    for k in keys:
        if isinstance(k, tuple):
            E.key(s, k[0], k[1])
        else:
            E.key(s, k, 0)
        out += E.commit(s) or ""
    view = E.view(s)
    E.destroy(s)
    return out, view


codes = lambda t: [ord(c) for c in t]  # noqa: E731
check("vd1", type_keys(codes("vd1"))[0], "好")
check("vd shows 9", len(type_keys(codes("vd"))[1][3]), 9)
check("vd1 Return passes through", (lambda s: (E.key(s, 0x76, 0), E.key(s, 0x64, 0), E.key(s, 0x31, 0),
                                               E.commit(s), E.key(s, 0xff0d, 0), E.commit(s),
                                               E.destroy(s))[-3])(E.session()), False)
def _check_biaoqian():
    s = E.session()
    out = ""
    for k in codes("df9"):
        E.key(s, k, 0)
        out += E.commit(s) or ""
    has_qian = any(c[0] == "籤" for c in E.view(s)[3])
    E.key(s, 0x40, 1)  # Shift+2 (@)
    out += E.commit(s) or ""
    E.destroy(s)
    return (has_qian, out)
check("df9 assoc includes 籤 -> 標籤", _check_biaoqian(), (True, "標籤"))
def _check_assoc_cycle():
    s = E.session()
    for k in codes("vd1"):
        E.key(s, k, 0)
    E.commit(s)
    p0 = E.view(s)[4]
    E.key(s, 0x2d, 0)  # minus wraps page 0 -> last page
    v_last = E.view(s)
    E.key(s, 0x20, 0)  # Space wraps last page -> page 0
    v_wrap = E.view(s)
    E.destroy(s)
    return (p0 == 0, v_last[4] > 0 and v_last[5], v_wrap[4] == 0)
check("assoc cyclic paging wraps first<->last", _check_assoc_cycle(), (True, True, True))
check("iPhone Space", type_keys(codes("iPhone "))[0], "iPhone ")

# 0.1.1 English fixes (engine/rime/lua/english_mix.lua), same vectors as mac/Tests/SelfTest
RET = 0xFF0D
for name, keys, want in [
    ("word . chinese", codes("hello.vd1"), "hello.\u597d"),
    ("domain stays latin", codes("openai.com "), "openai.com "),
    ("file name stays latin", codes("llama.cpp "), "llama.cpp "),
    ("5-letter prefix + space stays chinese", codes("fogge 1"), "\u708a\u572d\u6c34"),
    ("word Enter", codes("hello") + [RET], "hello"),
    ("chinese Enter unchanged", codes("vd") + [RET], "\u597d"),
    ("word ?", codes("thanks?"), "thanks?"),
    ("contraction", codes("don't "), "don't "),
    ("gg space pages chinese", codes("gg "), ""),
    ("gg1 still chinese", codes("gg1"), "\u572d"),
    ("ez space still pages", codes("ez "), ""),
    ("/init space", codes("/init "), "/init "),
    ("capitalized SCOWL december", codes("december "), "December "),
    ("capitalized SCOWL english", codes("english "), "English "),
    ("curated acronym asml", codes("asml "), "ASML "),
    ("modern dev word mkdir", codes("mkdir "), "mkdir "),
    ("6-letter OOV swiftc", codes("swiftc "), "swiftc "),
    ("hyphenated e-mail", codes("e-mail "), "e-mail "),
    ("2-letter camelCase myVar", codes("myVar "), "myVar "),
    ("underscore user_id", codes("user_id "), "user_id "),
    ("trailing digit mp3 selects Chinese", codes("mp3"), "恐"),
    ("trailing digit mp4 selects Chinese", codes("mp4"), "惡"),
    ("trailing digit ps5 selects Chinese", codes("ps5"), "怍"),
    ("uppercase MP3 stays latin", codes("MP3 "), "MP3 "),
    ("the1 selects Chinese", codes("the1"), "芽水"),
    ("and1 selects Chinese", codes("and1"), "日子"),
    ("conovd1 selects Chinese", codes("conovd1"), "欲久好"),
    ("out-of-range alnum utf8", codes("utf8 "), "utf8 "),
    ("out-of-range alnum gpt4", codes("gpt4 "), "GPT4 "),
    ("out-of-range alnum m4", codes("m4 "), "m4 "),
    ("out-of-range alnum x86", codes("x86 "), "x86 "),
    ("email @gmail stays lowercase", codes("@gmail "), "@gmail "),
    ("email @openai stays lowercase", codes("@openai "), "@openai "),
    ("email kinfx@gmail.com stays lowercase", codes("kinfx@gmail.com "), "kinfx@gmail.com "),
    ("email openai@gmail.com stays lowercase", codes("openai@gmail.com "), "openai@gmail.com "),
    ("multi-dot URL no double commit", codes("hello.com. "), "hello.com. "),
    ("vd1 Shift+9 picks slot 9", codes("vd1") + [(0x28, 1)], "好了"),
    ("vd1 API closes assoc", codes("vd1API "), "好API "),
    ("paged vd Space h tops out 嫻", codes("vd h"), "嫻"),
    ("60cmvd1 unit then Chinese", codes("60cmvd1"), "60cm好"),
    ("1a1 digit then Chinese", codes("1a1"), "1日"),
    ("invalid 2-code zz space", codes("zz "), "zz "),
    ("zz mid-word puzzle", codes("puzzle "), "puzzle "),
    ("zz mid-word buzzword", codes("buzzword "), "buzzword "),
    ("zz mid-word mozzarella", codes("mozzarella "), "mozzarella "),
    ("tz start tzar", codes("tzar "), "tzar "),
    ("tz start tzars", codes("tzars "), "tzars "),
    ("sz start szechuan", codes("szechuan "), "Szechuan "),
    ("long OOV deserialization", codes("deserialization "), "deserialization "),
    ("long OOV microarchitecture", codes("microarchitecture "), "microarchitecture "),
    ("long OOV overengineering", codes("overengineering "), "overengineering "),
    ("short-prefix OOV rsbuild", codes("rsbuild "), "rsbuild "),
    ("short-prefix OOV tsdown", codes("tsdown "), "tsdown "),
    ("short-prefix OOV kvass", codes("kvass "), "kvass "),
    ("short-prefix OOV esbuild", codes("esbuild "), "esbuild "),
    ("6+ prefix acetyl", codes("acetyl "), "acetyl "),
    ("ALL-CAPS + lower APIKey", codes("APIKey "), "APIKey "),
    ("ALL-CAPS + lower JSONData", codes("JSONData "), "JSONData "),
    ("ALL-CAPS + lower UIKit", codes("UIKit "), "UIKit "),
    ("ALL-CAPS + lower CGRect", codes("CGRect "), "CGRect "),
    ("ALL-CAPS + lower WKWebView", codes("WKWebView "), "WKWebView "),
    ("ALL-CAPS plural LLMs", codes("LLMs "), "LLMs "),
    ("ALL-CAPS + Chinese APIvd1", codes("APIvd1"), "API好"),
    ("curated brand tvOS", codes("tvOS "), "tvOS "),
    ("named alnum sha256", codes("sha256 "), "SHA256 "),
    ("named alnum base64", codes("base64 "), "base64 "),
    ("named alnum http2", codes("http2 "), "HTTP2 "),
    ("named alnum oauth2", codes("oauth2 "), "OAuth2 "),
    ("digit unit 2fa", codes("2fa "), "2fa "),
    ("prefix domain youtu.be", codes("youtu.be "), "youtu.be "),
    ("ofc1", codes("ofc1"), "\u4eba\u985e"),
    ("held top-outs flush before Ctrl+V",
     codes("vdhel") + [(ord("v"), 4)], "\u597d\u53cd"),
    ("plain code drops before Ctrl+V", codes("vd") + [(ord("v"), 4)], ""),
]:
    check(name, type_keys(keys)[0], want)

# Full_shape + select-and-space: Space is ALWAYS U+0020 in every mode, width
# only affects punctuation. `abcd` splits to Sucheng pairs (明銖) and Space
# commits 明銖 + " " in ONE commit; under full_shape the global ShapeFormatter
# used to map that trailing space to U+3000 because the commit text carried no
# ASCII letter to trigger the bypass. `vd`+Space must still page, and a real
# English word keeps its half-width space.
def type_fullshape(keys):
    s = E.session()
    out = ""
    E.key(s, 0x20, 1)             # Shift+Space press  -> full_shape on
    E.key(s, 0x20, (1 << 30) | 1)  # Shift+Space release
    E.commit(s)
    for k in keys:
        E.key(s, k, 0)
        out += E.commit(s) or ""
    E.key(s, 0x20, 1)             # Shift+Space press  -> full_shape off
    E.key(s, 0x20, (1 << 30) | 1)
    E.commit(s)
    E.destroy(s)
    return out


check("full_shape abcd space half-width", type_fullshape(codes("abcd") + [0x20]), "明銖\u0020")
check("full_shape vd space still pages", type_fullshape(codes("vd") + [0x20]), "")
check("full_shape hello space half-width", type_fullshape(codes("hello") + [0x20]), "hello\u0020")

# F35 is the engine blur protocol, not the IBus focus callback. The shared
# default keeps short letters; explicit commit mode keeps Windows-style candidates.
short_commit = E.settings.get("short_blur") == "commit"
for code, want in [("hel", "hel"), ("vdhel", "vdhel"), ("vd", "\u597d" if short_commit else "vd"),
                   ("vd1hel", "\u597dhel"), ("ofca", "ofca"), ("he", "\u53cd" if short_commit else "he")]:
    check(code + " blur keeps text", type_keys(codes(code) + [0xffe0] + codes("vd1"))[0], want + "\u597d")

# kinfx_blur property (IBus shows it as the COMMIT-mode preedit) == what F35 then commits
for code in ("hel", "vdhel", "vd", "vd1hel", "ofca", "he", "hello", "openai.co", "llama.c", "iPhone"):
    s = E.session()
    for c in code:
        E.key(s, ord(c), 0)
        E.commit(s)
    before = E.blur_text(s)
    E.key(s, 0xffe0, 0)
    check(code + " kinfx_blur == F35 commit", before, E.commit(s) or "")
    E.destroy(s)

for size in ("5", "9"):
    v = dict(E.settings, page_size=size)
    time.sleep(1.1)  # settings.json mtime must change
    kxcore.save(v, E.settings_path)
    check("reload after page %s" % size, E.reload_if_changed(), True)
    check("vd shows %s" % size, len(type_keys(codes("vd"))[1][3]), int(size))

check("bad settings.json falls back", kxcore.load("/nonexistent")["page_size"], "9")
check("donate_url", kxcore.INFO["donate_url"], "https://buymeacoffee.com/kinfxhk")

# Mixed-input mode switch must not stick. Mirrors mac/Tests/SelfTest/main.swift.
def _mode_switch():
    s = E.session()
    E.key(s, 0xffe1, 0)
    E.key(s, 0xffe1, 1 << 30)
    E.key(s, 0xffe2, 1 << 30)
    stuck = E.lib.kx_option(E.native_session(s), b"ascii_mode")
    out = ""
    for k in codes("vd1"):
        E.key(s, k, 0)
        out += E.commit(s) or ""
    E.destroy(s)
    return (stuck, out)
check("empty left shift does not stick", _mode_switch(), (0, "好"))

def _right_shift_and_back():
    s = E.session()
    E.key(s, 0xffe2, 0)
    E.key(s, 0xffe2, 1 << 30)
    bare = E.lib.kx_option(E.native_session(s), b"ascii_mode")
    E.key(s, 0x20, 1 << 2)
    E.key(s, 0xffe1, 0)
    E.key(s, 0xffe1, 1 << 30)
    back = E.lib.kx_option(E.native_session(s), b"ascii_mode")
    E.destroy(s)
    return (bare, back)
check("right shift no toggle, left shift leaves English", _right_shift_and_back(), (0, 0))

def _ctrl_space_confirms():
    s = E.session()
    for k in codes("vd"):
        E.key(s, k, 0)
    E.key(s, 0x20, 1 << 2)
    committed = E.commit(s) or ""
    E.key(s, ord("x"), 0)
    letter = E.commit(s) or ""
    on = E.lib.kx_option(E.native_session(s), b"ascii_mode")
    E.destroy(s)
    return (committed, letter, on)
check("control+space confirms vd then ASCII", _ctrl_space_confirms(), ("好", "x", 1))

def _digit_hold():
    s = E.session()
    out = ""
    for k in codes("60"):
        E.key(s, k, 0)
        out += E.commit(s) or ""
    E.key(s, ord("c"), 0)
    hold = E.property(s, "kinfx_mode_hold")
    pre = E.view(s)[0]
    E.key(s, 0x20, 1 << 2)
    committed = E.commit(s) or ""
    E.key(s, ord("v"), 0)
    letter = E.commit(s) or ""
    on = E.lib.kx_option(E.native_session(s), b"ascii_mode")
    E.destroy(s)
    return (out, hold, pre, committed, letter, on)
check("control+space commits hidden digit tail", _digit_hold(), ("60", "1", "", "c", "v", 1))

# Lifecycle regression (owner registry + failed-rebuild latch). The shared C shim
# is a per-process singleton, so each scenario runs in its own child interpreter
# via test-lifecycle.py; a non-zero exit means a lifecycle check failed.
import subprocess as _sp  # noqa: E402
_lc_lib = os.path.dirname(os.path.abspath(kxcore.__file__))
_lc = _sp.run(
    [sys.executable, os.path.join(_lc_lib, "test-lifecycle.py")],
    env=dict(os.environ, KX_SHARE=kxcore.SHARE, KX_LIB=_lc_lib),
    capture_output=True, text=True)
if _lc.stdout:
    print(_lc.stdout, end="")
if _lc.stderr:
    print(_lc.stderr, end="")
check("lifecycle regression suite", _lc.returncode, 0)

# Full_shape global persistence + bidirectional broadcast + negative controls.
# Same child-interpreter pattern (per-process shim singleton): a non-zero exit
# means one of the broadcast / destroy / reload / fail-closed / no-persist
# scenarios failed.
_fs = _sp.run(
    [sys.executable, os.path.join(_lc_lib, "test-fullshape-global.py")],
    env=dict(os.environ, KX_SHARE=kxcore.SHARE, KX_LIB=_lc_lib),
    capture_output=True, text=True)
if _fs.stdout:
    print(_fs.stdout, end="")
if _fs.stderr:
    print(_fs.stderr, end="")
check("full_shape global regression suite", _fs.returncode, 0)

print("ALL PASS" if not fails else "%d FAIL" % fails)
sys.exit(1 if fails else 0)
