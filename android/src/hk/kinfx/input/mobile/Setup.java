package hk.kinfx.input.mobile;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;
import android.provider.Settings;
import android.view.inputmethod.InputMethodManager;
import android.widget.*;

public final class Setup extends Activity {
    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        int pad = Math.round(22 * getResources().getDisplayMetrics().density);
        LinearLayout body = new LinearLayout(this);
        body.setOrientation(LinearLayout.VERTICAL);
        body.setPadding(pad, pad * 3, pad, pad * 2);
        TextView title = new TextView(this);
        title.setText("KINFX 速成");
        title.setTextSize(30);
        title.setTextColor(0xff142738);
        body.addView(title);
        TextView guide = new TextView(this);
        guide.setText("香港繁體 · 離線字庫\n\n每頁九字，直接點選。空格翻頁，左右掃換頁，上掃展開。Enter 保留英文原碼。長按空格移動游標。輕觸地球切換語言，長按開啟 Emoji。\n");
        guide.setTextSize(16);
        body.addView(guide);
        Button enable = new Button(this);
        enable.setText("1　啟用鍵盤");
        enable.setOnClickListener(v -> startActivity(new Intent(Settings.ACTION_INPUT_METHOD_SETTINGS)));
        body.addView(enable);
        Button pick = new Button(this);
        pick.setText("2　切換鍵盤");
        pick.setOnClickListener(v -> getSystemService(InputMethodManager.class).showInputMethodPicker());
        body.addView(pick);
        EditText test = new EditText(this);
        test.setHint("試打：女木（VD）→ 好");
        test.setSaveEnabled(false);
        test.setMinLines(2);
        body.addView(test);
        ScrollView scroll = new ScrollView(this);
        scroll.addView(body);
        setContentView(scroll);
    }
}
