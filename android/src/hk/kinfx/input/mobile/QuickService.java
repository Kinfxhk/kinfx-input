package hk.kinfx.input.mobile;

import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.StateListDrawable;
import android.inputmethodservice.InputMethodService;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputConnection;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.io.IOException;
import java.io.InputStream;
import java.util.Collections;
import java.util.List;

public final class QuickService extends InputMethodService {
    private static final String DICT_ASSET_NAME = "kinfx_quick.dict.yaml";
    private static final long BACKSPACE_INITIAL_DELAY_MS = 400L;
    private static final long BACKSPACE_REPEAT_INTERVAL_MS = 55L;

    private static final String[] SYMBOLS_1_ROW_1 = {
        "1", "2", "3", "4", "5", "6", "7", "8", "9", "0"
    };
    private static final String[] SYMBOLS_1_ROW_2 = {
        "@", "#", "$", "%", "&", "-", "+", "(", ")", "/"
    };
    private static final String[] SYMBOLS_1_ROW_3 = {
        "*", "\"", "'", ":", ";", "!", "?"
    };

    private static final String[] SYMBOLS_2_ROW_1 = {
        "~", "`", "|", "\\", "{", "}", "[", "]", "<", ">"
    };
    private static final String[] SYMBOLS_2_ROW_2 = {
        "^", "_", "=", "+", "\u00A3", "\u20AC", "\u00A5", "\u00A2", "\u00B0", "\u2022"
    };
    private static final String[] SYMBOLS_2_ROW_3 = {
        "\u300C", "\u300D", "\uFF08", "\uFF09", "\u3001", "\uFF1F", "\uFF01"
    };

    private final QuickImeEngine engine = new QuickImeEngine(QuickDictionary.empty());
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private volatile boolean destroyed = false;
    private boolean dictLoadStarted = false;

    private boolean darkTheme;
    private boolean landscape;
    private int keyRowHeightPx;
    private int rowGapPx;
    private int keyGapPx;
    private int bodyPadVPx;
    private int bodyPadHPx;
    private int keyRadiusPx;

    private int colorSurface;
    private int colorStripBg;
    private int colorDivider, navigationSurface;
    private int colorKeyBg;
    private int colorKeyPressed;
    private int colorFuncKeyBg;
    private int colorFuncKeyPressed;
    private int colorAccent;
    private int colorAccentPressed;
    private int colorAccentSoft;
    private int colorTextPrimary;
    private int colorTextSecondary;
    private int colorTextOnAccent;

    private LinearLayout rootView;
    private TextView spaceKey, enterKey;
    private String enterCaption;
    private View divider;
    private boolean hints, controlsLeft;
    private String spaceCaption;
    private final TextView[] slots = new TextView[QuickImeEngine.PAGE_SIZE];
    private LinearLayout candidateRow;
    private FrameLayout bodyHost;
    private LinearLayout keyboardBody;
    private ScrollView expandedGridScroll;
    private LinearLayout expandedGridContainer;

    private InputMode.KeyboardPage renderedPage;
    private InputMode.ShiftState renderedShift;
    private boolean renderedQuickAllowed;
    private boolean renderedPasswordMode;
    private int renderedImeAction = -1;

    private boolean numberRow, optionsOpen;
    private LinearLayout settingsPanel;
    private static final String[] THEMES={"跟隨系統","靛夜","櫻花","松林","iOS 淺色","iOS 深色","Terminal","Nord","Solar"};
    private float deleteStart;
    private int deleteSpeed = 1;
    private boolean backspaceHeld = false;
    private final Runnable backspaceRepeatRunnable =
            new Runnable() {
                @Override
                public void run() {
                    if (!backspaceHeld || destroyed) {
                        return;
                    }
                    handleBackspaceOnce();
                    mainHandler.postDelayed(this, BACKSPACE_REPEAT_INTERVAL_MS / deleteSpeed);
                }
            };

    @Override
    public void onCreate() {
        super.onCreate();
        destroyed = false;
        startDictionaryLoadIfNeeded();
    }

    @Override
    public void onDestroy() {
        destroyed = true;
        cancelHold();
        cancelBackspaceRepeat();
        super.onDestroy();
    }

    @Override
    public boolean onEvaluateFullscreenMode() {
        return false;
    }

    @Override
    public View onCreateInputView() {
        cancelHold();
        cancelBackspaceRepeat();
        settingsPanel=null; optionsOpen=false;
        emojiBody = emojiBar = null;
        emojiOpen = false;
        resolveMetricsAndPalette();

        rootView = new LinearLayout(this) {
            private final GradientDrawable inset = new GradientDrawable();
            @Override protected void onDraw(android.graphics.Canvas canvas) {
                super.onDraw(canvas);
                if (navigationSurface == colorSurface || getPaddingBottom() == 0) return;
                inset.setOrientation(GradientDrawable.Orientation.TOP_BOTTOM);
                inset.setColors(new int[]{colorSurface, navigationSurface, navigationSurface});
                inset.setBounds(0, getHeight()-getPaddingBottom(), getWidth(), getHeight());
                inset.draw(canvas);
            }
            @Override public boolean dispatchTouchEvent(MotionEvent ev) {
                // Extend the candidate strip into the padding above the first row.
                if (ev.getActionMasked() == MotionEvent.ACTION_DOWN && !emojiOpen && !optionsOpen
                        && !engine.isCandidateGridExpanded() && !engine.getCandidates().isEmpty()
                        && ev.getY() >= candidateRow.getBottom() && ev.getY() < candidateRow.getBottom()+dp(3)) {
                    MotionEvent down = MotionEvent.obtain(ev);
                    down.setLocation(ev.getX(),candidateRow.getBottom()-1);
                    try { return super.dispatchTouchEvent(down); } finally { down.recycle(); }
                }
                // Batch a deferred tap with the next key. Otherwise the editor may
                // report a stale selection between the commit and new composition.
                boolean overlap = ev.getActionMasked() == MotionEvent.ACTION_POINTER_DOWN
                        && ((activeHold != null && !activeHold.held) || stripTouch != null);
                if (!overlap) return super.dispatchTouchEvent(ev);
                InputConnection ic = getCurrentInputConnection();
                if (ic != null) ic.beginBatchEdit();
                try {
                    if (activeHold != null && !activeHold.held) {
                        TextView previous = activeHold.key;
                        cancelHold();
                        previous.performClick();
                    }
                    if (stripTouch != null) stripTouch.finish();
                    return super.dispatchTouchEvent(ev);
                } finally {
                    if (ic != null) ic.endBatchEdit();
                }
            }
        };
        rootView.setOrientation(LinearLayout.VERTICAL);
        rootView.setBackgroundColor(colorSurface);
        rootView.setLayoutParams(
                new ViewGroup.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        // Some IME hosts consume the navigation inset before dispatch to children.
        rootView.setPadding(0, 0, 0, bottomClearance(null));
        rootView.setOnApplyWindowInsetsListener(
                new View.OnApplyWindowInsetsListener() {
                    @Override
                    public WindowInsets onApplyWindowInsets(View v, WindowInsets insets) {
                        int bottom = bottomClearance(insets);
                        v.setPadding(0, 0, 0, bottom);
                        return insets;
                    }
                });

        candidateRow = new LinearLayout(this) {
            private final GradientDrawable hint = new GradientDrawable();
            @Override protected void onDraw(android.graphics.Canvas canvas) {
                super.onDraw(canvas);
                if (engine.pageCount() <= 1 || engine.isCandidateGridExpanded()) return;
                int tint = (darkTheme ? colorTextSecondary : colorAccent) & 0xffffff;
                hint.setOrientation(GradientDrawable.Orientation.RIGHT_LEFT);
                hint.setColors(new int[]{0x21000000 | tint, 0x11000000 | tint, tint});
                hint.setBounds(getWidth()*2/3, 0, getWidth(), getHeight());
                hint.draw(canvas);
            }
        };
        candidateRow.setBackgroundColor(colorStripBg);
        candidateRow.setBaselineAligned(false);
        for (int i = 0; i < slots.length; i++) {
            final int slot = i;
            TextView key = new TextView(this);
            key.setGravity(Gravity.CENTER);
            key.setTextSize(TypedValue.COMPLEX_UNIT_DIP, landscape ? 18 : 20);
            key.setTextColor(colorTextPrimary);
            key.setSingleLine();
            key.setBackground(makeRoundedSelector(Color.TRANSPARENT, colorKeyPressed, dp(6)));
            key.setOnClickListener(view -> selectSlot(slot));
            key.setOnTouchListener(new StripTouch(key));
            candidateRow.addView(key, new LinearLayout.LayoutParams(0, -1, 1));
            slots[i] = key;
        }
        rootView.addView(candidateRow, -1, dp(landscape ? 36 : 42));

        // Subtle 1px divider
        divider = new View(this);
        divider.setBackgroundColor(colorDivider);
        rootView.addView(
                divider,
                new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 1));

        // Fixed-height host so expanded candidate grid replaces keyboard with zero added height
        int bodyHeightPx = (4 * keyRowHeightPx) + (3 * rowGapPx) + (2 * bodyPadVPx);
        bodyHost = new FrameLayout(this);
        bodyHost.setLayoutParams(
                new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, bodyHeightPx));

        keyboardBody = new LinearLayout(this) {
            @Override public boolean dispatchTouchEvent(MotionEvent e) {
                int action = e.getActionMasked();
                if (action != MotionEvent.ACTION_DOWN && action != MotionEvent.ACTION_POINTER_DOWN)
                    return super.dispatchTouchEvent(e);
                int index = e.getActionIndex();
                View key = nearestLetter(this, e.getX(index), e.getY(index));
                if (key == null) return super.dispatchTouchEvent(e);
                // Retarget only the new pointer, never the other thumb's held key.
                int n = e.getPointerCount();
                MotionEvent.PointerProperties[] props = new MotionEvent.PointerProperties[n];
                MotionEvent.PointerCoords[] coords = new MotionEvent.PointerCoords[n];
                for (int i = 0; i < n; i++) {
                    e.getPointerProperties(i, props[i] = new MotionEvent.PointerProperties());
                    e.getPointerCoords(i, coords[i] = new MotionEvent.PointerCoords());
                }
                View row = (View) key.getParent();
                coords[index].x = row.getLeft() + key.getLeft() + key.getWidth()/2f;
                coords[index].y = row.getTop() + key.getTop() + key.getHeight()/2f;
                MotionEvent snapped = MotionEvent.obtain(e.getDownTime(), e.getEventTime(),
                        e.getAction(), n, props, coords, e.getMetaState(), e.getButtonState(),
                        e.getXPrecision(), e.getYPrecision(), e.getDeviceId(), e.getEdgeFlags(),
                        e.getSource(), e.getFlags());
                try { return super.dispatchTouchEvent(snapped); }
                finally { snapped.recycle(); }
            }
        };
        keyboardBody.setOrientation(LinearLayout.VERTICAL);
        keyboardBody.setPadding(bodyPadHPx, bodyPadVPx, bodyPadHPx, bodyPadVPx);
        bodyHost.addView(
                keyboardBody,
                new FrameLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        expandedGridScroll = new ScrollView(this);
        expandedGridScroll.setVerticalScrollBarEnabled(false);
        expandedGridScroll.setOverScrollMode(View.OVER_SCROLL_NEVER);
        expandedGridScroll.setBackgroundColor(colorSurface);
        expandedGridScroll.setVisibility(View.GONE);

        expandedGridContainer = new LinearLayout(this);
        expandedGridContainer.setOrientation(LinearLayout.VERTICAL);
        expandedGridScroll.setPadding(0, bodyPadVPx, 0, bodyPadVPx);
        expandedGridScroll.setClipToPadding(true);
        expandedGridContainer.setPadding(bodyPadHPx, 0, bodyPadHPx, 0);
        expandedGridScroll.addView(
                expandedGridContainer,
                new FrameLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        bodyHost.addView(
                expandedGridScroll,
                new FrameLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        rootView.addView(bodyHost);

        renderedPage = null;
        renderedShift = null;
        renderedImeAction = -1;
        refreshUi();
        return rootView;
    }

    // The editor already holds the raw code. Finalize its span without inserting
    // a second copy or replacing a selection at a newly moved cursor.
    private void finishPendingCode() {
        if (engine.getRawComposing().isEmpty()) return;
        InputConnection connection = getCurrentInputConnection();
        if (connection != null) connection.finishComposingText();
        engine.clearComposingState();
    }

    @Override
    public void onStartInput(EditorInfo attribute, boolean restarting) {
        if (restarting) finishPendingCode();
        super.onStartInput(attribute, restarting);
        emojiOpen = false;
        cancelHold();
        cancelBackspaceRepeat();
        int inputType = (attribute != null) ? attribute.inputType : 0;
        engine.onStartInput(inputType);
        refreshUi();
    }

    @Override
    public void onStartInputView(EditorInfo info, boolean restarting) {
        super.onStartInputView(info, restarting);
        optionsOpen = false;
        numberRow = getSharedPreferences("keyboard", MODE_PRIVATE).getBoolean("numberRow", false);
        renderedPage = null;
        cancelHold();
        cancelBackspaceRepeat();
        if (info != null) {
            InputMode.FieldProfile expected = InputMode.classify(info.inputType);
            if (!restarting || expected != engine.getFieldProfile()) {
                engine.onStartInput(info.inputType);
            }
        }
        refreshUi();
    }

    @Override
    public void onFinishInput() {
        finishPendingCode();
        super.onFinishInput();
        emojiOpen = false;
        cancelHold();
        cancelBackspaceRepeat();
        engine.onReset();
        refreshUi();
    }

    @Override
    public void onFinishInputView(boolean finishingInput) {
        finishPendingCode();
        super.onFinishInputView(finishingInput);
        emojiOpen = false;
        cancelHold();
        cancelBackspaceRepeat();
        engine.onReset();
        refreshUi();
    }

    @Override
    public void onUpdateSelection(
            int oldSelStart,
            int oldSelEnd,
            int newSelStart,
            int newSelEnd,
            int candidatesStart,
            int candidatesEnd) {
        super.onUpdateSelection(
                oldSelStart, oldSelEnd, newSelStart, newSelEnd, candidatesStart, candidatesEnd);
        if (!engine.getRawComposing().isEmpty()
                && (newSelStart != candidatesEnd || newSelEnd != candidatesEnd)) {
            finishPendingCode();
            refreshUi();
        }
    }

    private void startDictionaryLoadIfNeeded() {
        if (dictLoadStarted) {
            return;
        }
        dictLoadStarted = true;
        Thread loader =
                new Thread(
                        new Runnable() {
                            @Override
                            public void run() {
                                QuickDictionary loaded = QuickDictionary.empty();
                                try (InputStream in = getAssets().open(DICT_ASSET_NAME)) {
                                    loaded = QuickDictionary.load(in);
                                } catch (IOException ignored) {
                                    // Keep empty dictionary silently; no logging or network fallback
                                }
                                final QuickDictionary dict = loaded;
                                Associations loadedAssoc=new Associations();
                                try (InputStream input=getAssets().open("kinfx_assoc.dict.yaml")) {
                                    loadedAssoc=Associations.load(input);
                                } catch(IOException ignored) { /* keep normal typing available */ }
                                final Associations assoc=loadedAssoc;
                                mainHandler.post(
                                        new Runnable() {
                                            @Override
                                            public void run() {
                                                if (destroyed) {
                                                    return;
                                                }
                                                engine.setAssociations(assoc);
                                                engine.setDictionary(dict);
                                                refreshUi();
                                            }
                                        });
                            }
                        },
                        "kinfx-dict-loader");
        loader.start();
    }

    private void resolveMetricsAndPalette() {
        Configuration cfg = getResources().getConfiguration();
        darkTheme = (cfg.uiMode & Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES;
        landscape = cfg.orientation == Configuration.ORIENTATION_LANDSCAPE;

        keyRowHeightPx = dp(landscape ? 36 : 44);
        rowGapPx = dp(4);
        keyGapPx = dp(landscape ? 4 : 4);
        bodyPadVPx = dp(landscape ? 4 : 6);
        bodyPadHPx = dp(4);
        keyRadiusPx = dp(9);

        int theme=getSharedPreferences("keyboard", MODE_PRIVATE).getInt("theme",0);
        if (theme!=0) darkTheme=theme!=2 && theme!=4 && theme!=8;
        controlsLeft=getSharedPreferences("keyboard", MODE_PRIVATE).getBoolean("controlsLeft",false);
        hints=getSharedPreferences("keyboard", MODE_PRIVATE).getBoolean("bilingualKeycaps",true);
        if (darkTheme) {
            colorSurface = Color.rgb(24, 26, 30);
            colorStripBg = Color.rgb(30, 33, 38);
            colorDivider = Color.rgb(48, 52, 60);
            colorKeyBg = Color.rgb(48, 52, 60);
            colorKeyPressed = Color.rgb(72, 78, 90);
            colorFuncKeyBg = Color.rgb(36, 40, 47);
            colorFuncKeyPressed = Color.rgb(60, 66, 76);
            colorAccent = Color.rgb(66, 133, 244);
            colorAccentPressed = Color.rgb(51, 103, 214);
            colorAccentSoft = Color.rgb(40, 58, 86);
            colorTextPrimary = Color.rgb(242, 244, 248);
            colorTextSecondary = Color.rgb(162, 170, 184);
            colorTextOnAccent = Color.WHITE;
        } else {
            colorSurface = Color.rgb(232, 235, 240);
            colorStripBg = Color.rgb(244, 246, 249);
            colorDivider = Color.rgb(212, 217, 224);
            colorKeyBg = Color.WHITE;
            colorKeyPressed = Color.rgb(214, 222, 234);
            colorFuncKeyBg = Color.rgb(208, 214, 223);
            colorFuncKeyPressed = Color.rgb(184, 193, 206);
            colorAccent = Color.rgb(37, 99, 235);
            colorAccentPressed = Color.rgb(29, 78, 216);
            colorAccentSoft = Color.rgb(219, 234, 254);
            colorTextPrimary = Color.rgb(22, 26, 32);
            colorTextSecondary = Color.rgb(100, 108, 122);
            colorTextOnAccent = Color.WHITE;
        }
        if (theme>0 && theme<THEMES.length) {
            int[][] colors={{},
                {0xff181934,0xff343657,0xff272945,0xff6145be,0xff423969,0xfff4f3ff,0xffc5c3e1},
                {0xfff3dfe7,0xfffff9fc,0xffe8c7d5,0xffa63364,0xfff7bcd8,0xff492037,0xff844960},
                {0xff122923,0xff24463c,0xff19372f,0xff32704e,0xff325e46,0xfff3fff6,0xffb3d3bc},
                {0xffd1d5db,0xffffffff,0xffadb3bc,0xff007aff,0xffe5efff,0xff111113,0xff575b61},
                {0xff242426,0xff555558,0xff38383b,0xff007aff,0xff343f50,0xffffffff,0xffe0e0e4},
                {0xff090e0d,0xff18231f,0xff223b31,0xff136740,0xff164832,0xffe2ffed,0xff76edac},
                {0xff222939,0xff36435b,0xff2b354b,0xff24577d,0xff234964,0xfff1f5ff,0xff97e5ff},
                {0xffe6dfca,0xfffff9e7,0xfff5edda,0xff006865,0xffc3e5da,0xff243d43,0xff985000}};
            int[] c=colors[theme];
            colorSurface=colorStripBg=c[0];colorKeyBg=c[1];colorFuncKeyBg=colorDivider=c[2];
            colorAccent=colorAccentPressed=c[3];colorAccentSoft=colorKeyPressed=colorFuncKeyPressed=c[4];
            colorTextPrimary=c[5];colorTextSecondary=c[6];
        }
        // Android 15 can force navigation icon contrast from the host, not the IME.
        // Blend only the inset, never the keys or candidate hit areas.
        boolean night = (cfg.uiMode & Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES;
        navigationSurface = night == darkTheme ? colorSurface : (night ? 0xff27282a : 0xffe8ebf0);
        android.view.Window window = getWindow() == null ? null : getWindow().getWindow();
        if (window != null) {
            window.setNavigationBarColor(navigationSurface);
            if (Build.VERSION.SDK_INT >= 29) window.setNavigationBarContrastEnforced(false);
            View decor = window.getDecorView();
            int light = View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR;
            int flags = decor.getSystemUiVisibility();
            decor.setSystemUiVisibility(night ? flags & ~light : flags | light);
        }
    }

    private TextView option(String name, View.OnClickListener action) {
        TextView v=new TextView(this);v.setText(name);v.setGravity(Gravity.CENTER);
        v.setTextSize(TypedValue.COMPLEX_UNIT_DIP,16);v.setTextColor(colorTextPrimary);
        v.setBackground(makeRoundedSelector(colorKeyBg,colorKeyPressed,keyRadiusPx));
        v.setOnClickListener(action);
        LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(0,-1,1f);
        lp.setMargins(dp(3),dp(2),dp(3),dp(2));v.setLayoutParams(lp);return v;
    }
    private void showSettings() {
        if(settingsPanel!=null) bodyHost.removeView(settingsPanel);
        optionsOpen=true; cancelHold();cancelBackspaceRepeat();
        candidateRow.setVisibility(View.INVISIBLE);keyboardBody.setVisibility(View.INVISIBLE);
        settingsPanel=new LinearLayout(this);settingsPanel.setOrientation(LinearLayout.VERTICAL);
        settingsPanel.setBackgroundColor(colorSurface);
        bodyHost.addView(settingsPanel,new FrameLayout.LayoutParams(-1,-1));
        android.content.SharedPreferences prefs=getSharedPreferences("keyboard",MODE_PRIVATE);
        settingsPanel.setPadding(dp(11),0,dp(11),0);
        LinearLayout[] lines=new LinearLayout[5];
        for(int i=0;i<lines.length;i++) {
            lines[i]=new LinearLayout(this);
            settingsPanel.addView(lines[i],new LinearLayout.LayoutParams(-1,0,1));
        }
        TextView title=option("功能鍵位置",null);title.setBackgroundColor(colorSurface);title.setClickable(false);
        title.setGravity(Gravity.START|Gravity.CENTER_VERTICAL);
        title.setSingleLine();
        title.setAutoSizeTextTypeUniformWithConfiguration(10,16,1,TypedValue.COMPLEX_UNIT_DIP);
        lines[0].addView(title);
        for (boolean left : new boolean[]{true,false}) {
            TextView side = option(left ? "置左" : "置右", v -> {
                controlsLeft = left;
                prefs.edit().putBoolean("controlsLeft",left).apply();
                showSettings();
            });
            side.setSelected(controlsLeft == left);
            if (side.isSelected()) {
                side.setTextColor(colorTextOnAccent);
                side.setBackground(makeRoundedSelector(colorAccent,colorAccentPressed,dp(10)));
            }
            lines[0].addView(side);
        }
        lines[0].addView(option("完成",v->{optionsOpen=false;renderedPage=null;refreshUi();}));
        TextView done=(TextView)lines[0].getChildAt(3);
        done.setGravity(Gravity.END|Gravity.CENTER_VERTICAL);done.setBackgroundColor(colorSurface);
        done.setTextColor(darkTheme?colorTextPrimary:colorAccent);
        android.widget.Switch toggle=new android.widget.Switch(this);
        toggle.setText("數字列");toggle.setTextColor(colorTextPrimary);toggle.setChecked(numberRow);
        toggle.setPadding(dp(3),0,dp(3),0);
        toggle.setOnCheckedChangeListener((v,on)->{numberRow=on;prefs.edit().putBoolean("numberRow",on).apply();});
        lines[1].addView(toggle,new LinearLayout.LayoutParams(0,-1,1));
        android.widget.Switch letters=new android.widget.Switch(this);
        letters.setText("英文提示"); letters.setTextColor(colorTextPrimary); letters.setChecked(hints);
        letters.setOnCheckedChangeListener((v,on)->{
            hints=on; prefs.edit().putBoolean("bilingualKeycaps",on).apply();
        });
        lines[1].addView(letters,new LinearLayout.LayoutParams(0,-1,1));
        for(int i=0;i<THEMES.length;i++) {
            final int t=KeyboardLayout.THEME_ORDER[i];
            boolean selected=prefs.getInt("theme",0)==t;
            TextView tile=option(THEMES[t],v->{
                prefs.edit().putInt("theme",t).apply();resolveMetricsAndPalette();
                rootView.setBackgroundColor(colorSurface);candidateRow.setBackgroundColor(colorStripBg);
                divider.setBackgroundColor(colorDivider);
                expandedGridScroll.setBackgroundColor(colorSurface);
                for(TextView slot:slots){slot.setTextColor(colorTextPrimary);slot.setBackground(makeRoundedSelector(Color.TRANSPARENT,colorKeyPressed,dp(6)));}
                if(emojiBody!=null){bodyHost.removeView(emojiBody);rootView.removeView(emojiBar);emojiBody=emojiBar=null;}
                showSettings();
            });
            int[] swatches={colorKeyBg,0xff343657,0xfffff9fc,0xff24463c,0xffffffff,0xff555558,0xff18231f,0xff36435b,0xfffff9e7};
            int[] ink={colorTextPrimary,0xfff4f3ff,0xff492037,0xfff3fff6,0xff111113,0xffffffff,0xffe2ffed,0xfff1f5ff,0xff243d43};
            tile.setTextColor(ink[t]);tile.setTextSize(TypedValue.COMPLEX_UNIT_DIP,14);
            tile.setSingleLine();tile.setAutoSizeTextTypeUniformWithConfiguration(10,14,1,TypedValue.COMPLEX_UNIT_DIP);
            tile.setPadding(dp(7),0,dp(7),0);tile.setSelected(selected);
            tile.setGravity(Gravity.START|Gravity.CENTER_VERTICAL);
            android.graphics.drawable.GradientDrawable bg=new android.graphics.drawable.GradientDrawable();
            bg.setColor(swatches[t]);bg.setCornerRadius(dp(10));
            if(selected) bg.setStroke(dp(2),darkTheme?colorTextPrimary:colorAccent);
            tile.setBackground(bg);
            android.graphics.drawable.GradientDrawable dot=new android.graphics.drawable.GradientDrawable();
            dot.setShape(android.graphics.drawable.GradientDrawable.OVAL);dot.setSize(dp(13),dp(13));
            dot.setStroke(dp(1),ink[t]);dot.setColor(selected?ink[t]:Color.TRANSPARENT);
            tile.setCompoundDrawablesRelativeWithIntrinsicBounds(null,null,dot,null);
            lines[2+i/3].addView(tile);
        }
    }

    private void refreshUi() {
        if (rootView == null) {
            return;
        }
        if(optionsOpen) return;
        if(settingsPanel!=null){bodyHost.removeView(settingsPanel);settingsPanel=null;}
        if (emojiOpen && engine.isQuickModeAllowed() && !engine.isPasswordMode()) {
            renderEmoji();
            return;
        }
        if (emojiBody != null) {
            emojiBody.setVisibility(View.GONE);
            emojiBar.setVisibility(View.GONE);
        }
        candidateRow.setVisibility(View.VISIBLE);
        renderExpandedOrKeyboard();
        renderCandidateStrip();
    }

    private void renderCandidateStrip() {
        candidateRow.invalidate();
        List<String> list = engine.getCandidates();
        int start = engine.pageStart();
        for (int i = 0; i < slots.length; i++) {
            String value = start + i < list.size() ? list.get(start + i) : "";
            int control=KeyboardLayout.control(engine.idle(),engine.isPasswordMode(),i,controlsLeft);
            if(control==1)value="⚙";
            if(control==2)value="⌄";
            boolean highlight = i == 0 && !list.isEmpty();
            if (slots[i].isSelected() != highlight) {
                slots[i].setSelected(highlight);
                slots[i].setBackground(makeRoundedSelector(highlight ? colorAccentSoft
                        : Color.TRANSPARENT, colorKeyPressed, dp(8)));
            }
            slots[i].setContentDescription(value.equals("⚙") ? "鍵盤設定" : value.equals("⌄") ? "收起鍵盤" : null);
            if (!value.contentEquals(slots[i].getText())) slots[i].setText(value);
        }
        if (enterKey != null) {
            String raw = engine.getRawComposing();
            enterKey.setText(raw.isEmpty() ? enterCaption : raw.length() > 4 ? "abc" : raw);
        }
        if (spaceKey != null && (activeHold == null || !activeHold.held)) {
            String caption = list.isEmpty() ? spaceCaption : (engine.suggesting() ? "關聯 · " : "換頁 · ")
                    + (1 + start / slots.length) + "/" + engine.pageCount();
            if (!caption.contentEquals(spaceKey.getText())) spaceKey.setText(caption);
        }
    }

    private void selectSlot(int index) {
        if(engine.idle()) {
            int control=KeyboardLayout.control(true,engine.isPasswordMode(),index,controlsLeft);
            if(control==1) showSettings();
            if(control==2) requestHideSelf(0);
            return;
        }
        int count=engine.getCandidates().size()-engine.pageStart();
        applyAction(engine.pickSlot(Associations.nearest(index,count)));
        refreshUi();
    }

    private StripTouch stripTouch;
    private final class StripTouch implements View.OnTouchListener {
        final TextView key;
        float x, y, dx, dy;
        boolean dragged;
        StripTouch(TextView key) { this.key = key; }
        @Override public boolean onTouch(View v, MotionEvent event) {
            int action = event.getActionMasked();
            if (action == MotionEvent.ACTION_DOWN) {
                stripTouch = this;
                x = event.getRawX();
                y = event.getRawY();
                dx = dy = 0; dragged=false;
                key.setPressed(true);
            } else if (stripTouch == this) {
                dx = event.getRawX() - x;
                dy = event.getRawY() - y;
                dragged=!KeyboardLayout.tap(dragged,dx,dy,dp(30));
                if (action == MotionEvent.ACTION_CANCEL) cancel();
                if (action == MotionEvent.ACTION_UP) finish();
            }
            return true;
        }
        void cancel() {
            stripTouch = null;
            key.setPressed(false);
        }
        void finish() {
            cancel();
            if (Math.abs(dy) >= dp(30) && Math.abs(dy) > Math.abs(dx)) {
                if ((dy < 0) != engine.isCandidateGridExpanded()) engine.onToggleExpandGrid();
            } else if (Math.abs(dx) >= dp(30)) {
                engine.turnPage(dx < 0 ? 1 : -1);
            } else {
                if(!dragged) key.performClick();
                return;
            }
            refreshUi();
        }
    }

    private void renderExpandedOrKeyboard() {
        boolean expanded =
                engine.isCandidateGridExpanded()
                        && !engine.isPasswordMode()
                        && !engine.getCandidates().isEmpty();

        if (expanded) {
            cancelBackspaceRepeat();
            keyboardBody.setVisibility(View.INVISIBLE);
            expandedGridScroll.setVisibility(View.VISIBLE);
            populateExpandedGrid(engine.getCandidates());
            return;
        }

        expandedGridScroll.setVisibility(View.GONE);
        keyboardBody.setVisibility(View.VISIBLE);

        InputMode.KeyboardPage page = engine.getKeyboardPage();
        InputMode.ShiftState shift = engine.getShiftState();
        boolean quickAllowed = engine.isQuickModeAllowed();
        boolean passwordMode = engine.isPasswordMode();
        int imeAction = currentImeAction();

        if (page != renderedPage
                || shift != renderedShift
                || quickAllowed != renderedQuickAllowed
                || passwordMode != renderedPasswordMode
                || imeAction != renderedImeAction) {
            renderedPage = page;
            renderedShift = shift;
            renderedQuickAllowed = quickAllowed;
            renderedPasswordMode = passwordMode;
            renderedImeAction = imeAction;
            rebuildKeyboardRows(page, shift, quickAllowed, passwordMode, imeAction);
        }
    }

    private void populateExpandedGrid(List<String> candidates) {
        expandedGridContainer.removeAllViews();
        int cols = QuickImeEngine.PAGE_SIZE;
        int cellHeight = keyRowHeightPx;
        int cellGap = dp(4);
        int count = candidates.size();

        for (int start = 0; start < count; start += cols) {
            LinearLayout row = new LinearLayout(this);
            row.setOrientation(LinearLayout.HORIZONTAL);
            row.setBaselineAligned(false);
            LinearLayout.LayoutParams rowLp =
                    new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, cellHeight);
            if (start > 0) {
                rowLp.topMargin = rowGapPx;
            }
            row.setLayoutParams(rowLp);

            for (int c = 0; c < cols; c++) {
                final int idx = start + c;
                if (idx < count) {
                    TextView cell = new TextView(this);
                    cell.setText(candidates.get(idx));
                    cell.setTextSize(TypedValue.COMPLEX_UNIT_DIP, 19);
                    cell.setTextColor(colorTextPrimary);
                    cell.setGravity(Gravity.CENTER);
                    cell.setSingleLine(true);
                    cell.setBackground(
                            makeRoundedSelector(colorKeyBg, colorKeyPressed, keyRadiusPx));
                    LinearLayout.LayoutParams cellLp =
                            new LinearLayout.LayoutParams(
                                    0, ViewGroup.LayoutParams.MATCH_PARENT, 1f);
                    if (c > 0) {
                        cellLp.leftMargin = cellGap;
                    }
                    cell.setLayoutParams(cellLp);
                    cell.setOnClickListener(
                            new View.OnClickListener() {
                                @Override
                                public void onClick(View v) {
                                    applyAction(engine.onCandidateTap(idx));
                                    refreshUi();
                                }
                            });
                    row.addView(cell);
                } else {
                    View spacer = new View(this);
                    LinearLayout.LayoutParams spacerLp =
                            new LinearLayout.LayoutParams(
                                    0, ViewGroup.LayoutParams.MATCH_PARENT, 1f);
                    if (c > 0) {
                        spacerLp.leftMargin = cellGap;
                    }
                    spacer.setLayoutParams(spacerLp);
                    row.addView(spacer);
                }
            }
            expandedGridContainer.addView(row);
        }
        expandedGridScroll.scrollTo(0, (engine.pageStart() / cols) * (cellHeight + rowGapPx));
    }

    private void rebuildKeyboardRows(
            InputMode.KeyboardPage page,
            InputMode.ShiftState shift,
            boolean quickAllowed,
            boolean passwordMode,
            int imeAction) {
        cancelBackspaceRepeat();
        spaceKey = enterKey = null;
        keyboardBody.removeAllViews();

        optionsOpen = false;
        boolean extra = numberRow && (page == InputMode.KeyboardPage.QUICK_QWERTY || page == InputMode.KeyboardPage.RAW_QWERTY);
        ViewGroup.LayoutParams dimensions = bodyHost.getLayoutParams();
        dimensions.height = KeyboardLayout.height(extra,keyRowHeightPx,rowGapPx,bodyPadVPx);
        bodyHost.setLayoutParams(dimensions);
        switch (page) {
            case QUICK_QWERTY:
                buildQwertyRows(true, shift, quickAllowed, passwordMode, imeAction);
                break;
            case RAW_QWERTY:
                buildQwertyRows(false, shift, quickAllowed, passwordMode, imeAction);
                break;
            case SYMBOLS_1:
                buildSymbolsRows(false, imeAction);
                break;
            case SYMBOLS_2:
                buildSymbolsRows(true, imeAction);
                break;
            case NUMERIC:
                buildPadRows(
                        new String[][] {
                            {"1", "2", "3", "-"},
                            {"4", "5", "6", ","},
                            {"7", "8", "9", null},
                            {".", "0", " ", null}
                        },
                        imeAction);
                break;
            case PHONE:
                buildPadRows(
                        new String[][] {
                            {"1", "2", "3", "+"},
                            {"4", "5", "6", "-"},
                            {"7", "8", "9", null},
                            {"*", "0", "#", null}
                        },
                        imeAction);
                break;
            case DATETIME:
                buildPadRows(
                        new String[][] {
                            {"1", "2", "3", "/"},
                            {"4", "5", "6", "-"},
                            {"7", "8", "9", null},
                            {":", "0", " ", null}
                        },
                        imeAction);
                break;
            default:
                buildQwertyRows(true, shift, quickAllowed, passwordMode, imeAction);
                break;
        }
    }

    private void buildQwertyRows(
            boolean showRadicals,
            InputMode.ShiftState shift,
            boolean quickAllowed,
            boolean passwordMode,
            int imeAction) {
        boolean upper =
                shift == InputMode.ShiftState.ONCE || shift == InputMode.ShiftState.LOCKED;

        if (numberRow) {
            LinearLayout digits = makeRow(false);
            for (int i = 0; i < 10; i++) digits.addView(makeSymbolKey(String.valueOf((i+1)%10),1f,i>0,true));
            keyboardBody.addView(digits);
        }
        // Row 1: 10 keys
        LinearLayout r1 = makeRow(numberRow);
        for (int i = 0; i < QuickRadicals.ROW_1.length(); i++) {
            r1.addView(makeLetterKey(QuickRadicals.ROW_1.charAt(i), showRadicals, upper, i > 0));
        }
        keyboardBody.addView(r1);

        // Row 2: 9 keys with subtle 0.5-key side padding
        LinearLayout r2 = makeRow(true);
        r2.addView(makeSpacer(0.5f));
        for (int i = 0; i < QuickRadicals.ROW_2.length(); i++) {
            r2.addView(makeLetterKey(QuickRadicals.ROW_2.charAt(i), showRadicals, upper, i > 0));
        }
        r2.addView(makeSpacer(0.5f));
        keyboardBody.addView(r2);

        // Row 3: Shift + 7 keys + Backspace
        LinearLayout r3 = makeRow(true);
        r3.addView(makeShiftKey(shift, 1.5f, false));
        for (int i = 0; i < QuickRadicals.ROW_3.length(); i++) {
            r3.addView(makeLetterKey(QuickRadicals.ROW_3.charAt(i), showRadicals, upper, true));
        }
        r3.addView(makeBackspaceKey(1.5f, true));
        keyboardBody.addView(r3);

        // Row 4: ?123, language/emoji, comma, Space, period, Enter
        LinearLayout r4 = makeRow(true);
        r4.addView(
                makeActionKey(
                        "?123",
                        1.5f,
                        false,
                        false,
                        new Runnable() {
                            @Override
                            public void run() {
                                engine.onToggleSymbols();
                                refreshUi();
                            }
                        }));
        if (quickAllowed) r4.addView(languageKey(showRadicals));
        final String comma = ",";
        r4.addView(makeSymbolKey(comma, 1.0f, true, false));

        String spaceLabel = passwordMode ? " " : (showRadicals && !upper ? "\u901F\u6210" : "EN");
        float spaceWeight = quickAllowed ? 3.7f : 5.0f;
        r4.addView(makeSpaceKey(spaceLabel, spaceWeight, true));

        final String period = ".";
        r4.addView(makeSymbolKey(period, 1.0f, true, false));

        r4.addView(makeEnterKey(imeAction, 1.5f, true));
        keyboardBody.addView(r4);
    }

    private void buildSymbolsRows(boolean secondPage, int imeAction) {
        String[] row1 = secondPage ? SYMBOLS_2_ROW_1 : SYMBOLS_1_ROW_1;
        String[] row2 = secondPage ? SYMBOLS_2_ROW_2 : SYMBOLS_1_ROW_2;
        String[] row3 = secondPage ? SYMBOLS_2_ROW_3 : SYMBOLS_1_ROW_3;

        LinearLayout r1 = makeRow(false);
        for (int i = 0; i < row1.length; i++) {
            r1.addView(makeSymbolKey(row1[i], 1f, i > 0, true));
        }
        keyboardBody.addView(r1);

        LinearLayout r2 = makeRow(true);
        for (int i = 0; i < row2.length; i++) {
            r2.addView(makeSymbolKey(row2[i], 1f, i > 0, true));
        }
        keyboardBody.addView(r2);

        LinearLayout r3 = makeRow(true);
        r3.addView(
                makeActionKey(
                        secondPage ? "123" : "=\\<",
                        1.5f,
                        false,
                        false,
                        new Runnable() {
                            @Override
                            public void run() {
                                engine.onShiftKey();
                                refreshUi();
                            }
                        }));
        for (int i = 0; i < row3.length; i++) {
            r3.addView(makeSymbolKey(row3[i], 1f, true, true));
        }
        r3.addView(makeBackspaceKey(1.5f, true));
        keyboardBody.addView(r3);

        LinearLayout r4 = makeRow(true);
        r4.addView(
                makeActionKey(
                        "ABC",
                        1.5f,
                        false,
                        false,
                        new Runnable() {
                            @Override
                            public void run() {
                                engine.onToggleSymbols();
                                refreshUi();
                            }
                        }));
        r4.addView(makeSymbolKey(secondPage ? "\uFF0C" : ",", 1.0f, true, false));
        r4.addView(makeSpaceKey(" ", 5.0f, true));
        r4.addView(makeSymbolKey(secondPage ? "\u3002" : ".", 1.0f, true, false));
        r4.addView(makeEnterKey(imeAction, 1.5f, true));
        keyboardBody.addView(r4);
    }

    private void buildPadRows(String[][] rows, int imeAction) {
        for (int r = 0; r < rows.length; r++) {
            LinearLayout rowView = makeRow(r > 0);
            for (int c = 0; c < rows[r].length; c++) {
                String label = rows[r][c];
                boolean addLeftMargin = c > 0;
                if (label == null) {
                    if (r == 2 && c == 3) {
                        rowView.addView(makeBackspaceKey(1f, addLeftMargin));
                    } else {
                        rowView.addView(makeEnterKey(imeAction, 1f, addLeftMargin));
                    }
                } else if (" ".equals(label)) {
                    rowView.addView(makeSpaceKey("\u2423", 1f, addLeftMargin));
                } else {
                    boolean isPrimary = c < 3;
                    rowView.addView(makeSymbolKey(label, 1f, addLeftMargin, isPrimary));
                }
            }
            keyboardBody.addView(rowView);
        }
    }

    private LinearLayout makeRow(boolean addTopMargin) {
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setBaselineAligned(false);
        LinearLayout.LayoutParams lp =
                new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, keyRowHeightPx);
        if (addTopMargin) {
            lp.topMargin = rowGapPx;
        }
        row.setLayoutParams(lp);
        return row;
    }

    private static final Object LETTER = new Object();
    private static final Object SPACER = new Object();

    private View nearestLetter(LinearLayout deck, float x, float y) {
        int first = deck.getChildCount() == 5 ? 1 : 0;
        if (deck.getChildCount() != 4 + first || y < deck.getChildAt(first).getTop() - rowGapPx/2f || y > deck.getChildAt(first+2).getBottom() + rowGapPx / 2f)
            return null;
        float best = Float.MAX_VALUE;
        View winner = null;
        for (int r = first; r < first+3; r++) {
            if (!(deck.getChildAt(r) instanceof LinearLayout)) return null;
            LinearLayout row = (LinearLayout) deck.getChildAt(r);
            float px = x - row.getLeft(), py = y - row.getTop();
            for (int i = 0; i < row.getChildCount(); i++) {
                View key = row.getChildAt(i);
                if (key.getTag() == SPACER) continue;
                float dx = Math.max(0f, Math.max(key.getLeft()-px, px-key.getRight()));
                float dy = Math.max(0f, Math.max(key.getTop()-py, py-key.getBottom()));
                if (dx == 0 && dy == 0 && px < key.getRight() && py < key.getBottom()) return null;
                float d = dx*dx + dy*dy;
                if (d < best) { best = d; winner = key; }
            }
        }
        return winner != null && winner.getTag() == LETTER ? winner : null;
    }

    private View makeSpacer(float weight) {
        View v = new View(this);
        v.setTag(SPACER);
        v.setLayoutParams(
                new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, weight));
        return v;
    }

    private View makeLetterKey(
            final char lowerLetter, boolean showRadicals, boolean upper, boolean addLeftMargin) {
        String latin = String.valueOf(upper ? Character.toUpperCase(lowerLetter) : lowerLetter);
        View keyView;
        if (showRadicals && !upper) {
            FrameLayout cell = new FrameLayout(this);
            cell.setBackground(makeRoundedSelector(colorKeyBg, colorKeyPressed, keyRadiusPx));

            TextView hint = new TextView(this);
            hint.setText(latin);
            hint.setTextSize(TypedValue.COMPLEX_UNIT_DIP, landscape ? 8.5f : 9.5f);
            hint.setTextColor(colorTextSecondary);
            hint.setIncludeFontPadding(false);
            FrameLayout.LayoutParams hintLp =
                    new FrameLayout.LayoutParams(
                            ViewGroup.LayoutParams.WRAP_CONTENT,
                            ViewGroup.LayoutParams.WRAP_CONTENT,
                            Gravity.TOP | Gravity.CENTER_HORIZONTAL);
            hintLp.topMargin = dp(2);
            hint.setGravity(Gravity.CENTER);
            if (hints) cell.addView(hint, hintLp);

            TextView radical = new TextView(this);
            radical.setText(QuickRadicals.radicalFor(lowerLetter));
            radical.setTextSize(TypedValue.COMPLEX_UNIT_DIP, landscape ? 15f : 17.5f);
            radical.setTextColor(colorTextPrimary);
            radical.setIncludeFontPadding(false);
            radical.setGravity(Gravity.CENTER);
            FrameLayout.LayoutParams radLp =
                    new FrameLayout.LayoutParams(
                            ViewGroup.LayoutParams.MATCH_PARENT,
                            ViewGroup.LayoutParams.MATCH_PARENT);
            if (hints) radLp.topMargin = dp(landscape ? 8 : 10);
            cell.addView(radical, radLp);
            keyView = cell;
        } else {
            TextView tv = new TextView(this);
            tv.setText(latin);
            tv.setTextSize(TypedValue.COMPLEX_UNIT_DIP, landscape ? 16f : 19f);
            tv.setTextColor(colorTextPrimary);
            tv.setGravity(Gravity.CENTER);
            tv.setIncludeFontPadding(false);
            tv.setBackground(makeRoundedSelector(colorKeyBg, colorKeyPressed, keyRadiusPx));
            keyView = tv;
        }

        LinearLayout.LayoutParams lp =
                new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f);
        if (addLeftMargin) {
            lp.leftMargin = keyGapPx;
        }
        keyView.setTag(LETTER);
        keyView.setLayoutParams(lp);
        attachTapAction(
                keyView,
                new Runnable() {
                    @Override
                    public void run() {
                        optionsOpen = false;
                        applyAction(engine.onLetterKey(lowerLetter));
                        refreshUi();
                    }
                });
        return keyView;
    }

    private View makeShiftKey(InputMode.ShiftState shift, float weight, boolean addLeftMargin) {
        TextView tv = new TextView(this);
        tv.setGravity(Gravity.CENTER);
        tv.setTextSize(TypedValue.COMPLEX_UNIT_DIP, 17);
        tv.setIncludeFontPadding(false);

        if (shift == InputMode.ShiftState.LOCKED) {
            tv.setText("\u21EA");
            tv.setTextColor(colorTextOnAccent);
            tv.setBackground(makeRoundedSelector(colorAccent, colorAccentPressed, keyRadiusPx));
        } else if (shift == InputMode.ShiftState.ONCE) {
            tv.setText("\u21E7");
            tv.setTextColor(darkTheme ? colorTextPrimary : colorAccent);
            tv.setBackground(
                    makeRoundedSelector(colorAccentSoft, colorFuncKeyPressed, keyRadiusPx));
        } else {
            tv.setText("\u21E7");
            tv.setTextColor(colorTextPrimary);
            tv.setBackground(
                    makeRoundedSelector(colorFuncKeyBg, colorFuncKeyPressed, keyRadiusPx));
        }

        LinearLayout.LayoutParams lp =
                new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, weight);
        if (addLeftMargin) {
            lp.leftMargin = keyGapPx;
        }
        tv.setLayoutParams(lp);
        attachTapAction(
                tv,
                new Runnable() {
                    @Override
                    public void run() {
                        engine.onShiftKey();
                        refreshUi();
                    }
                });
        return tv;
    }

    private View makeBackspaceKey(float weight, boolean addLeftMargin) {
        TextView tv = new TextView(this);
        tv.setText("\u232B");
        tv.setTextSize(TypedValue.COMPLEX_UNIT_DIP, 17);
        tv.setTextColor(colorTextPrimary);
        tv.setGravity(Gravity.CENTER);
        tv.setIncludeFontPadding(false);
        tv.setBackground(makeRoundedSelector(colorFuncKeyBg, colorFuncKeyPressed, keyRadiusPx));

        LinearLayout.LayoutParams lp =
                new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, weight);
        if (addLeftMargin) {
            lp.leftMargin = keyGapPx;
        }
        tv.setLayoutParams(lp);
        tv.setOnTouchListener(
                new View.OnTouchListener() {
                    @Override
                    public boolean onTouch(View v, MotionEvent event) {
                        int action = event.getActionMasked();
                        if (action == MotionEvent.ACTION_DOWN) {
                            v.setPressed(true);
                            deleteStart = event.getRawX();
                            deleteSpeed = 1;
                            backspaceHeld = true;
                            handleBackspaceOnce();
                            mainHandler.removeCallbacks(backspaceRepeatRunnable);
                            mainHandler.postDelayed(
                                    backspaceRepeatRunnable, BACKSPACE_INITIAL_DELAY_MS);
                            return true;
                        } else if (action == MotionEvent.ACTION_MOVE && backspaceHeld) {
                            float left = deleteStart - event.getRawX();
                            deleteSpeed = left >= dp(96) ? 3 : (left >= dp(36) ? 2 : 1);
                            return true;
                        } else if (action == MotionEvent.ACTION_UP
                                || action == MotionEvent.ACTION_CANCEL) {
                            v.setPressed(false);
                            cancelBackspaceRepeat();
                            return true;
                        }
                        return true;
                    }
                });
        return tv;
    }

    private View makeSymbolKey(
            final String symbol, float weight, boolean addLeftMargin, boolean primarySurface) {
        TextView tv = new TextView(this);
        tv.setText(symbol);
        tv.setTextSize(TypedValue.COMPLEX_UNIT_DIP, landscape ? 16f : 18f);
        tv.setTextColor(colorTextPrimary);
        tv.setGravity(Gravity.CENTER);
        tv.setIncludeFontPadding(false);
        tv.setBackground(
                makeRoundedSelector(
                        primarySurface ? colorKeyBg : colorFuncKeyBg,
                        primarySurface ? colorKeyPressed : colorFuncKeyPressed,
                        keyRadiusPx));

        LinearLayout.LayoutParams lp =
                new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, weight);
        if (addLeftMargin) {
            lp.leftMargin = keyGapPx;
        }
        tv.setLayoutParams(lp);
        Runnable tap = () -> {
            applyAction(engine.onSymbolKey(symbol));
            refreshUi();
        };
        if (!primarySurface && !engine.getFieldProfile().isNumeric()
                && (symbol.equals(",") || symbol.equals("."))) {
            holdKey(tv, symbol.equals(",") ? new String[]{"、", "，", ","}
                                            : new String[]{"…", "。", "．"}, tap);
        } else {
            attachTapAction(tv, tap);
        }
        return tv;
    }

    private View makeSpaceKey(String label, float weight, boolean addLeftMargin) {
        TextView tv = new TextView(this);
        tv.setText(label);
        tv.setTextSize(TypedValue.COMPLEX_UNIT_DIP, 13);
        tv.setTextColor(colorTextSecondary);
        tv.setGravity(Gravity.CENTER);
        tv.setIncludeFontPadding(false);
        tv.setBackground(makeRoundedSelector(colorKeyBg, colorKeyPressed, keyRadiusPx));

        LinearLayout.LayoutParams lp =
                new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, weight);
        if (addLeftMargin) {
            lp.leftMargin = keyGapPx;
        }
        tv.setLayoutParams(lp);
        spaceKey = tv;
        spaceCaption = label;
        holdKey(tv, null, () -> {
            applyAction(engine.onSpaceKey());
            refreshUi();
        });
        return tv;
    }

    private View makeEnterKey(int imeAction, float weight, boolean addLeftMargin) {
        String label = enterCaption = enterLabelFor(imeAction);
        return enterKey = (TextView) makeActionKey(
                label,
                weight,
                addLeftMargin,
                true,
                new Runnable() {
                    @Override
                    public void run() {
                        applyAction(engine.onEnterKey());
                        refreshUi();
                    }
                });
    }

    private View makeActionKey(
            String label,
            float weight,
            boolean addLeftMargin,
            boolean accent,
            final Runnable action) {
        TextView tv = new TextView(this);
        tv.setText(label);
        tv.setSingleLine(true);
        tv.setTextSize(TypedValue.COMPLEX_UNIT_DIP, label.length() > 2 ? 12.5f : 15f);
        tv.setTypeface(accent ? Typeface.DEFAULT_BOLD : Typeface.DEFAULT);
        tv.setTextColor(accent ? colorTextOnAccent : colorTextPrimary);
        tv.setGravity(Gravity.CENTER);
        tv.setIncludeFontPadding(false);
        tv.setBackground(
                makeRoundedSelector(
                        accent ? colorAccent : colorFuncKeyBg,
                        accent ? colorAccentPressed : colorFuncKeyPressed,
                        keyRadiusPx));

        LinearLayout.LayoutParams lp =
                new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, weight);
        if (addLeftMargin) {
            lp.leftMargin = keyGapPx;
        }
        tv.setLayoutParams(lp);
        attachTapAction(tv, action);
        return tv;
    }

    private LinearLayout emojiBar, emojiBody;
    private int emojiGroup;
    private boolean emojiOpen;

    private View languageKey(boolean quick) {
        TextView key = new TextView(this) {
            final Drawable globe = getDrawable(R.drawable.language).mutate();
            @Override protected void onDraw(android.graphics.Canvas canvas) {
                super.onDraw(canvas);
                int x = getWidth() / 2, y = getHeight() / 2;
                globe.setTint(colorTextPrimary);
                globe.setBounds(x - dp(15), y - dp(14), x + dp(15), y + dp(14));
                globe.draw(canvas);
            }
        };
        key.setContentDescription(quick ? "切換英文，長按開啟表情符號" : "切換速成，長按開啟表情符號");
        key.setBackground(makeRoundedSelector(colorFuncKeyBg, colorFuncKeyPressed, keyRadiusPx));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, -1, 1.3f);
        lp.leftMargin = keyGapPx;
        key.setLayoutParams(lp);
        key.setOnClickListener(v -> {
            applyAction(engine.onToggleLanguage());
            refreshUi();
        });
        key.setOnLongClickListener(v -> {
            if (engine.isPasswordMode() || !engine.isQuickModeAllowed()) return false;
            emojiOpen = true;
            renderEmoji();
            return true;
        });
        key.setHapticFeedbackEnabled(false);
        key.setOnTouchListener(new HeldKey(key, null, true));
        return key;
    }

    private void renderEmoji() {
        if (emojiBody == null) {
            emojiBar = new LinearLayout(this);
            emojiBar.setBaselineAligned(false);
            emojiBar.setBackgroundColor(colorStripBg);
            rootView.addView(emojiBar, 0, new LinearLayout.LayoutParams(-1, dp(landscape ? 36 : 42)));
            emojiBody = new LinearLayout(this);
            emojiBody.setOrientation(LinearLayout.VERTICAL);
            emojiBody.setPadding(bodyPadHPx, bodyPadVPx, bodyPadHPx, bodyPadVPx);
            bodyHost.addView(emojiBody, new FrameLayout.LayoutParams(-1, -1));
            TextView back = new TextView(this);
            back.setText("↩");
            back.setContentDescription("返回鍵盤");
            back.setTextColor(colorTextPrimary);
            back.setGravity(Gravity.CENTER);
            back.setTextSize(TypedValue.COMPLEX_UNIT_DIP, 21);
            back.setOnClickListener(v -> { emojiOpen = false; refreshUi(); });
            emojiBar.addView(back, new LinearLayout.LayoutParams(0, -1, 1.2f));
            for (int i = 0; i < EmojiPage.groups.length; i++) {
                final int group = i;
                TextView tab = new TextView(this);
                tab.setText(EmojiPage.groups[i][0]);
                tab.setGravity(Gravity.CENTER);
                tab.setTextSize(TypedValue.COMPLEX_UNIT_DIP, 18);
                tab.setOnClickListener(v -> { emojiGroup = group; renderEmoji(); });
                emojiBar.addView(tab, new LinearLayout.LayoutParams(0, -1, 1));
            }
            emojiBar.addView(makeBackspaceKey(1.2f, false));
            for (int r = 0; r < 4; r++) {
                LinearLayout row = makeRow(r > 0);
                for (int c = 0; c < 8; c++) {
                    TextView cell = new TextView(this);
                    cell.setGravity(Gravity.CENTER);
                    cell.setTextSize(TypedValue.COMPLEX_UNIT_DIP, landscape ? 21 : 25);
                    cell.setBackground(makeRoundedSelector(Color.TRANSPARENT, colorKeyPressed, keyRadiusPx));
                    cell.setOnClickListener(v -> {
                        applyAction(engine.onSymbolKey(cell.getText().toString()));
                        cell.setScaleX(.88f);
                        cell.setScaleY(.88f);
                        cell.animate().scaleX(1).scaleY(1).setDuration(100).start();
                    });
                    row.addView(cell, new LinearLayout.LayoutParams(0, -1, 1));
                }
                emojiBody.addView(row);
            }
        }
        candidateRow.setVisibility(View.GONE);
        keyboardBody.setVisibility(View.INVISIBLE);
        expandedGridScroll.setVisibility(View.GONE);
        emojiBar.setVisibility(View.VISIBLE);
        emojiBody.setVisibility(View.VISIBLE);
        for (int i = 0; i < EmojiPage.groups.length; i++) {
            View tab = emojiBar.getChildAt(i + 1);
            tab.setSelected(i == emojiGroup);
            tab.setBackgroundColor(i == emojiGroup ? colorAccentSoft : Color.TRANSPARENT);
        }
        String[] group = EmojiPage.groups[emojiGroup];
        for (int i = 0; i < group.length; i++) {
            LinearLayout row = (LinearLayout) emojiBody.getChildAt(i / 8);
            ((TextView) row.getChildAt(i % 8)).setText(group[i]);
        }
    }

    private HeldKey activeHold;

    private void cancelHold() {
        if (activeHold != null) activeHold.stop();
        if (stripTouch != null) stripTouch.cancel();
    }

    private void holdKey(TextView key, String[] choices, Runnable tap) {
        key.setOnClickListener(v -> tap.run());
        key.setOnTouchListener(new HeldKey(key, choices, false));
    }

    private final class HeldKey implements View.OnTouchListener, Runnable {
        private final TextView key;
        private final String[] choices;
        private final CharSequence label;
        private float startX, startY, latestX, latestY;
        private boolean held;
        private KeyDrag drag;
        private LinearLayout menu;
        private int cell;

        private final boolean language;

        HeldKey(TextView key, String[] choices, boolean language) {
            this.language = language;
            this.key = key;
            this.choices = choices;
            label = key.getText();
        }

        @Override public void run() {
            if (activeHold != this || !key.isAttachedToWindow()) return;
            if (language) {
                stop();
                key.performLongClick();
                return;
            }
            held = true;
            if (choices == null) {
                startX = latestX;
                startY = latestY;
                drag = new KeyDrag(dp(11), dp(19));
                key.setText("←  ↑  ↓  →");
                return;
            }
            int[] pos = new int[2], host = new int[2];
            key.getLocationOnScreen(pos);
            bodyHost.getLocationOnScreen(host);
            cell = Math.min(dp(46), bodyHost.getWidth() / 3);
            menu = new LinearLayout(QuickService.this);
            GradientDrawable bubble = new GradientDrawable();
            bubble.setColor(colorKeyBg);
            bubble.setCornerRadius(dp(16));
            bubble.setStroke(1,colorDivider);
            menu.setBackground(bubble);
            menu.setElevation(dp(7));
            FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(3 * cell, keyRowHeightPx);
            int center = pos[0] - host[0] + key.getWidth() / 2;
            lp.leftMargin = Math.max(0, Math.min(center - 3 * cell / 2, bodyHost.getWidth() - 3 * cell));
            lp.topMargin = pos[1] - host[1] - keyRowHeightPx - rowGapPx;
            for (String text : choices) {
                TextView item = new TextView(QuickService.this);
                item.setText(text);
                item.setGravity(Gravity.CENTER);
                item.setTextSize(TypedValue.COMPLEX_UNIT_DIP, 20);
                menu.addView(item, cell, keyRowHeightPx);
            }
            bodyHost.addView(menu, lp);
            highlight(1);
        }

        void highlight(int selected) {
            for (int i = 0; i < choices.length; i++) {
                TextView item = (TextView) menu.getChildAt(i);
                item.setTextColor(i == selected ? colorTextOnAccent : colorTextPrimary);
                GradientDrawable choice = new GradientDrawable();
                choice.setCornerRadius(dp(13));
                choice.setColor(i == selected ? colorAccent : Color.TRANSPARENT);
                item.setBackground(new android.graphics.drawable.InsetDrawable(choice,dp(3)));
            }
        }

        void stop() {
            mainHandler.removeCallbacks(this);
            key.setPressed(false);
            if (menu != null) bodyHost.removeView(menu);
            menu = null;
            boolean restore = held && choices == null;
            held = false;
            activeHold = null;
            if (restore && key == spaceKey) renderCandidateStrip();
        }

        @Override public boolean onTouch(View v, MotionEvent event) {
            int action = event.getActionMasked();
            if (action == MotionEvent.ACTION_DOWN) {
                cancelHold();
                activeHold = this;
                startX = latestX = event.getRawX();
                startY = latestY = event.getRawY();
                key.setPressed(true);
                mainHandler.postDelayed(this, 360);
                return true;
            }
            if (activeHold != this) return true;
            if (action == MotionEvent.ACTION_CANCEL || event.getPointerCount() > 1) {
                stop();
                return true;
            }
            latestX = event.getRawX();
            latestY = event.getRawY();
            float x = latestX - startX, y = latestY - startY;
            boolean up = action == MotionEvent.ACTION_UP;
            if (!held) {
                if (Math.hypot(x, y) > dp(18)) stop();
                else if (up) {
                    stop();
                    key.performClick();
                }
            } else if (choices == null) {
                int n = drag.move(x, y);
                // Consume excess drag, not the pending code, at the right boundary.
                if (!drag.vertical && n > 0 && !engine.isPasswordMode()) {
                    InputConnection ic = getCurrentInputConnection();
                    CharSequence tail = ic == null ? null : ic.getTextAfterCursor(n * 2, 0);
                    if (tail != null) n = Math.min(n, Character.codePointCount(tail, 0, tail.length()));
                    else if (!engine.idle()) n = 0;
                }
                if (n != 0 && !engine.idle()) {
                    finishPendingCode();
                    engine.clearComposingState();
                    refreshUi();
                }
                int code = drag.vertical ? (n < 0 ? KeyEvent.KEYCODE_DPAD_UP : KeyEvent.KEYCODE_DPAD_DOWN)
                        : (n < 0 ? KeyEvent.KEYCODE_DPAD_LEFT : KeyEvent.KEYCODE_DPAD_RIGHT);
                for (int i = 0; i < Math.abs(n); i++) sendDownUpKeyEvents(code);
                if (up) stop();
            } else {
                int index = y > dp(38) || y < -dp(94) ? -1 : KeyDrag.choice(x, cell);
                highlight(index);
                if (up) {
                    stop();
                    if (index >= 0) {
                        applyAction(engine.onSymbolKey(choices[index]));
                        refreshUi();
                    }
                }
            }
            return true;
        }
    }

    private void attachTapAction(View view, final Runnable onTap) {
        view.setOnTouchListener(
                new View.OnTouchListener() {
                    @Override
                    public boolean onTouch(View v, MotionEvent event) {
                        int action = event.getActionMasked();
                        if (action == MotionEvent.ACTION_DOWN) {
                            v.setPressed(true);
                            onTap.run();
                            return true;
                        } else if (action == MotionEvent.ACTION_UP
                                || action == MotionEvent.ACTION_CANCEL) {
                            v.setPressed(false);
                            return true;
                        }
                        return true;
                    }
                });
    }

    private void handleBackspaceOnce() {
        applyAction(engine.onBackspaceKey());
        refreshUi();
    }

    private void cancelBackspaceRepeat() {
        backspaceHeld = false;
        mainHandler.removeCallbacks(backspaceRepeatRunnable);
    }

    private void applyAction(QuickImeEngine.ActionResult result) {
        if (result == null) {
            return;
        }
        InputConnection ic = getCurrentInputConnection();
        if (ic == null) {
            return;
        }
        if (result.commitText != null) {
            ic.commitText(result.commitText, 1);
        } else if (result.updateComposing) {
            ic.setComposingText(result.composingText != null ? result.composingText : "", 1);
        } else if (result.deleteBackward) {
            sendDownUpKeyEvents(KeyEvent.KEYCODE_DEL);
        } else if (result.performEnter) {
            performEditorEnter(ic);
        }
    }

    private void performEditorEnter(InputConnection ic) {
        EditorInfo info = getCurrentInputEditorInfo();
        if (info != null) {
            int action = info.imeOptions & EditorInfo.IME_MASK_ACTION;
            boolean noEnterAction = (info.imeOptions & EditorInfo.IME_FLAG_NO_ENTER_ACTION) != 0;
            if (!noEnterAction
                    && action != EditorInfo.IME_ACTION_NONE
                    && action != EditorInfo.IME_ACTION_UNSPECIFIED) {
                if (ic.performEditorAction(action)) {
                    return;
                }
            }
        }
        sendDownUpKeyEvents(KeyEvent.KEYCODE_ENTER);
    }

    private int currentImeAction() {
        EditorInfo info = getCurrentInputEditorInfo();
        if (info == null) {
            return EditorInfo.IME_ACTION_NONE;
        }
        if ((info.imeOptions & EditorInfo.IME_FLAG_NO_ENTER_ACTION) != 0) {
            return EditorInfo.IME_ACTION_NONE;
        }
        return info.imeOptions & EditorInfo.IME_MASK_ACTION;
    }

    private static String enterLabelFor(int imeAction) {
        switch (imeAction) {
            case EditorInfo.IME_ACTION_GO:
                return "Go";
            case EditorInfo.IME_ACTION_SEARCH:
                return "Search";
            case EditorInfo.IME_ACTION_SEND:
                return "Send";
            case EditorInfo.IME_ACTION_NEXT:
                return "Next";
            case EditorInfo.IME_ACTION_DONE:
                return "Done";
            default:
                return "\u21B5";
        }
    }

    private Drawable makeRoundedSelector(int normalColor, int pressedColor, int radiusPx) {
        GradientDrawable normal = new GradientDrawable();
        normal.setShape(GradientDrawable.RECTANGLE);
        normal.setCornerRadius(radiusPx);
        normal.setColor(normalColor);

        GradientDrawable pressed = new GradientDrawable();
        pressed.setShape(GradientDrawable.RECTANGLE);
        pressed.setCornerRadius(radiusPx);
        pressed.setColor(pressedColor);

        StateListDrawable sld = new StateListDrawable();
        sld.addState(new int[] {android.R.attr.state_pressed}, pressed);
        sld.addState(new int[] {}, normal);
        return sld;
    }

    private Drawable makeChipSelector(
            int normalColor, int pressedColor, int strokeColor, int radiusPx) {
        GradientDrawable normal = new GradientDrawable();
        normal.setShape(GradientDrawable.RECTANGLE);
        normal.setCornerRadius(radiusPx);
        normal.setColor(normalColor);
        normal.setStroke(dp(1), strokeColor);

        GradientDrawable pressed = new GradientDrawable();
        pressed.setShape(GradientDrawable.RECTANGLE);
        pressed.setCornerRadius(radiusPx);
        pressed.setColor(pressedColor);
        pressed.setStroke(dp(1), strokeColor);

        StateListDrawable sld = new StateListDrawable();
        sld.addState(new int[] {android.R.attr.state_pressed}, pressed);
        sld.addState(new int[] {}, normal);
        return sld;
    }

    @SuppressWarnings("deprecation")
    private int bottomClearance(WindowInsets insets) {
        // Leave room for the IME switcher and dismiss arrow, not just the handle.
        int minimum = dp(landscape ? 36 : 44);
        if (insets == null) return minimum;
        int bottom;
        if (Build.VERSION.SDK_INT >= 30) {
            bottom = insets.getInsetsIgnoringVisibility(WindowInsets.Type.navigationBars()
                    | WindowInsets.Type.mandatorySystemGestures()).bottom;
        } else {
            bottom = insets.getSystemWindowInsetBottom();
            if (Build.VERSION.SDK_INT >= 29) {
                bottom = Math.max(bottom, insets.getMandatorySystemGestureInsets().bottom);
            }
        }
        return Math.max(minimum, bottom);
    }

    private int dp(int value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }
}
