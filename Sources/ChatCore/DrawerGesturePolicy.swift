public enum DrawerGesturePolicy {
    public static func canOpen(from x: Double, dx: Double, dy: Double) -> Bool {
        x >= 0 && x <= 28 && dx >= 18 && dx >= abs(dy) * 1.45
    }
    public static func shouldOpen(from x: Double, dx: Double, dy: Double, predictedX: Double) -> Bool {
        canOpen(from: x, dx: dx, dy: dy) && (dx >= 62 || (dx >= 32 && predictedX >= 120))
    }
    public static func isClosing(dx: Double, dy: Double) -> Bool {
        dx <= -18 && -dx >= abs(dy) * 1.45
    }
    public static func shouldClose(dx: Double, dy: Double, predictedX: Double) -> Bool {
        isClosing(dx: dx, dy: dy) && (dx <= -56 || (dx <= -32 && predictedX <= -115))
    }
}

