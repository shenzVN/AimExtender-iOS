import Foundation

/// Pure Swift 2D geometry ported from Android AimExtender v1.9.
public struct V2: Equatable, Codable, Hashable {
    public var x: Float
    public var y: Float

    public init(_ x: Float, _ y: Float) {
        self.x = x
        self.y = y
    }

    public static func + (lhs: V2, rhs: V2) -> V2 { V2(lhs.x + rhs.x, lhs.y + rhs.y) }
    public static func - (lhs: V2, rhs: V2) -> V2 { V2(lhs.x - rhs.x, lhs.y - rhs.y) }
    public static func * (lhs: V2, rhs: Float) -> V2 { V2(lhs.x * rhs, lhs.y * rhs) }

    public func dot(_ o: V2) -> Float { x * o.x + y * o.y }
    public func length() -> Float { Float(hypot(Double(x), Double(y))) }
    public func unit() -> V2 {
        let len = length()
        return len > 1e-4 ? self * (1.0 / len) : V2(0, 0)
    }
}

public struct Box2: Equatable, Codable {
    public var left: Float
    public var top: Float
    public var right: Float
    public var bottom: Float

    public init(left: Float, top: Float, right: Float, bottom: Float) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }

    public var width: Float { right - left }
    public var height: Float { bottom - top }

    public func inset(_ d: Float) -> Box2 {
        Box2(left: left + d, top: top + d, right: right - d, bottom: bottom - d)
    }

    public func valid() -> Bool {
        right > left && bottom > top
    }
}

public struct Bounce: Equatable {
    public let point: V2
    public let directionAfter: V2

    public init(point: V2, directionAfter: V2) {
        self.point = point
        self.directionAfter = directionAfter
    }
}

public struct PredictedShot: Equatable {
    public let cuePath: [V2]
    public let target: V2?
    public let cueContactCenter: V2?
    public let targetDirection: V2?
    public let railContacts: [V2]
}

public enum AimMath {
    public static func hitRail(start: V2, d: V2, rect: Box2) -> Bounce? {
        guard rect.valid() else { return nil }
        var nearest = Float.infinity
        var norm = V2(0, 0)

        if abs(d.x) > 1e-5 {
            let xEdges: [(Float, V2)] = [(rect.left, V2(1, 0)), (rect.right, V2(-1, 0))]
            for (edge, normal) in xEdges {
                let t = (edge - start.x) / d.x
                let y = start.y + t * d.y
                if t > 1e-3 && t < nearest && y >= rect.top - 0.01 && y <= rect.bottom + 0.01 {
                    nearest = t
                    norm = normal
                }
            }
        }
        if abs(d.y) > 1e-5 {
            let yEdges: [(Float, V2)] = [(rect.top, V2(0, 1)), (rect.bottom, V2(0, -1))]
            for (edge, normal) in yEdges {
                let t = (edge - start.y) / d.y
                let x = start.x + t * d.x
                if t > 1e-3 && t < nearest && x >= rect.left - 0.01 && x <= rect.right + 0.01 {
                    nearest = t
                    norm = normal
                }
            }
        }
        guard nearest.isFinite else { return nil }
        let hitPoint = start + d * nearest
        let reflected = (d - norm * (2.0 * d.dot(norm))).unit()
        return Bounce(point: hitPoint, directionAfter: reflected)
    }

    public static func trace(start: V2, direction: V2, table: Box2, ballRadius: Float, bounceCount: Int) -> [V2] {
        let rect = table.inset(ballRadius)
        guard rect.valid() else { return [start] }
        var pts: [V2] = [start]
        var pos = start
        var d = direction.unit()
        if d.length() < 1e-5 { return pts }
        let steps = min(max(bounceCount, 0), 5) + 1
        for _ in 0..<steps {
            guard let b = hitRail(start: pos, d: d, rect: rect) else { return pts }
            pts.append(b.point)
            d = b.directionAfter
            pos = b.point + d * 0.02
        }
        return pts
    }

    public static func bounceCenters(start: V2, direction: V2, table: Box2, radius: Float, count: Int) -> [V2] {
        let clamped = min(max(count, 0), 5)
        return Array(trace(start: start, direction: direction, table: table, ballRadius: radius, bounceCount: count).dropFirst().prefix(clamped))
    }

    public static func ghostBall(target: V2, desiredTargetDirection: V2, radius: Float) -> V2 {
        target - desiredTargetDirection.unit() * (radius * 2.0)
    }

    public static func rayCircle(p: V2, d: V2, target: V2, sumR: Float) -> Float? {
        let unit = d.unit()
        let v = target - p
        let proj = v.dot(unit)
        let delta = proj * proj - (v.dot(v) - sumR * sumR)
        if delta < 0 { return nil }
        let t = proj - sqrt(delta)
        return t > 0.01 ? t : nil
    }

    public static func predictShot(
        cue: V2,
        direction: V2,
        targets: [V2],
        table: Box2,
        radius: Float,
        maxBounces: Int
    ) -> PredictedShot {
        let inside = table.inset(radius)
        guard inside.valid() else {
            return PredictedShot(cuePath: [cue], target: nil, cueContactCenter: nil, targetDirection: nil, railContacts: [])
        }
        var path: [V2] = [cue]
        var rails: [V2] = []
        var pos = cue
        var dir = direction.unit()
        if dir.length() < 0.001 {
            return PredictedShot(cuePath: path, target: nil, cueContactCenter: nil, targetDirection: nil, railContacts: rails)
        }
        let limit = min(max(maxBounces, 0), 5)
        for step in 0...limit {
            guard let rail = hitRail(start: pos, d: dir, rect: inside) else {
                return PredictedShot(cuePath: path, target: nil, cueContactCenter: nil, targetDirection: nil, railContacts: rails)
            }
            let railDistance = (rail.point - pos).length()
            var bestHit: (ball: V2, t: Float)?
            for ball in targets {
                if let t = rayCircle(p: pos, d: dir, target: ball, sumR: 2.0 * radius),
                   t > radius * 0.08 && t < railDistance - 0.05 {
                    if bestHit == nil || t < bestHit!.t {
                        bestHit = (ball, t)
                    }
                }
            }
            if let first = bestHit {
                let at = pos + dir * first.t
                path.append(at)
                let targetVelocity = (first.ball - at).unit()
                return PredictedShot(cuePath: path, target: first.ball, cueContactCenter: at, targetDirection: targetVelocity, railContacts: rails)
            }
            path.append(rail.point)
            if step < maxBounces { rails.append(rail.point) }
            dir = rail.directionAfter
            pos = rail.point + dir * 0.03
        }
        return PredictedShot(cuePath: path, target: nil, cueContactCenter: nil, targetDirection: nil, railContacts: rails)
    }
}

extension Float {
    func clamped(to range: ClosedRange<Float>) -> Float {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
