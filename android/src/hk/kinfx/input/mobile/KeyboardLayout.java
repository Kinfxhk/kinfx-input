package hk.kinfx.input.mobile;
final class KeyboardLayout {
    static final int[] THEME_ORDER={0,4,5,1,2,3,6,7,8};
    static int height(boolean digits,int row,int gap,int padding) {
        int n = digits ? 5 : 4;
        return n*row+(n-1)*gap+2*padding;
    }
    static int control(boolean idle,boolean password,int index,boolean left) {
        if (!idle || password) return 0;
        return index==(left?1:7) ? 1 : index==(left?0:8) ? 2 : 0;
    }
    static boolean tap(boolean dragged,float dx,float dy,int slop) {
        return !dragged && Math.abs(dx)<slop && Math.abs(dy)<slop;
    }
}
