package hk.kinfx.input.mobile;

public final class KeyDragTest {
    public static void main(String[] args) {
        KeyDrag d = new KeyDrag(12, 24);
        assert d.move(11, 3) == 0;
        assert d.move(13, 2) == 1;
        assert d.move(39, 3) == 2;
        assert d.move(22, 2) == -1;
        assert d.move(20, -21) == 0;
        assert d.move(21, -22) == -1 && d.vertical;
        assert d.move(21, 2) == 1 && d.vertical;
        assert d.move(21, 2) == 0;
        assert KeyDrag.choice(-55, 48) == 0;
        assert KeyDrag.choice(0, 48) == 1;
        assert KeyDrag.choice(42, 48) == 2;
        assert KeyDrag.choice(90, 48) == -1;
        System.out.println("Key drag checks passed");
    }
}
