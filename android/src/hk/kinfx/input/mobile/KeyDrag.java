package hk.kinfx.input.mobile;

/** Positions are relative to the point at which the hold became active. */
final class KeyDrag {
    private final int dx, dy;
    private float lastX, lastY;
    boolean vertical;

    KeyDrag(int dx, int dy) {
        this.dx = dx;
        this.dy = dy;
    }

    int move(float x, float y) {
        float horizontal = (x - lastX) / dx;
        float lines = (y - lastY) / dy;
        vertical = Math.abs(lines) > Math.abs(horizontal);
        int count = (int) (vertical ? lines : horizontal);
        if (count != 0) {
            // Keep the active axis remainder but discard perpendicular jitter.
            lastX = vertical ? x : lastX + count * dx;
            lastY = vertical ? lastY + count * dy : y;
        }
        return count;
    }

    static int choice(float offset, int width) {
        int index = Math.round(offset / width) + 1;
        return index < 0 || index > 2 ? -1 : index;
    }
}
