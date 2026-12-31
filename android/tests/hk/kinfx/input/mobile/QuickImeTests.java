package hk.kinfx.input.mobile;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.StringReader;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

public final class QuickImeTests {
    private static int passed = 0;
    private static int failed = 0;

    private static final String SAMPLE_YAML =
            "\uFEFF# Rime dictionary\n"
                    + "---\n"
                    + "name: kinfx_quick\n"
                    + "version: \"1.0\"\n"
                    + "sort: original\n"
                    + "pre_header\tzz\t999\n"
                    + "...\n"
                    + "# Windows Quick order intentionally differs from weight\n"
                    + "好\tvd\t10\n"
                    + "她\tvd\t999\n"
                    + "妹\tvd\t5\n"
                    + "好\tvd\t1\n"
                    + "明\tab\t50\n"
                    + "日\ta\t100\n"
                    + "伙\tof\t20\n"
                    + "休\tof\t500\n"
                    + "大\tk\n"
                    + "好笑\tvdhk\t10\r\n"
                    + "\n"
                    + "來\tdog\t30\n";

    public static void main(String[] args) {
        run("testRadicalsMappingAndRows", QuickImeTests::testRadicalsMappingAndRows);
        run("testDictionaryPreservesOrderAndHeader", QuickImeTests::testDictionaryPreservesOrderAndHeader);
        run("testInputModeClassification", QuickImeTests::testInputModeClassification);
        run("testDirectTapCandidateAndNoNumbers", QuickImeTests::testDirectTapCandidateAndNoNumbers);
        run("testSpaceCyclesNine", QuickImeTests::testSpaceCyclesNine);
        run("testMixedEnglishRawChipAndSpaceFallback", QuickImeTests::testMixedEnglishRawChipAndSpaceFallback);
        run("testShiftOnceAndCapsLock", QuickImeTests::testShiftOnceAndCapsLock);
        run("testBackspaceAndEnter", QuickImeTests::testBackspaceAndEnter);
        run("testExpandGridLifecycle", QuickImeTests::testExpandGridLifecycle);
        run("testSymbolsModeAndFlush", QuickImeTests::testSymbolsModeAndFlush);
        run("testNumericFields", QuickImeTests::testNumericFields);
        run("testPasswordFieldsRawOnly", QuickImeTests::testPasswordFieldsRawOnly);
        run("testHotDictionarySwap", QuickImeTests::testHotDictionarySwap);
        run("testCapitalizedAndJoinedEnglishNeverBouncesBackToSucheng",
                QuickImeTests::testCapitalizedAndJoinedEnglishNeverBouncesBackToSucheng);

        System.out.println("Tests run: " + (passed + failed) + ", passed: " + passed + ", failed: " + failed);
        if (failed > 0) {
            System.exit(1);
        }
    }

    private interface TestCase {
        void run() throws Exception;
    }

    private static void run(String name, TestCase test) {
        try {
            test.run();
            passed++;
            System.out.println("PASS: " + name);
        } catch (Throwable t) {
            failed++;
            System.out.println("FAIL: " + name + " -> " + t.getMessage());
        }
    }

    private static QuickDictionary sampleDict() throws IOException {
        return QuickDictionary.load(new ByteArrayInputStream(SAMPLE_YAML.getBytes(StandardCharsets.UTF_8)));
    }

    private static void testRadicalsMappingAndRows() {
        assertEquals("qwertyuiop", QuickRadicals.ROW_1, "row 1");
        assertEquals("asdfghjkl", QuickRadicals.ROW_2, "row 2");
        assertEquals("zxcvbnm", QuickRadicals.ROW_3, "row 3");

        String all = QuickRadicals.ROW_1 + QuickRadicals.ROW_2 + QuickRadicals.ROW_3;
        assertEquals(26, all.length(), "26 keys");
        Set<Character> unique = new HashSet<Character>();
        for (int i = 0; i < all.length(); i++) {
            char ch = all.charAt(i);
            unique.add(ch);
            assertTrue(!QuickRadicals.radicalFor(ch).isEmpty(), "radical exists for " + ch);
        }
        assertEquals(26, unique.size(), "26 unique keys");

        assertEquals("手", QuickRadicals.radicalFor('q'), "q");
        assertEquals("日", QuickRadicals.radicalFor('a'), "a");
        assertEquals("女", QuickRadicals.radicalFor('v'), "v");
        assertEquals("木", QuickRadicals.radicalFor('D'), "D case-insensitive");
        assertEquals("難", QuickRadicals.radicalFor('x'), "x");
        assertEquals("重", QuickRadicals.radicalFor('z'), "z");
        assertEquals("女木", QuickRadicals.formatCodeAsRadicals("vd"), "vd radicals");
    }

    private static void testDictionaryPreservesOrderAndHeader() throws IOException {
        QuickDictionary dict = sampleDict();

        // Must ignore rows before "..."
        assertEquals(0, dict.lookup("zz").size(), "header row ignored");

        // Must preserve exact file order (Windows Quick order), NOT sort by weight
        assertEquals(Arrays.asList("好", "她", "妹"), dict.lookup("vd"), "vd order preserved & deduped");
        assertEquals(Arrays.asList("伙", "休"), dict.lookup("of"), "of order preserved");
        assertEquals(Arrays.asList("大"), dict.lookup("k"), "optional weight column supported");
        assertEquals(Arrays.asList("好笑"), dict.lookup("vdhk"), "multi-code phrase supported");
        assertEquals(0, dict.lookup("hello").size(), "missing code empty");

        // Reader overload
        QuickDictionary fromReader = QuickDictionary.load(new StringReader("...\n人\to\t1\n"));
        assertEquals(Arrays.asList("人"), fromReader.lookup("o"), "reader load");
        assertTrue(dict.codeCount() >= 6, "codeCount");
        assertTrue(dict.entryCount() >= 9, "entryCount");
    }

    private static void testInputModeClassification() {
        assertEquals(InputMode.FieldProfile.QUICK_TEXT, InputMode.classify(0), "default text");
        assertEquals(InputMode.FieldProfile.QUICK_TEXT, InputMode.classify(InputMode.TYPE_CLASS_TEXT), "plain text");
        assertTrue(InputMode.classify(InputMode.TYPE_CLASS_TEXT).allowsQuickMode(), "text allows quick");

        int[] textPasswords = {
            InputMode.TYPE_CLASS_TEXT | InputMode.TYPE_TEXT_VARIATION_PASSWORD,
            InputMode.TYPE_CLASS_TEXT | InputMode.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD,
            InputMode.TYPE_CLASS_TEXT | InputMode.TYPE_TEXT_VARIATION_WEB_PASSWORD
        };
        for (int pw : textPasswords) {
            InputMode.FieldProfile p = InputMode.classify(pw);
            assertEquals(InputMode.FieldProfile.PASSWORD_TEXT, p, "text password " + pw);
            assertTrue(p.isPassword(), "isPassword");
            assertTrue(!p.allowsQuickMode(), "password disallows quick");
        }

        InputMode.FieldProfile numPw =
                InputMode.classify(InputMode.TYPE_CLASS_NUMBER | InputMode.TYPE_NUMBER_VARIATION_PASSWORD);
        assertEquals(InputMode.FieldProfile.PASSWORD_NUMERIC, numPw, "numeric password");
        assertTrue(numPw.isPassword(), "numPw isPassword");
        assertTrue(numPw.isNumeric(), "numPw isNumeric");
        assertTrue(!numPw.allowsQuickMode(), "numPw disallows quick");

        assertEquals(InputMode.FieldProfile.NUMERIC, InputMode.classify(InputMode.TYPE_CLASS_NUMBER), "number");
        assertEquals(InputMode.FieldProfile.PHONE, InputMode.classify(InputMode.TYPE_CLASS_PHONE), "phone");
        assertEquals(InputMode.FieldProfile.DATETIME, InputMode.classify(InputMode.TYPE_CLASS_DATETIME), "datetime");
        assertEquals(
                InputMode.FieldProfile.RAW_TEXT,
                InputMode.classify(InputMode.TYPE_CLASS_TEXT | InputMode.TYPE_TEXT_VARIATION_EMAIL_ADDRESS),
                "email");
        assertEquals(
                InputMode.FieldProfile.RAW_TEXT,
                InputMode.classify(InputMode.TYPE_CLASS_TEXT | InputMode.TYPE_TEXT_VARIATION_URI),
                "uri");
    }

    private static void testDirectTapCandidateAndNoNumbers() throws IOException {
        QuickImeEngine engine = new QuickImeEngine(sampleDict());
        engine.onStartInput(InputMode.TYPE_CLASS_TEXT);

        engine.onLetterKey('a');
        assertEquals(Arrays.asList("日", "a", "A"), engine.getCandidates(), "append letters");
        assertEquals("A", engine.pickSlot(2).commitText, "direct uppercase");
        assertTrue(engine.idle(), "no association after letter");
        QuickImeEngine.ActionResult r1 = engine.onLetterKey('v');
        assertTrue(r1.updateComposing, "v updates composing");
        assertEquals("v", engine.getRawComposing(), "raw v");

        QuickImeEngine.ActionResult r2 = engine.onLetterKey('d');
        assertTrue(r2.updateComposing, "d updates composing");
        assertEquals("vd", r2.composingText, "closing the editor must retain raw input, not radicals");
        List<String> candidates = engine.getCandidates();
        assertEquals(Arrays.asList("好", "她", "妹"), candidates, "candidates without numbers");
        for (String c : candidates) {
            assertTrue(!Character.isDigit(c.charAt(0)), "no leading numbers");
        }

        QuickImeEngine.ActionResult pick = engine.onCandidateTap(1);
        assertEquals("她", pick.commitText, "direct tap commits second candidate");
        assertEquals("", engine.getRawComposing(), "composing cleared");
        assertEquals(0, engine.getCandidates().size(), "candidates cleared");
    }

    private static void testSpaceCyclesNine() throws IOException {
        QuickImeEngine engine = new QuickImeEngine(QuickDictionary.load(new StringReader(
                "...\n好\tvd\n她\tvd\n妹\tvd\n紆\tvd\n巢\tvd\n媒\tvd\n彙\tvd\n綑\tvd\n綵\tvd\n嫻\tvd\n")));
        engine.onStartInput(InputMode.TYPE_CLASS_TEXT);

        QuickImeEngine.ActionResult emptySpace = engine.onSpaceKey();
        assertEquals(" ", emptySpace.commitText, "empty space commits space");

        engine.onLetterKey('v');
        engine.onLetterKey('d');
        QuickImeEngine.ActionResult spacePick = engine.onSpaceKey();
        assertTrue(spacePick.commitText == null, "Space pages instead of committing");
        assertEquals("vd", engine.getRawComposing(), "page preserves input");
        assertEquals(9, engine.pageStart(), "nine per page");
        assertTrue(engine.pickSlot(1).commitText == null, "empty slot ignored");
        engine.onSpaceKey();
        assertEquals(0, engine.pageStart(), "wrap");
        engine.turnPage(-1);
        assertEquals("嫻", engine.pickSlot(0).commitText, "previous page wraps to last");
        for (int i = 0; i < 10000; i++) {
            engine.onLetterKey('v');
            engine.onLetterKey('d');
            if (i % 2 != 0) engine.onSpaceKey();
            assertEquals(i % 2 == 0 ? "好" : "嫻", engine.pickSlot(0).commitText, "rapid cycle");
        }
    }

    private static void testMixedEnglishRawChipAndSpaceFallback() throws IOException {
        QuickImeEngine engine = new QuickImeEngine(sampleDict());
        engine.onStartInput(InputMode.TYPE_CLASS_TEXT);

        // Colliding English word "of" has Quick candidates AND raw English chip
        engine.onLetterKey('o');
        engine.onLetterKey('f');
        assertTrue(engine.hasRawEnglishChip(), "raw English chip visible");
        assertEquals("of", engine.getRawComposing(), "raw English chip text");
        assertEquals(Arrays.asList("伙", "休"), engine.getCandidates(), "quick candidates also present");

        QuickImeEngine.ActionResult chipCommit = engine.onRawEnglishChipTap();
        assertEquals("of", chipCommit.commitText, "tapping raw chip commits exact English");
        assertEquals("", engine.getRawComposing(), "cleared after raw chip tap");

        // Non-colliding English word "hello" commits with trailing space on Space
        for (char c : "hello".toCharArray()) {
            engine.onLetterKey(c);
        }
        assertEquals("hello", engine.getRawComposing(), "raw hello");
        assertEquals("hello", engine.getComposingDisplay(), "composing displays raw when no Quick match");
        assertEquals(0, engine.getCandidates().size(), "no Quick candidates for hello");
        assertTrue(engine.hasRawEnglishChip(), "raw chip visible for hello");

        QuickImeEngine.ActionResult spaceHello = engine.onSpaceKey();
        assertEquals("hello ", spaceHello.commitText, "space commits raw English + space when no Quick candidates");
    }

    private static void testShiftOnceAndCapsLock() throws IOException {
        QuickImeEngine engine = new QuickImeEngine(sampleDict());
        engine.onStartInput(InputMode.TYPE_CLASS_TEXT);

        assertEquals(InputMode.ShiftState.OFF, engine.getShiftState(), "shift initially off");
        engine.onShiftKey();
        assertEquals(InputMode.ShiftState.ONCE, engine.getShiftState(), "shift once");

        assertEquals("H", engine.onLetterKey('h').commitText, "direct capital");
        assertEquals(InputMode.ShiftState.OFF, engine.getShiftState(), "once resets");
        engine.onLetterKey('v');
        assertEquals("v", engine.getRawComposing(), "back to Quick");
        engine.onShiftKey();
        assertEquals("vD", engine.onLetterKey('d').commitText, "retain prefix");

        // Caps lock (double tap shift)
        engine.onShiftKey();
        engine.onShiftKey();
        assertEquals(InputMode.ShiftState.LOCKED, engine.getShiftState(), "shift locked");
        assertEquals("O", engine.onLetterKey('o').commitText, "locked O");
        assertEquals("K", engine.onLetterKey('k').commitText, "locked K");
        assertEquals(InputMode.ShiftState.LOCKED, engine.getShiftState(), "shift remains locked");
        assertTrue(engine.idle(), "caps commits immediately");
        engine.onShiftKey();
        assertEquals(InputMode.ShiftState.OFF, engine.getShiftState(), "third shift unlocks");
    }

    private static void testBackspaceAndEnter() throws IOException {
        QuickImeEngine engine = new QuickImeEngine(sampleDict());
        engine.onStartInput(InputMode.TYPE_CLASS_TEXT);

        // Empty backspace & enter
        assertTrue(engine.onBackspaceKey().deleteBackward, "empty backspace deletes backward");
        assertTrue(engine.onEnterKey().performEnter, "empty enter performs editor action");

        // Composing backspace
        engine.onLetterKey('v');
        engine.onLetterKey('d');
        engine.onLetterKey('x');
        assertEquals(0, engine.getCandidates().size(), "vdx has no candidates");

        QuickImeEngine.ActionResult bs1 = engine.onBackspaceKey();
        assertTrue(bs1.updateComposing, "backspace updates composing");
        assertEquals("vd", engine.getRawComposing(), "back to vd");
        assertEquals(Arrays.asList("好", "她", "妹"), engine.getCandidates(), "vd candidates restored");

        engine.onBackspaceKey();
        QuickImeEngine.ActionResult bsLast = engine.onBackspaceKey();
        assertTrue(bsLast.updateComposing && "".equals(bsLast.composingText), "last backspace clears composing");

        // Composing enter commits raw English
        engine.onLetterKey('d');
        engine.onLetterKey('o');
        engine.onLetterKey('g');
        QuickImeEngine.ActionResult enterCommit = engine.onEnterKey();
        assertEquals("dog", enterCommit.commitText, "enter while composing commits raw text");
        assertTrue(!enterCommit.performEnter, "enter does not also submit editor action");
    }

    private static void testExpandGridLifecycle() throws IOException {
        QuickImeEngine engine = new QuickImeEngine(sampleDict());
        engine.onStartInput(InputMode.TYPE_CLASS_TEXT);

        // Cannot expand without candidates
        engine.onToggleExpandGrid();
        assertTrue(!engine.isCandidateGridExpanded(), "cannot expand with 0 candidates");

        engine.onLetterKey('v');
        engine.onLetterKey('d');
        engine.onToggleExpandGrid();
        assertTrue(engine.isCandidateGridExpanded(), "grid expanded");

        // Picking a candidate collapses grid
        QuickImeEngine.ActionResult pick = engine.onCandidateTap(2);
        assertEquals("妹", pick.commitText, "pick from expanded grid");
        assertTrue(!engine.isCandidateGridExpanded(), "grid collapsed after pick");

        // Toggling symbols collapses grid
        engine.onLetterKey('v');
        engine.onLetterKey('d');
        engine.onToggleExpandGrid();
        assertTrue(engine.isCandidateGridExpanded(), "expanded again");
        engine.onToggleSymbols();
        assertTrue(!engine.isCandidateGridExpanded(), "collapsed on symbols switch");
    }

    private static void testSymbolsModeAndFlush() throws IOException {
        QuickImeEngine engine = new QuickImeEngine(sampleDict());
        engine.onStartInput(InputMode.TYPE_CLASS_TEXT);

        engine.onToggleSymbols();
        assertEquals(InputMode.KeyboardPage.SYMBOLS_1, engine.getKeyboardPage(), "symbols page 1");
        engine.onShiftKey();
        assertEquals(InputMode.KeyboardPage.SYMBOLS_2, engine.getKeyboardPage(), "symbols page 2");
        engine.onShiftKey();
        assertEquals(InputMode.KeyboardPage.SYMBOLS_1, engine.getKeyboardPage(), "back to symbols page 1");
        engine.onToggleSymbols();
        assertEquals(InputMode.KeyboardPage.QUICK_QWERTY, engine.getKeyboardPage(), "back to quick");

        // Symbol while composing Chinese flushes first candidate + symbol
        engine.onLetterKey('v');
        engine.onLetterKey('d');
        assertEquals("好,", engine.onSymbolKey(",").commitText, "flushes candidate + punctuation");

        // Symbol while composing raw English flushes raw + symbol
        engine.onLetterKey('h');
        engine.onLetterKey('i');
        engine.onLetterKey('x');
        assertEquals("hix@", engine.onSymbolKey("@").commitText, "flushes raw English + symbol");
    }

    private static void testNumericFields() throws IOException {
        QuickImeEngine engine = new QuickImeEngine(sampleDict());

        engine.onStartInput(InputMode.TYPE_CLASS_NUMBER | InputMode.TYPE_NUMBER_FLAG_DECIMAL);
        assertEquals(InputMode.KeyboardPage.NUMERIC, engine.getKeyboardPage(), "numeric page");
        assertTrue(!engine.isQuickModeAllowed(), "numeric disallows quick");
        assertEquals("7", engine.onSymbolKey("7").commitText, "numeric direct commit");
        assertEquals(".", engine.onSymbolKey(".").commitText, "decimal direct commit");
        engine.onToggleLanguage();
        assertEquals(InputMode.KeyboardPage.NUMERIC, engine.getKeyboardPage(), "cannot switch numeric to quick");

        engine.onStartInput(InputMode.TYPE_CLASS_PHONE);
        assertEquals(InputMode.KeyboardPage.PHONE, engine.getKeyboardPage(), "phone page");
        assertEquals("#", engine.onSymbolKey("#").commitText, "phone direct commit");

        engine.onStartInput(InputMode.TYPE_CLASS_DATETIME);
        assertEquals(InputMode.KeyboardPage.DATETIME, engine.getKeyboardPage(), "datetime page");
        assertEquals(":", engine.onSymbolKey(":").commitText, "datetime direct commit");
    }

    private static void testPasswordFieldsRawOnly() throws IOException {
        QuickImeEngine engine = new QuickImeEngine(sampleDict());
        engine.onStartInput(InputMode.TYPE_CLASS_TEXT | InputMode.TYPE_TEXT_VARIATION_PASSWORD);

        assertTrue(engine.isPasswordMode(), "password mode true");
        assertTrue(!engine.isQuickModeAllowed(), "quick disabled in password");
        assertEquals(InputMode.KeyboardPage.RAW_QWERTY, engine.getKeyboardPage(), "password uses raw qwerty");

        // Toggle language must be ignored
        engine.onToggleLanguage();
        assertEquals(InputMode.KeyboardPage.RAW_QWERTY, engine.getKeyboardPage(), "cannot switch password to quick");

        // Letters commit directly without composing or candidates
        QuickImeEngine.ActionResult r1 = engine.onLetterKey('v');
        assertEquals("v", r1.commitText, "password commits v directly");
        assertTrue(!r1.updateComposing, "no composing in password");
        assertEquals("", engine.getRawComposing(), "empty composing in password");
        assertEquals(0, engine.getCandidates().size(), "no candidates in password");
        assertTrue(!engine.hasRawEnglishChip(), "no raw chip in password");

        // Shift works for uppercase password chars
        engine.onShiftKey();
        assertEquals("D", engine.onLetterKey('d').commitText, "password uppercase commit");
        assertEquals(InputMode.ShiftState.OFF, engine.getShiftState(), "shift resets after password char");

        // Symbols allowed in text password and return to RAW_QWERTY
        engine.onToggleSymbols();
        assertEquals(InputMode.KeyboardPage.SYMBOLS_1, engine.getKeyboardPage(), "password allows symbols");
        assertEquals("!", engine.onSymbolKey("!").commitText, "password symbol commit");
        engine.onToggleSymbols();
        assertEquals(InputMode.KeyboardPage.RAW_QWERTY, engine.getKeyboardPage(), "returns to raw qwerty");

        // Numeric password
        engine.onStartInput(InputMode.TYPE_CLASS_NUMBER | InputMode.TYPE_NUMBER_VARIATION_PASSWORD);
        assertTrue(engine.isPasswordMode(), "numeric password mode");
        assertEquals(InputMode.KeyboardPage.NUMERIC, engine.getKeyboardPage(), "numeric password uses numeric pad");
        assertEquals("9", engine.onSymbolKey("9").commitText, "numeric password commits directly");
    }

    private static void testHotDictionarySwap() throws IOException {
        QuickImeEngine engine = new QuickImeEngine(QuickDictionary.empty());
        engine.onStartInput(InputMode.TYPE_CLASS_TEXT);

        engine.onLetterKey('v');
        engine.onLetterKey('d');
        assertEquals(0, engine.getCandidates().size(), "empty dict before load");

        engine.setDictionary(sampleDict());
        assertEquals(Arrays.asList("好", "她", "妹"), engine.getCandidates(), "candidates appear after async load");
    }

    private static void testCapitalizedAndJoinedEnglishNeverBouncesBackToSucheng() throws IOException {
        QuickImeEngine engine = new QuickImeEngine(sampleDict());
        String[] words = {
            "Hi", "The", "Day", "GitHub", "WhatsApp", "LinkedIn", "iPhone",
            "don't", "i'm", "it's", "e-mail", "user_id", "github.io", "apple.co.uk"
        };
        for (String w : words) {
            engine.onStartInput(InputMode.TYPE_CLASS_TEXT);
            StringBuilder out = new StringBuilder();
            for (int i = 0; i < w.length(); i++) {
                char c = w.charAt(i);
                QuickImeEngine.ActionResult r;
                if (c >= 'A' && c <= 'Z') {
                    engine.onShiftKey();
                    r = engine.onLetterKey(Character.toLowerCase(c));
                } else if (c >= 'a' && c <= 'z') {
                    r = engine.onLetterKey(c);
                } else {
                    r = engine.onSymbolKey(String.valueOf(c));
                }
                if (r.commitText != null) out.append(r.commitText);
            }
            QuickImeEngine.ActionResult sp = engine.onSpaceKey();
            if (sp.commitText != null) out.append(sp.commitText);
            assertEquals(w + " ", out.toString(), "English word must stay intact: " + w);
            assertEquals("", engine.getRawComposing(), "no leftover composing after Space: " + w);
        }
        // Normal Chinese resumes right after space
        engine.onLetterKey('v');
        engine.onLetterKey('d');
        assertEquals(Arrays.asList("好", "她", "妹"), engine.getCandidates(), "Sucheng resumes after Space");
    }

    private static void assertTrue(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }

    private static void assertEquals(Object expected, Object actual, String message) {
        if (expected == null ? actual != null : !expected.equals(actual)) {
            throw new AssertionError(message + " expected=<" + expected + "> actual=<" + actual + ">");
        }
    }
}
