package hk.kinfx.input.mobile;

public final class EmojiPageTest {
    public static void main(String[] args) {
        assert EmojiPage.groups.length == 8;
        for (String[] group : EmojiPage.groups) {
            assert group.length == 32;
            for (String glyph : group) assert !glyph.isEmpty();
        }
        assert EmojiPage.groups[0][0].equals("😀");
        System.out.println("Emoji groups checked");
    }
}
