package hk.kinfx.input.mobile;

import java.util.Collections;
import java.util.List;
import java.util.Set;

public final class QuickImeEngine {
    public static final class ActionResult {
        public final String commitText;
        public final boolean updateComposing;
        public final String composingText;
        public final boolean deleteBackward;
        public final boolean performEnter;

        private ActionResult(
                String commitText,
                boolean updateComposing,
                String composingText,
                boolean deleteBackward,
                boolean performEnter) {
            this.commitText = commitText;
            this.updateComposing = updateComposing;
            this.composingText = composingText;
            this.deleteBackward = deleteBackward;
            this.performEnter = performEnter;
        }

        public static ActionResult none() {
            return new ActionResult(null, false, null, false, false);
        }

        public static ActionResult commit(String text) {
            return new ActionResult(text, false, null, false, false);
        }

        public static ActionResult composing(String text) {
            return new ActionResult(null, true, text, false, false);
        }

        public static ActionResult clearComposing() {
            return new ActionResult(null, true, "", false, false);
        }

        public static ActionResult backspace() {
            return new ActionResult(null, false, null, true, false);
        }

        public static ActionResult enter() {
            return new ActionResult(null, false, null, false, true);
        }
    }

    private static final Set<String> CONTRACTION_STEMS = new java.util.HashSet<>(
            java.util.Arrays.asList("i", "it", "he", "we"));
    private static final Set<String> HYPHEN_STEMS = new java.util.HashSet<>(
            java.util.Arrays.asList("e", "x", "co", "re", "up", "in", "on", "to", "by", "de", "un", "bi", "di", "ex", "no", "go", "ok", "hi", "ai", "ui", "os", "ip", "db", "id", "ci", "cd", "js", "ts", "py"));

    private QuickDictionary dictionary;
    private InputMode.FieldProfile fieldProfile = InputMode.FieldProfile.QUICK_TEXT;
    private InputMode.KeyboardPage keyboardPage = InputMode.KeyboardPage.QUICK_QWERTY;
    private InputMode.KeyboardPage baseLetterPage = InputMode.KeyboardPage.QUICK_QWERTY;
    private InputMode.ShiftState shiftState = InputMode.ShiftState.OFF;
    private final StringBuilder rawComposing = new StringBuilder();
    private boolean latinWordActive = false;
    private Associations associations=new Associations();
    void setAssociations(Associations a){associations=a;}
    boolean suggesting(){return rawComposing.length()==0 && !candidates.isEmpty();}
    boolean idle(){return rawComposing.length()==0 && candidates.isEmpty();}
    private List<String> candidates = Collections.emptyList();
    private boolean candidateGridExpanded = false;

    public QuickImeEngine(QuickDictionary dictionary) {
        this.dictionary = (dictionary != null) ? dictionary : QuickDictionary.empty();
    }

    public void setDictionary(QuickDictionary dictionary) {
        this.dictionary = (dictionary != null) ? dictionary : QuickDictionary.empty();
        refreshCandidates();
    }

    public void onStartInput(int inputType) {
        clearComposingState();
        shiftState = InputMode.ShiftState.OFF;
        fieldProfile = InputMode.classify(inputType);
        switch (fieldProfile) {
            case QUICK_TEXT:
                keyboardPage = InputMode.KeyboardPage.QUICK_QWERTY;
                baseLetterPage = InputMode.KeyboardPage.QUICK_QWERTY;
                break;
            case RAW_TEXT:
            case PASSWORD_TEXT:
                keyboardPage = InputMode.KeyboardPage.RAW_QWERTY;
                baseLetterPage = InputMode.KeyboardPage.RAW_QWERTY;
                break;
            case NUMERIC:
            case PASSWORD_NUMERIC:
                keyboardPage = InputMode.KeyboardPage.NUMERIC;
                baseLetterPage = InputMode.KeyboardPage.NUMERIC;
                break;
            case PHONE:
                keyboardPage = InputMode.KeyboardPage.PHONE;
                baseLetterPage = InputMode.KeyboardPage.PHONE;
                break;
            case DATETIME:
                keyboardPage = InputMode.KeyboardPage.DATETIME;
                baseLetterPage = InputMode.KeyboardPage.DATETIME;
                break;
            default:
                keyboardPage = InputMode.KeyboardPage.QUICK_QWERTY;
                baseLetterPage = InputMode.KeyboardPage.QUICK_QWERTY;
                break;
        }
    }

    public void onReset() {
        clearComposingState();
        shiftState = InputMode.ShiftState.OFF;
    }

    public ActionResult onLetterKey(char lowerLetter) {
        if(suggesting()) clearComposingState();
        char base = Character.toLowerCase(lowerLetter);
        boolean upper =
                shiftState == InputMode.ShiftState.ONCE
                        || shiftState == InputMode.ShiftState.LOCKED;
        char typed = upper ? Character.toUpperCase(base) : base;
        if (shiftState == InputMode.ShiftState.ONCE) {
            shiftState = InputMode.ShiftState.OFF;
        }
        candidateGridExpanded = false;

        if (keyboardPage != InputMode.KeyboardPage.QUICK_QWERTY
                || !isQuickModeAllowed()
                || isPasswordMode()) {
            clearComposingState();
            return ActionResult.commit(String.valueOf(typed));
        }

        if (upper) {
            String literal = rawComposing.toString() + typed;
            clearComposingState();
            latinWordActive = true;
            return ActionResult.commit(literal);
        }
        rawComposing.append(typed);
        refreshCandidates();
        return ActionResult.composing(getComposingDisplay());
    }

    public ActionResult onCandidateTap(int index) {
        if (index < 0 || index >= candidates.size()) {
            return ActionResult.none();
        }
        String picked = candidates.get(index);
        boolean literal = rawComposing.length() == 1 && rawComposing.toString().equalsIgnoreCase(picked);
        boolean suggest = !literal && !suggesting() && !isPasswordMode() && isQuickModeAllowed();
        clearComposingState();
        if (suggest) candidates = associations.lookup(picked);
        return ActionResult.commit(picked);
    }

    public ActionResult onRawEnglishChipTap() {
        if (rawComposing.length() == 0) {
            return ActionResult.none();
        }
        String raw = rawComposing.toString();
        clearComposingState();
        return ActionResult.commit(raw);
    }

    public static final int PAGE_SIZE = 9;
    private int page;

    public int pageCount() { return (candidates.size() + PAGE_SIZE - 1) / PAGE_SIZE; }
    public int pageStart() { return page * PAGE_SIZE; }

    public void turnPage(int direction) {
        int count = pageCount();
        if (count > 0) page = Math.floorMod(page + direction, count);
    }

    public ActionResult pickSlot(int slot) {
        if (slot < 0 || slot >= PAGE_SIZE) return ActionResult.none();
        return onCandidateTap(pageStart() + slot);
    }

    public ActionResult onSpaceKey() {
        if(suggesting()){turnPage(1);return ActionResult.none();}
        if (rawComposing.length() == 0) {
            latinWordActive = false;
            return ActionResult.commit(" ");
        }
        if (!candidates.isEmpty()) {
            turnPage(1);
            return ActionResult.none();
        }
        String commit = rawComposing.toString() + " ";
        clearComposingState();
        return ActionResult.commit(commit);
    }

    public ActionResult onBackspaceKey() {
        if(suggesting()){clearComposingState();return ActionResult.none();}
        if (rawComposing.length() == 0) {
            latinWordActive = false;
            candidateGridExpanded = false;
            return ActionResult.backspace();
        }
        rawComposing.deleteCharAt(rawComposing.length() - 1);
        if (rawComposing.length() == 0) {
            latinWordActive = false;
            candidates = Collections.emptyList();
            candidateGridExpanded = false;
            return ActionResult.clearComposing();
        }
        refreshCandidates();
        return ActionResult.composing(getComposingDisplay());
    }

    public ActionResult onEnterKey() {
        if(suggesting()) clearComposingState();
        if (rawComposing.length() == 0) {
            latinWordActive = false;
            return ActionResult.enter();
        }
        String raw = rawComposing.toString();
        clearComposingState();
        return ActionResult.commit(raw);
    }

    public void onShiftKey() {
        if(suggesting()) clearComposingState();
        if (keyboardPage == InputMode.KeyboardPage.SYMBOLS_1) {
            keyboardPage = InputMode.KeyboardPage.SYMBOLS_2;
            return;
        }
        if (keyboardPage == InputMode.KeyboardPage.SYMBOLS_2) {
            keyboardPage = InputMode.KeyboardPage.SYMBOLS_1;
            return;
        }
        if (keyboardPage == InputMode.KeyboardPage.QUICK_QWERTY
                || keyboardPage == InputMode.KeyboardPage.RAW_QWERTY) {
            switch (shiftState) {
                case OFF:
                    shiftState = InputMode.ShiftState.ONCE;
                    break;
                case ONCE:
                    shiftState = InputMode.ShiftState.LOCKED;
                    break;
                case LOCKED:
                default:
                    shiftState = InputMode.ShiftState.OFF;
                    break;
            }
        }
    }

    public ActionResult onSymbolKey(String symbol) {
        if(suggesting()) clearComposingState();
        if (symbol == null || symbol.isEmpty()) {
            return ActionResult.none();
        }
        boolean isDigit = symbol.length() == 1 && symbol.charAt(0) >= '0' && symbol.charAt(0) <= '9';
        boolean isLatinJoiner = "'".equals(symbol) || "-".equals(symbol) || "_".equals(symbol)
                || ".".equals(symbol) || "@".equals(symbol) || isDigit;
        if (rawComposing.length() > 0) {
            String raw = rawComposing.toString();
            boolean inEnglish = latinWordActive || raw.length() >= 3;
            boolean keepRaw = (inEnglish && isLatinJoiner)
                    || "_".equals(symbol)
                    || ("'".equals(symbol) && CONTRACTION_STEMS.contains(raw))
                    || ("-".equals(symbol) && HYPHEN_STEMS.contains(raw));
            String prefix = (keepRaw || candidates.isEmpty()) ? raw : candidates.get(pageStart());
            clearComposingState();
            if (keepRaw) {
                latinWordActive = true;
            }
            return ActionResult.commit(prefix + symbol);
        }
        if (!(latinWordActive && isLatinJoiner)) {
            latinWordActive = false;
        }
        return ActionResult.commit(symbol);
    }

    public void onToggleSymbols() {
        if(suggesting()) clearComposingState();
        candidateGridExpanded = false;
        if (keyboardPage == InputMode.KeyboardPage.SYMBOLS_1
                || keyboardPage == InputMode.KeyboardPage.SYMBOLS_2) {
            keyboardPage = baseLetterPage;
            refreshCandidates();
        } else if (keyboardPage == InputMode.KeyboardPage.QUICK_QWERTY
                || keyboardPage == InputMode.KeyboardPage.RAW_QWERTY) {
            baseLetterPage = keyboardPage;
            keyboardPage = InputMode.KeyboardPage.SYMBOLS_1;
        }
    }

    public ActionResult onToggleLanguage() {
        if(suggesting()) clearComposingState();
        if (!isQuickModeAllowed()) {
            return ActionResult.none();
        }
        candidateGridExpanded = false;
        InputMode.KeyboardPage activeLetterPage =
                (keyboardPage == InputMode.KeyboardPage.SYMBOLS_1
                                || keyboardPage == InputMode.KeyboardPage.SYMBOLS_2)
                        ? baseLetterPage
                        : keyboardPage;

        if (activeLetterPage == InputMode.KeyboardPage.QUICK_QWERTY) {
            baseLetterPage = InputMode.KeyboardPage.RAW_QWERTY;
            keyboardPage = InputMode.KeyboardPage.RAW_QWERTY;
            if (rawComposing.length() > 0) {
                String raw = rawComposing.toString();
                clearComposingState();
                return ActionResult.commit(raw);
            }
            return ActionResult.none();
        }

        baseLetterPage = InputMode.KeyboardPage.QUICK_QWERTY;
        keyboardPage = InputMode.KeyboardPage.QUICK_QWERTY;
        return ActionResult.none();
    }

    public void onToggleExpandGrid() {
        if (candidates.isEmpty()) {
            candidateGridExpanded = false;
            return;
        }
        candidateGridExpanded = !candidateGridExpanded;
    }

    public InputMode.FieldProfile getFieldProfile() {
        return fieldProfile;
    }

    public InputMode.KeyboardPage getKeyboardPage() {
        return keyboardPage;
    }

    public InputMode.ShiftState getShiftState() {
        return shiftState;
    }

    public String getRawComposing() {
        return rawComposing.toString();
    }

    public String getComposingDisplay() {
        // Editors can finalize a composing span without calling the IME first.
        return rawComposing.toString();
    }

    public List<String> getCandidates() {
        return candidates;
    }

    public boolean hasRawEnglishChip() {
        return rawComposing.length() > 0 && !isPasswordMode();
    }

    public boolean isCandidateGridExpanded() {
        return candidateGridExpanded;
    }

    public boolean isPasswordMode() {
        return fieldProfile.isPassword();
    }

    public boolean isQuickModeAllowed() {
        return fieldProfile.allowsQuickMode();
    }

    // Finalizing a code for cursor movement must not change the active keyboard.
    void clearComposingState() {
        page = 0;
        rawComposing.setLength(0);
        latinWordActive = false;
        candidates = Collections.emptyList();
        candidateGridExpanded = false;
    }

    private void refreshCandidates() {
        page = 0;
        if (rawComposing.length() == 0
                || latinWordActive
                || baseLetterPage != InputMode.KeyboardPage.QUICK_QWERTY
                || !isQuickModeAllowed()
                || isPasswordMode()) {
            candidates = Collections.emptyList();
            candidateGridExpanded = false;
            return;
        }
        if (!isAllLowerAscii(rawComposing)) {
            candidates = Collections.emptyList();
            candidateGridExpanded = false;
            return;
        }
        String raw = rawComposing.toString();
        candidates = dictionary.lookup(raw);
        if (raw.length() == 1) {
            List<String> options = new java.util.ArrayList<>(candidates);
            options.add(raw);
            options.add(raw.toUpperCase(java.util.Locale.ROOT));
            candidates = Collections.unmodifiableList(options);
        }
        if (candidates.isEmpty()) {
            candidateGridExpanded = false;
        }
    }

    private static boolean isAllLowerAscii(CharSequence seq) {
        for (int i = 0; i < seq.length(); i++) {
            char c = seq.charAt(i);
            if (c < 'a' || c > 'z') {
                return false;
            }
        }
        return true;
    }
}
