import Foundation

public enum CushionSide: String, Equatable, Codable {
    case left, top, right, bottom
}

public struct CushionProfile: Equatable {
    public var stopAtPockets: Bool
    public var pocketHalfWidthRadii: Float
    public var pocketLayout: PocketLayout?

    public init(
        stopAtPockets: Bool = true,
        pocketHalfWidthRadii: Float = 2.0,
        pocketLayout: PocketLayout? = nil
    ) {
        self.stopAtPockets = stopAtPockets
        self.pocketHalfWidthRadii = pocketHalfWidthRadii
        self.pocketLayout = pocketLayout
    }
}

public enum PocketPosition: String, Equatable, Codable {
    case topLeft, topRight, bottomLeft, bottomRight
    case leftMiddle, rightMiddle, topMiddle, bottomMiddle
}

public struct CushionPath: Equatable {
    public let points: [V2]
    public let bouncePoints: [V2]
    public let pocketReached: Bool
    public let hitSides: [CushionSide]
    public let pocket: PocketPosition?

    public init(
        points: [V2],
        bouncePoints: [V2],
        pocketReached: Bool,
        hitSides: [CushionSide],
        pocket: PocketPosition? = nil
    ) {
        self.points = points
        self.bouncePoints = bouncePoints
        self.pocketReached = pocketReached
        self.hitSides = hitSides
        self.pocket = pocket
    }
}

public enum AdvancedBankMath {
    private static let eps: Float = 1e-4

    private struct RailContact {
        let point: V2
        let side: CushionSide
        let t: Float
    }

    private static func firstContact(p: V2, d: V2, bounds: Box2) -> RailContact? {
        guard bounds.valid(), d.length() >= eps else { return nil }
        var best: RailContact?

        func consider(_ t: Float, _ side: CushionSide) {
            guard t.isFinite && t > eps else { return }
            let q = p + d * t
            if q.x < bounds.left - 0.02 || q.x > bounds.right + 0.02 ||
               q.y < bounds.top - 0.02 || q.y > bounds.bottom + 0.02 {
                return
            }
            if best == nil || t < best!.t {
                best = RailContact(
                    point: V2(
                        q.x.clamped(to: bounds.left...bounds.right),
                        q.y.clamped(to: bounds.top...bounds.bottom)
                    ),
                    side: side,
                    t: t
                )
            }
        }

        if d.x < -eps { consider((bounds.left - p.x) / d.x, .left) }
        if d.x > eps { consider((bounds.right - p.x) / d.x, .right) }
        if d.y < -eps { consider((bounds.top - p.y) / d.y, .top) }
        if d.y > eps { consider((bounds.bottom - p.y) / d.y, .bottom) }
        return best
    }

    public static func outgoing(incoming: V2, side: CushionSide) -> V2 {
        let d = incoming.unit()
        if d.length() < eps { return V2(0, 0) }
        switch side {
        case .left, .right: return V2(-d.x, d.y)
        case .top, .bottom: return V2(d.x, -d.y)
        }
    }

    public static func pocketAt(point: V2, side: CushionSide, bounds: Box2, halfWidth: Float) -> PocketPosition? {
        guard bounds.valid(), halfWidth >= 0 else { return nil }
        let x = point.x
        let y = point.y
        let verticalTable = bounds.height >= bounds.width

        switch side {
        case .top:
            if abs(x - bounds.left) <= halfWidth { return .topLeft }
            if abs(x - bounds.right) <= halfWidth { return .topRight }
            if !verticalTable && abs(x - (bounds.left + bounds.right) * 0.5) <= halfWidth { return .topMiddle }
            return nil
        case .bottom:
            if abs(x - bounds.left) <= halfWidth { return .bottomLeft }
            if abs(x - bounds.right) <= halfWidth { return .bottomRight }
            if !verticalTable && abs(x - (bounds.left + bounds.right) * 0.5) <= halfWidth { return .bottomMiddle }
            return nil
        case .left:
            if abs(y - bounds.top) <= halfWidth { return .topLeft }
            if abs(y - bounds.bottom) <= halfWidth { return .bottomLeft }
            if verticalTable && abs(y - (bounds.top + bounds.bottom) * 0.5) <= halfWidth { return .leftMiddle }
            return nil
        case .right:
            if abs(y - bounds.top) <= halfWidth { return .topRight }
            if abs(y - bounds.bottom) <= halfWidth { return .bottomRight }
            if verticalTable && abs(y - (bounds.top + bounds.bottom) * 0.5) <= halfWidth { return .rightMiddle }
            return nil
        }
    }

    private static func nearPocket(hit: RailContact, centerBounds: Box2, radius: Float, profile: CushionProfile) -> PocketPosition? {
        guard profile.stopAtPockets else { return nil }
        let halfWidth = max(radius, 1.0) * profile.pocketHalfWidthRadii.clamped(to: 0.5...5.0)
        return pocketAt(point: hit.point, side: hit.side, bounds: centerBounds, halfWidth: halfWidth)
    }

    public static func trace(
        start: V2,
        direction: V2,
        table: Box2,
        radius: Float,
        maxBounces: Int,
        profile: CushionProfile = CushionProfile()
    ) -> CushionPath {
        if profile.stopAtPockets, let layout = profile.pocketLayout {
            return PocketJawMath.trace(
                start: start,
                direction: direction,
                table: table,
                ballRadius: radius,
                maxBounces: maxBounces,
                layout: layout
            )
        }

        var points: [V2] = [start]
        var bounces: [V2] = []
        var sides: [CushionSide] = []
        let bounds = table.inset(max(radius, 0))
        guard bounds.valid() else {
            return CushionPath(points: points, bouncePoints: bounces, pocketReached: false, hitSides: sides)
        }
        if start.x < bounds.left - 0.01 || start.x > bounds.right + 0.01 ||
           start.y < bounds.top - 0.01 || start.y > bounds.bottom + 0.01 {
            return CushionPath(points: points, bouncePoints: bounces, pocketReached: false, hitSides: sides)
        }

        var p = start
        var d = direction.unit()
        if d.length() < eps {
            return CushionPath(points: points, bouncePoints: bounces, pocketReached: false, hitSides: sides)
        }

        let limit = min(max(maxBounces, 0), 5)
        for index in 0...limit {
            guard let contact = firstContact(p: p, d: d, bounds: bounds) else { break }
            points.append(contact.point)
            sides.append(contact.side)
            if let pocket = nearPocket(hit: contact, centerBounds: bounds, radius: radius, profile: profile) {
                return CushionPath(points: points, bouncePoints: bounces, pocketReached: true, hitSides: sides, pocket: pocket)
            }
            if index == limit { break }
            bounces.append(contact.point)
            p = contact.point
            d = outgoing(incoming: d, side: contact.side)
        }
        return CushionPath(points: points, bouncePoints: bounces, pocketReached: false, hitSides: sides)
    }
}
