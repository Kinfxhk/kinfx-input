package hk.kinfx.input.mobile;

public final class QuickRadicals {
    public static final String ROW_1 = "qwertyuiop";
    public static final String ROW_2 = "asdfghjkl";
    public static final String ROW_3 = "zxcvbnm";

    private static final String[] RADICALS = {
        "日", // a
        "月", // b
        "金", // c
        "木", // d
        "水", // e
        "火", // f
        "土", // g
        "竹", // h
        "戈", // i
        "十", // j
        "大", // k
        "中", // l
        "一", // m
        "弓", // n
        "人", // o
        "心", // p
        "手", // q
        "口", // r
        "尸", // s
        "廿", // t
        "山", // u
        "女", // v
        "田", // w
        "難", // x
        "卜", // y
        "重"  // z
    };

    private QuickRadicals() {}

    public static String radicalFor(char key) {
        char lower = key;
        if (lower >= 'A' && lower <= 'Z') {
            lower = (char) (lower + ('a' - 'A'));
        }
        if (lower >= 'a' && lower <= 'z') {
            return RADICALS[lower - 'a'];
        }
        return "";
    }

    public static String formatCodeAsRadicals(String code) {
        if (code == null || code.isEmpty()) {
            return "";
        }
        StringBuilder sb = new StringBuilder(code.length());
        for (int i = 0; i < code.length(); i++) {
            char ch = code.charAt(i);
            String radical = radicalFor(ch);
            if (!radical.isEmpty()) {
                sb.append(radical);
            } else {
                sb.append(ch);
            }
        }
        return sb.toString();
    }
}
