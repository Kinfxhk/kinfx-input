package hk.kinfx.input.mobile;

public final class InputMode {
    public static final int TYPE_MASK_CLASS = 0x0000000f;
    public static final int TYPE_MASK_VARIATION = 0x00000ff0;
    public static final int TYPE_CLASS_TEXT = 0x00000001;
    public static final int TYPE_CLASS_NUMBER = 0x00000002;
    public static final int TYPE_CLASS_PHONE = 0x00000003;
    public static final int TYPE_CLASS_DATETIME = 0x00000004;

    public static final int TYPE_TEXT_VARIATION_URI = 0x00000010;
    public static final int TYPE_TEXT_VARIATION_EMAIL_ADDRESS = 0x00000020;
    public static final int TYPE_TEXT_VARIATION_PASSWORD = 0x00000080;
    public static final int TYPE_TEXT_VARIATION_VISIBLE_PASSWORD = 0x00000090;
    public static final int TYPE_TEXT_VARIATION_WEB_EMAIL_ADDRESS = 0x000000d0;
    public static final int TYPE_TEXT_VARIATION_WEB_PASSWORD = 0x000000e0;
    public static final int TYPE_NUMBER_VARIATION_PASSWORD = 0x00000010;

    public static final int TYPE_NUMBER_FLAG_SIGNED = 0x00001000;
    public static final int TYPE_NUMBER_FLAG_DECIMAL = 0x00002000;

    public enum FieldProfile {
        QUICK_TEXT,
        RAW_TEXT,
        PASSWORD_TEXT,
        NUMERIC,
        PHONE,
        DATETIME,
        PASSWORD_NUMERIC;

        public boolean isPassword() {
            return this == PASSWORD_TEXT || this == PASSWORD_NUMERIC;
        }

        public boolean isNumeric() {
            return this == NUMERIC || this == PASSWORD_NUMERIC;
        }

        public boolean allowsQuickMode() {
            return this == QUICK_TEXT || this == RAW_TEXT;
        }
    }

    public enum KeyboardPage {
        QUICK_QWERTY,
        RAW_QWERTY,
        SYMBOLS_1,
        SYMBOLS_2,
        NUMERIC,
        PHONE,
        DATETIME
    }

    public enum ShiftState {
        OFF,
        ONCE,
        LOCKED
    }

    private InputMode() {}

    public static FieldProfile classify(int inputType) {
        int inputClass = inputType & TYPE_MASK_CLASS;
        int variation = inputType & TYPE_MASK_VARIATION;
        switch (inputClass) {
            case TYPE_CLASS_NUMBER:
                if (variation == TYPE_NUMBER_VARIATION_PASSWORD) {
                    return FieldProfile.PASSWORD_NUMERIC;
                }
                return FieldProfile.NUMERIC;
            case TYPE_CLASS_PHONE:
                return FieldProfile.PHONE;
            case TYPE_CLASS_DATETIME:
                return FieldProfile.DATETIME;
            case TYPE_CLASS_TEXT:
                switch (variation) {
                    case TYPE_TEXT_VARIATION_PASSWORD:
                    case TYPE_TEXT_VARIATION_VISIBLE_PASSWORD:
                    case TYPE_TEXT_VARIATION_WEB_PASSWORD:
                        return FieldProfile.PASSWORD_TEXT;
                    case TYPE_TEXT_VARIATION_URI:
                    case TYPE_TEXT_VARIATION_EMAIL_ADDRESS:
                    case TYPE_TEXT_VARIATION_WEB_EMAIL_ADDRESS:
                        return FieldProfile.RAW_TEXT;
                    default:
                        return FieldProfile.QUICK_TEXT;
                }
            default:
                return FieldProfile.QUICK_TEXT;
        }
    }
}
