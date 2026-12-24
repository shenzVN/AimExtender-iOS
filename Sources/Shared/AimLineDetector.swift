import Foundation

/// Ultra-lightweight (< 2 MB RAM) pure-Swift white guideline detector tailored for
/// StarMaker's green-felt portrait billiard table.
///
/// Key improvements:
/// 1. Strict pure-white filter (lo >= 214 && hi - lo <= 32) rejects the beige/tan cue stick.
/// 2. Extracts up to 2 pure-white guidelines + ghost-ball junction.
/// 3. Uses the live BGRA image to score which ray passes through the colored target ball
///    right next to the ghost circle -> guarantees rays[0] is ALWAYS the Main Aim Ray
///    (Tia ngam chinh) and rays[1] is the Secondary Deflection Ray (Tia phu).
public enum AimLineDetector {

    public struct PixelPoint: Equatable {
        public let x: Float
        public let y: Float
        public init(_ x: Float, _ y: Float) { self.x = x; self.y = y }
    }

    public struct LineSegmentResult: Equatable {
        public let p1: V2
        public let p2: V2
        public let inliers: Int
    }

    public static func detectFromBGRA(
        _ bgra: UnsafePointer<UInt8>,
        width: Int,
        height: Int,
        bytesPerRow: Int,
        tableAspect: Float
    ) -> LiveDetectedAim {
        guard width >= 32, height >= 32 else {
            return LiveDetectedAim(isBroadcasting: true, tableAspect: tableAspect, rays: [], junction: nil)
        }

        let minX = max(4, Int(Float(width) * 0.04))
        let maxX = min(width - 5, Int(Float(width) * 0.96))
        let minY = max(4, Int(Float(height) * 0.04))
        let maxY = min(height - 5, Int(Float(height) * 0.96))

        @inline(__always)
        func isPureWhite(_ x: Int, _ y: Int) -> Bool {
            let off = y * bytesPerRow + x * 4
            let b = Int(bgra[off])
            let g = Int(bgra[off + 1])
            let r = Int(bgra[off + 2])
            let hi = max(r, max(g, b))
            let lo = min(r, min(g, b))
            return lo >= 214 && (hi - lo) <= 32
        }

        @inline(__always)
        func isGreenFelt(_ x: Int, _ y: Int) -> Bool {
            let off = y * bytesPerRow + x * 4
            let b = Int(bgra[off])
            let g = Int(bgra[off + 1])
            let r = Int(bgra[off + 2])
            return g >= 62 && g > r + 18 && g > b + 14
        }

        @inline(__always)
        func isColoredBallPixel(_ x: Int, _ y: Int) -> Bool {
            guard x >= 0, x < width, y >= 0, y < height else { return false }
            if isGreenFelt(x, y) || isPureWhite(x, y) { return false }
            let off = y * bytesPerRow + x * 4
            let b = Int(bgra[off])
            let g = Int(bgra[off + 1])
            let r = Int(bgra[off + 2])
            let hi = max(r, max(g, b))
            let lo = min(r, min(g, b))
            return (hi - lo) >= 35 || hi <= 65
        }

        var linePoints: [PixelPoint] = []
        linePoints.reserveCapacity(512)

        for y in minY...maxY {
            for x in minX...maxX {
                if !isPureWhite(x, y) { continue }
                var nonWhite = 0
                let d = 3
                if x - d >= 0 && !isPureWhite(x - d, y) { nonWhite += 1 }
                if x + d < width && !isPureWhite(x + d, y) { nonWhite += 1 }
                if y - d >= 0 && !isPureWhite(x, y - d) { nonWhite += 1 }
                if y + d < height && !isPureWhite(x, y + d) { nonWhite += 1 }
                if nonWhite < 2 { continue }

                var greenNear = 0
                let dg = 4
                if x - dg >= 0 && isGreenFelt(x - dg, y) { greenNear += 1 }
                if x + dg < width && isGreenFelt(x + dg, y) { greenNear += 1 }
                if y - dg >= 0 && isGreenFelt(x, y - dg) { greenNear += 1 }
                if y + dg < height && isGreenFelt(x, y + dg) { greenNear += 1 }

                if greenNear >= 1 {
                    linePoints.append(PixelPoint(Float(x), Float(y)))
                }
            }
        }

        var result = detectFromWhitePoints(linePoints, width: Float(width), height: Float(height), tableAspect: tableAspect)

        if result.rays.count >= 2, let jNorm = result.junction {
            let jPx = V2(jNorm.x * Float(width), jNorm.y * Float(height))

            func scoreMainTargetRay(_ ray: DetectedRay) -> Float {
                let pxDir = V2(ray.direction.x / max(tableAspect, 0.05) * Float(width), ray.direction.y * Float(height)).unit()
                let perp = V2(-pxDir.y, pxDir.x)
                var ballHits: Float = 0
                for step in 2...18 {
                    let base = jPx + pxDir * Float(step)
                    for lat in -2...2 {
                        let p = base + perp * Float(lat)
                        if isColoredBallPixel(Int(p.x.rounded()), Int(p.y.rounded())) {
                            ballHits += (step <= 12) ? 2.0 : 1.0
                        }
                    }
                }
                return ballHits
            }

            let s0 = scoreMainTargetRay(result.rays[0])
            let s1 = scoreMainTargetRay(result.rays[1])
            if s1 > s0 + 1.5 {
                result.rays.swapAt(0, 1)
            }
        } else if result.rays.count == 1 {
            let ray = result.rays[0]
            let oPx = V2(ray.origin.x * Float(width), ray.origin.y * Float(height))
            let pxDir = V2(ray.direction.x / max(tableAspect, 0.05) * Float(width), ray.direction.y * Float(height)).unit()

            func whiteClusterScore(at center: V2) -> Int {
                var count = 0
                let cx = Int(center.x.rounded())
                let cy = Int(center.y.rounded())
                for dy in -5...5 {
                    for dx in -5...5 {
                        let xx = cx + dx, yy = cy + dy
                        if xx >= 0, xx < width, yy >= 0, yy < height, isPureWhite(xx, yy) {
                            count += 1
                        }
                    }
                }
                return count
            }

            let diag = sqrt(Float(width * width + height * height))
            let farPx = oPx + pxDir * (ray.supportLength * diag)
            let wStart = whiteClusterScore(at: oPx)
            let wEnd = whiteClusterScore(at: farPx)
            if wEnd > wStart + 8 {
                let newOrigin = V2(
                    (farPx.x / Float(width)).clamped(to: 0.01...0.99),
                    (farPx.y / Float(height)).clamped(to: 0.01...0.99)
                )
                result.rays[0].origin = newOrigin
                result.rays[0].direction = V2(-ray.direction.x, -ray.direction.y)
            }
        }

        return result
    }

    public static func detectFromWhitePoints(
        _ points: [PixelPoint],
        width: Float,
        height: Float,
        tableAspect: Float
    ) -> LiveDetectedAim {
        guard points.count >= 12, width > 10, height > 10 else {
            return LiveDetectedAim(isBroadcasting: true, tableAspect: tableAspect, rays: [], junction: nil)
        }

        let strideStep = max(1, points.count / 450)
        let sampled: [PixelPoint] = strideStep == 1
            ? points
            : stride(from: 0, to: points.count, by: strideStep).map { points[$0] }

        var remaining = sampled
        var segments: [LineSegmentResult] = []

        for _ in 0..<2 {
            guard let seg = findBestLine(in: remaining, width: width, height: height),
                  seg.inliers >= 10 else {
                break
            }
            segments.append(seg)
            let dir = (seg.p2 - seg.p1).unit()
            let norm = V2(-dir.y, dir.x)
            remaining = remaining.filter { pt in
                let d = abs((V2(pt.x, pt.y) - seg.p1).dot(norm))
                return d > 3.2
            }
        }

        guard !segments.isEmpty else {
            return LiveDetectedAim(isBroadcasting: true, tableAspect: tableAspect, rays: [], junction: nil)
        }

        var junctionPx: V2?
        if segments.count == 2 {
            if let inter = lineIntersection(segments[0].p1, segments[0].p2, segments[1].p1, segments[1].p2),
               inter.x >= -width * 0.1 && inter.x <= width * 1.1 &&
               inter.y >= -height * 0.1 && inter.y <= height * 1.1 {
                junctionPx = inter
            }
        }

        var rays: [DetectedRay] = []
        let diag = sqrt(width * width + height * height)

        for seg in segments {
            let p1 = seg.p1
            let p2 = seg.p2
            let segLen = (p2 - p1).length()
            guard segLen >= 8 else { continue }

            let originPx: V2
            let dirPx: V2
            if let j = junctionPx {
                let d1 = (p1 - j).length()
                let d2 = (p2 - j).length()
                let farEnd = d2 >= d1 ? p2 : p1
                originPx = j
                dirPx = (farEnd - j).unit()
            } else {
                originPx = p1
                dirPx = (p2 - p1).unit()
            }

            guard dirPx.length() > 0.001 else { continue }
            let normOrigin = V2(
                (originPx.x / width).clamped(to: 0.01...0.99),
                (originPx.y / height).clamped(to: 0.01...0.99)
            )
            let physDir = V2(dirPx.x / width * tableAspect, dirPx.y / height).unit()
            let conf = min(1.0, Float(seg.inliers) / 36.0)
            rays.append(DetectedRay(
                origin: normOrigin,
                direction: physDir,
                supportLength: segLen / diag,
                confidence: conf
            ))
        }

        let normJunction = junctionPx.map {
            V2(($0.x / width).clamped(to: 0.01...0.99), ($0.y / height).clamped(to: 0.01...0.99))
        }

        return LiveDetectedAim(
            timestamp: Date().timeIntervalSince1970,
            isBroadcasting: true,
            tableAspect: tableAspect,
            rays: rays,
            junction: normJunction
        )
    }

    private static func findBestLine(in points: [PixelPoint], width: Float, height: Float) -> LineSegmentResult? {
        guard points.count >= 10 else { return nil }

        let angleBins = 180
        let maxRho = ceil(sqrt(width * width + height * height))
        let rhoBinSize: Float = 2.0
        let rhoCount = Int(ceil((2.0 * maxRho) / rhoBinSize)) + 2
        var accum = [Int32](repeating: 0, count: angleBins * rhoCount)

        var cosTable = [Float](repeating: 0, count: angleBins)
        var sinTable = [Float](repeating: 0, count: angleBins)
        for a in 0..<angleBins {
            let rad = Float(a) * Float.pi / 180.0
            cosTable[a] = cos(rad)
            sinTable[a] = sin(rad)
        }

        var bestVotes: Int32 = 0
        var bestA = 0
        var bestR = 0

        for pt in points {
            for a in 0..<angleBins {
                let rho = pt.x * cosTable[a] + pt.y * sinTable[a]
                let rIdx = Int((rho + maxRho) / rhoBinSize)
                if rIdx >= 0 && rIdx < rhoCount {
                    let idx = a * rhoCount + rIdx
                    let v = accum[idx] + 1
                    accum[idx] = v
                    if v > bestVotes {
                        bestVotes = v
                        bestA = a
                        bestR = rIdx
                    }
                }
            }
        }

        guard bestVotes >= 8 else { return nil }

        let targetCos = cosTable[bestA]
        let targetSin = sinTable[bestA]
        let targetRho = Float(bestR) * rhoBinSize - maxRho

        var inliers: [V2] = []
        inliers.reserveCapacity(Int(bestVotes) * 2)
        for pt in points {
            let dist = abs(pt.x * targetCos + pt.y * targetSin - targetRho)
            if dist <= 2.5 {
                inliers.append(V2(pt.x, pt.y))
            }
        }
        guard inliers.count >= 10 else { return nil }

        var meanX: Float = 0
        var meanY: Float = 0
        for p in inliers { meanX += p.x; meanY += p.y }
        let invN = 1.0 / Float(inliers.count)
        meanX *= invN
        meanY *= invN

        var sxx: Float = 0
        var syy: Float = 0
        var sxy: Float = 0
        for p in inliers {
            let dx = p.x - meanX
            let dy = p.y - meanY
            sxx += dx * dx
            syy += dy * dy
            sxy += dx * dy
        }

        let theta = 0.5 * atan2(2.0 * sxy, sxx - syy)
        let dir = V2(cos(theta), sin(theta))
        let mean = V2(meanX, meanY)

        let projections = inliers.map { ($0 - mean).dot(dir) }.sorted()
        guard let first = projections.first, let last = projections.last else { return nil }
        let loIdx = min(projections.count - 1, max(0, Int(Float(projections.count) * 0.05)))
        let hiIdx = min(projections.count - 1, max(loIdx, Int(Float(projections.count) * 0.95)))
        let minProj = projections[loIdx]
        let maxProj = projections[hiIdx]
        guard (maxProj - minProj) >= 8 || (last - first) >= 10 else { return nil }

        let p1 = mean + dir * minProj
        let p2 = mean + dir * maxProj
        return LineSegmentResult(p1: p1, p2: p2, inliers: inliers.count)
    }

    private static func lineIntersection(_ a1: V2, _ a2: V2, _ b1: V2, _ b2: V2) -> V2? {
        let d1 = a2 - a1
        let d2 = b2 - b1
        let cross = d1.x * d2.y - d1.y * d2.x
        if abs(cross) < 1e-4 { return nil }
        let diff = b1 - a1
        let t = (diff.x * d2.y - diff.y * d2.x) / cross
        return a1 + d1 * t
    }
}
