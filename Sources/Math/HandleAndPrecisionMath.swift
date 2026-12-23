import Foundation

public enum HandleMath {
    public static func offsetFor(
        id: String,
        anchor: V2,
        screenWidth: Float,
        screenHeight: Float,
        dx: Float,
        dy: Float,
        margin: Float
    ) -> V2 {
        if id == "T" || id == "R" || id == "B" { return V2(0, 0) }
        let x: Float = (anchor.x - dx >= margin && anchor.x - dx <= screenWidth - margin) ? -dx : dx
        let y: Float = (anchor.y + dy >= margin && anchor.y + dy <= screenHeight - margin) ? dy : -dy
        return V2(x, y)
    }

    public static func handleCenter(anchor: V2, offset: V2) -> V2 { anchor + offset }
    public static func anchor(handleCenter: V2, offset: V2) -> V2 { handleCenter - offset }
}

public enum AimControlMath {
    public static func aOffset(
        anchor: V2,
        screenWidth: Float,
        screenHeight: Float,
        desiredDistancePt: Float,
        marginPt: Float
    ) -> V2 {
        HandleMath.offsetFor(
            id: "A",
            anchor: anchor,
            screenWidth: screenWidth,
            screenHeight: screenHeight,
            dx: desiredDistancePt * 0.848,
            dy: desiredDistancePt * 0.530,
            margin: marginPt
        )
    }
}

public enum PrecisionCenterMath {
    public static func dragHandleCenter(
        startCenter: V2,
        touchDeltaX: Float,
        touchDeltaY: Float,
        gain: Float,
        handleSize: Float,
        screenWidth: Float,
        screenHeight: Float
    ) -> V2 {
        let factor = gain.clamped(to: 0.05...3.0)
        let half = handleSize * 0.5
        let maxX = max(screenWidth - half, half)
        let maxY = max(screenHeight - half, half)
        let x = (startCenter.x + touchDeltaX * factor).clamped(to: half...maxX)
        let y = (startCenter.y + touchDeltaY * factor).clamped(to: half...maxY)
        return V2(x, y)
    }

    public static func aimingPoint(handleCenter: V2, handleOffset: V2) -> V2 {
        HandleMath.anchor(handleCenter: handleCenter, offset: handleOffset)
    }
}
