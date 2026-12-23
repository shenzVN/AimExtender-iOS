import Foundation

/// Six apertures and physical jaw facets, specified in NORMALIZED table proportions (V1.9).
public struct PocketLayout: Equatable, Codable {
    public var cornerMouth: Float
    public var middleMouth: Float
    public var cornerJaw: Float
    public var middleJaw: Float
    /// Signed tilt: +1 = protruding bevel (V1.8), 0 = straight, -1 = recessed/inward bevel (V1.9).
    public var cornerJawDirection: Float
    public var middleJawDirection: Float
    public var leftMiddleOffset: Float
    public var rightMiddleOffset: Float

    public init(
        cornerMouth: Float = 0.11,
        middleMouth: Float = 0.100,
        cornerJaw: Float = 0.02,
        middleJaw: Float = 0.03,
        cornerJawDirection: Float = 1.0,
        middleJawDirection: Float = 1.0,
        leftMiddleOffset: Float = 0.0,
        rightMiddleOffset: Float = 0.0
    ) {
        self.cornerMouth = cornerMouth
        self.middleMouth = middleMouth
        self.cornerJaw = cornerJaw
        self.middleJaw = middleJaw
        self.cornerJawDirection = cornerJawDirection
        self.middleJawDirection = middleJawDirection
        self.leftMiddleOffset = leftMiddleOffset
        self.rightMiddleOffset = rightMiddleOffset
    }

    public func safe() -> PocketLayout {
        PocketLayout(
            cornerMouth: cornerMouth.clamped(to: 0.055...0.20),
            middleMouth: middleMouth.clamped(to: 0.045...0.22),
            cornerJaw: cornerJaw.clamped(to: 0.0...0.055),
            middleJaw: middleJaw.clamped(to: 0.0...0.055),
            cornerJawDirection: cornerJawDirection.clamped(to: -1.0...1.0),
            middleJawDirection: middleJawDirection.clamped(to: -1.0...1.0),
            leftMiddleOffset: leftMiddleOffset.clamped(to: -0.16...0.16),
            rightMiddleOffset: rightMiddleOffset.clamped(to: -0.16...0.16)
        )
    }
}

public struct PocketJawSegment: Equatable {
    public let a: V2
    public let b: V2
    public let jaw: Bool
}

public struct PocketOpening: Equatable {
    public let a: V2
    public let b: V2
    public let pocket: PocketPosition
    public let outward: V2
}

public struct PocketShape: Equatable {
    public let cushions: [PocketJawSegment]
    public let openings: [PocketOpening]
}

public enum PocketJawMath {
    private static let eps: Float = 0.0001

    private struct Impact {
        let t: Float
        let normal: V2
    }

    public static func shape(table: Box2, layout: PocketLayout) -> PocketShape {
        guard table.valid(), table.width >= 10, table.height >= 10 else {
            return PocketShape(cushions: [], openings: [])
        }
        let portrait = table.height >= table.width
        let b = portrait ? table : Box2(left: table.top, top: table.left, right: table.bottom, bottom: table.right)

        func world(_ p: V2) -> V2 { portrait ? p : V2(p.y, p.x) }
        func pocketPosition(_ p: PocketPosition) -> PocketPosition {
            if portrait { return p }
            switch p {
            case .topLeft: return .topLeft
            case .topRight: return .bottomLeft
            case .bottomLeft: return .topRight
            case .bottomRight: return .bottomRight
            case .leftMiddle: return .topMiddle
            case .rightMiddle: return .bottomMiddle
            default: return p
            }
        }

        let c = layout.safe()
        let w = b.width
        let h = b.height
        let cornerX = w * c.cornerMouth
        let cornerY = h * c.cornerMouth
        let cornerDx = w * c.cornerJaw
        let cornerDy = h * c.cornerJaw
        let sideDx = w * c.middleJaw
        let sideDy = h * c.middleJaw
        let cornerTilt = c.cornerJawDirection
        let middleTilt = c.middleJawDirection
        let sideHalf = h * c.middleMouth * 0.5
        let leftMid = b.top + h * (0.5 + c.leftMiddleOffset)
        let rightMid = b.top + h * (0.5 + c.rightMiddleOffset)

        var walls: [PocketJawSegment] = []
        var holes: [PocketOpening] = []

        func wall(_ a: V2, _ z: V2, jaw: Bool = false) {
            if (a - z).length() > eps {
                walls.append(PocketJawSegment(a: world(a), b: world(z), jaw: jaw))
            }
        }
        func gap(_ a: V2, _ z: V2, _ id: PocketPosition, _ outward: V2) {
            holes.append(PocketOpening(a: world(a), b: world(z), pocket: pocketPosition(id), outward: world(outward)))
        }

        let l = b.left, r = b.right, t = b.top, bot = b.bottom

        // Horizontal rails
        wall(V2(l + cornerX, t), V2(r - cornerX, t))
        wall(V2(l + cornerX, bot), V2(r - cornerX, bot))
        // Vertical rails interrupted by middle pockets
        wall(V2(l, t + cornerY), V2(l, leftMid - sideHalf - sideDy))
        wall(V2(l, leftMid + sideHalf + sideDy), V2(l, bot - cornerY))
        wall(V2(r, t + cornerY), V2(r, rightMid - sideHalf - sideDy))
        wall(V2(r, rightMid + sideHalf + sideDy), V2(r, bot - cornerY))

        func corner(_ x: Float, _ y: Float, _ sx: Float, _ sy: Float, _ id: PocketPosition) {
            let a = V2(x + sx * cornerX, y)
            let b1 = V2(x + sx * (cornerX - cornerDx * cornerTilt), y + sy * cornerDy)
            let d = V2(x, y + sy * cornerY)
            let b2 = V2(x + sx * cornerDx, y + sy * (cornerY - cornerDy * cornerTilt))
            wall(a, b1, jaw: true)
            wall(d, b2, jaw: true)
            gap(b1, b2, id, V2(-sx, -sy).unit())
        }
        corner(l, t, 1, 1, .topLeft)
        corner(r, t, -1, 1, .topRight)
        corner(l, bot, 1, -1, .bottomLeft)
        corner(r, bot, -1, -1, .bottomRight)

        func side(_ x: Float, _ y: Float, _ sx: Float, _ id: PocketPosition) {
            let topBase = V2(x, y - sideHalf - sideDy)
            let topTip = V2(x + sx * sideDx, y - sideHalf - (1.0 - middleTilt) * sideDy)
            let botBase = V2(x, y + sideHalf + sideDy)
            let botTip = V2(x + sx * sideDx, y + sideHalf + (1.0 - middleTilt) * sideDy)
            wall(topBase, topTip, jaw: true)
            wall(botBase, botTip, jaw: true)
            gap(topTip, botTip, id, V2(-sx, 0))
        }
        side(l, leftMid, 1, .leftMiddle)
        side(r, rightMid, -1, .rightMiddle)

        return PocketShape(cushions: walls, openings: holes)
    }

    private static func cross(_ a: V2, _ b: V2) -> Float {
        a.x * b.y - a.y * b.x
    }

    private static func crossing(p: V2, d: V2, g: PocketOpening) -> Float? {
        if d.dot(g.outward) < 0.00001 { return nil }
        let s = g.b - g.a
        let den = cross(d, s)
        if abs(den) < eps { return nil }
        let q = g.a - p
        let t = cross(q, s) / den
        let u = cross(q, d) / den
        return (t > eps && u >= 0 && u <= 1) ? t : nil
    }

    private static func collision(p: V2, d: V2, r: Float, s: PocketJawSegment) -> Impact? {
        let edge = s.b - s.a
        let length = edge.length()
        if length < eps { return nil }
        let tangent = edge * (1.0 / length)
        let normal = V2(-tangent.y, tangent.x)
        let signed = (p - s.a).dot(normal)
        let velocity = d.dot(normal)
        var best: Impact?

        if abs(velocity) > eps {
            for sign: Float in [-1.0, 1.0] {
                if velocity * sign >= -eps { continue }
                let t = (sign * r - signed) / velocity
                if !t.isFinite || t < eps { continue }
                let point = p + d * t
                let along = (point - s.a).dot(tangent)
                if along >= -0.0001 && along <= length + 0.0001 {
                    if best == nil || t < best!.t {
                        best = Impact(t: t, normal: normal * sign)
                    }
                }
            }
        }

        for tip in [s.a, s.b] {
            let delta = p - tip
            let b = delta.dot(d)
            let c = delta.dot(delta) - r * r
            let discriminant = b * b - c
            if discriminant < 0 { continue }
            let t = -b - sqrt(discriminant)
            if !t.isFinite || t < eps { continue }
            let hit = p + d * t
            let hitN = (hit - tip).unit()
            if hitN.length() < eps || hitN.dot(d) >= -eps { continue }
            if best == nil || t < best!.t {
                best = Impact(t: t, normal: hitN)
            }
        }
        return best
    }

    public static func trace(
        start: V2,
        direction: V2,
        table: Box2,
        ballRadius: Float,
        maxBounces: Int,
        layout: PocketLayout
    ) -> CushionPath {
        var points: [V2] = [start]
        var bounces: [V2] = []
        var sides: [CushionSide] = []
        let r = max(ballRadius, 0)
        let center = table.inset(r)
        let obstacles = shape(table: table, layout: layout)
        guard center.valid(), !obstacles.cushions.isEmpty else {
            return CushionPath(points: points, bouncePoints: bounces, pocketReached: false, hitSides: sides)
        }
        if start.x < center.left - 0.01 || start.x > center.right + 0.01 ||
           start.y < center.top - 0.01 || start.y > center.bottom + 0.01 {
            return CushionPath(points: points, bouncePoints: bounces, pocketReached: false, hitSides: sides)
        }

        var p = start
        var d = direction.unit()
        if d.length() < eps {
            return CushionPath(points: points, bouncePoints: bounces, pocketReached: false, hitSides: sides)
        }

        let count = min(max(maxBounces, 0), 5)
        for index in 0...count {
            var impact: Impact?
            for wall in obstacles.cushions {
                if let test = collision(p: p, d: d, r: r, s: wall) {
                    if impact == nil || test.t < impact!.t {
                        impact = test
                    }
                }
            }
            var pocketTime = Float.infinity
            var pocket: PocketPosition?
            for opening in obstacles.openings {
                if let t = crossing(p: p, d: d, g: opening), t < pocketTime {
                    pocketTime = t
                    pocket = opening.pocket
                }
            }
            if let hitPocket = pocket, pocketTime < (impact?.t ?? Float.infinity) - 0.001 {
                points.append(p + d * pocketTime)
                return CushionPath(points: points, bouncePoints: bounces, pocketReached: true, hitSides: sides, pocket: hitPocket)
            }
            guard let wall = impact else {
                return CushionPath(points: points, bouncePoints: bounces, pocketReached: false, hitSides: sides)
            }
            let q = p + d * wall.t
            points.append(q)
            let side: CushionSide
            if abs(wall.normal.x) >= abs(wall.normal.y) {
                side = wall.normal.x > 0 ? .left : .right
            } else {
                side = wall.normal.y > 0 ? .top : .bottom
            }
            sides.append(side)
            if index == count {
                return CushionPath(points: points, bouncePoints: bounces, pocketReached: false, hitSides: sides)
            }
            bounces.append(q)
            d = (d - wall.normal * (2.0 * d.dot(wall.normal))).unit()
            p = q
        }
        return CushionPath(points: points, bouncePoints: bounces, pocketReached: false, hitSides: sides)
    }
}
