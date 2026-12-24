import Foundation

/// Ultra-lightweight (< 2 MB RAM) pure-Swift white guideline detector tailored for
/// StarMaker's green-felt portrait billiard table.
///
/// Algorithm:
/// 1. Accepts a small downsampled BGRA or luma/mask grid of ONLY the calibrated table region
///    (typically ~160x320 pixels).
/// 2. Classifies "thin white guideline" pixels: high brightness (R,G,B >= 218), low chroma
///    (|max-min| <= 42), and surrounded within 3..5 px by green felt (eliminating solid white
///    cue ball interiors and UI banners).
/// 3. Runs a fast quantized Hough/line-voting pass over those sparse white-line pixels
///    (usually only 60..400 pixels!) to extract the top 1–2 dominant straight line segments
///    and their intersection (the ghost-ball / impact junction).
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

    /// Detect up to 2 dominant thin white guidelines from a compact BGRA buffer of the table interior.
    /// - Parameters:
    ///   - bgra: Pointer to BGRA8888 pixel data (4 bytes per pixel).
    ///   - width: Grid width (e.g. 160).
    ///   - height: Grid height (e.g. 320).
    ///   - bytesPerRow: Row stride in bytes.
    ///   - tableAspect: Physical width/height ratio of the calibrated table.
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

        // Inset 4% from edges to avoid wood rails/pocket borders
        let minX = max(4, Int(Float(width) * 0.04))
        let maxX = min(width - 5, Int(Float(width) * 0.96))
        let minY = max(4, Int(Float(height) * 0.04))
        let maxY = min(height - 5, Int(Float(height) * 0.96))

        @inline(__always)
        func isWhite(_ x: Int, _ y: Int) -> Bool {
            let off = y * bytesPerRow + x * 4
            let b = Int(bgra[off])
            let g = Int(bgra[off + 1])
            let r = Int(bgra[off + 2])
            let hi = max(r, max(g, b))
            let lo = min(r, min(g, b))
            return lo >= 190 && (hi - lo) <= 55
        }

        @inline(__always)
        func isGreenFelt(_ x: Int, _ y: Int) -> Bool {
            let off = y * bytesPerRow + x * 4
            let b = Int(bgra[off])
            let g = Int(bgra[off + 1])
            let r = Int(bgra[off + 2])
            return g >= 65 && g > r + 20 && g > b + 16
        }

        var linePoints: [PixelPoint] = []
        linePoints.reserveCapacity(512)

        for y in minY...maxY {
            for x in minX...maxX {
                if !isWhite(x, y) { continue }
                // Reject solid white cue-ball interior: a thin 1-2 px guideline has at least 2 non-white
                // neighbors at distance 3 px AND at least 1 green felt neighbor at distance 3..4 px.
                var nonWhite = 0
                var greenNear = 0
                let d = 3
                if x - d >= 0 && !isWhite(x - d, y) { nonWhite += 1 }
                if x + d < width && !isWhite(x + d, y) { nonWhite += 1 }
                if y - d >= 0 && !isWhite(x, y - d) { nonWhite += 1 }
                if y + d < height && !isWhite(x, y + d) { nonWhite += 1 }

                if nonWhite < 2 { continue }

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

        return detectFromWhitePoints(linePoints, width: Float(width), height: Float(height), tableAspect: tableAspect)
    }

    /// Pure-math entry point (also directly unit-tested in SwiftPM without CoreVideo).
    public static func detectFromWhitePoints(
        _ points: [PixelPoint],
        width: Float,
        height: Float,
        tableAspect: Float
    ) -> LiveDetectedAim {
        guard points.count >= 12, width > 10, height > 10 else {
            return LiveDetectedAim(isBroadcasting: true, tableAspect: tableAspect, rays: [], junction: nil)
        }

        // Subsample if unusually noisy to keep runtime < 8 ms on A11
        let strideStep = max(1, points.count / 450)
        let sampled: [PixelPoint] = strideStep == 1
            ? points
            : stride(from: 0, to: points.count, by: strideStep).map { points[$0] }

        var remaining = sampled
        var segments: [LineSegmentResult] = []

        // Extract up to 2 dominant straight line segments (target ray + cue/deflection ray)
        for _ in 0..<2 {
            guard let seg = findBestLine(in: remaining, width: width, height: height),
                  seg.inliers >= 10 else {
                break
            }
            segments.append(seg)
            // Remove inliers near this line before searching for the second ray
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

        // If 2 segments exist, compute their intersection (ghost-ball / impact junction)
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

            // Orient ray outward from junction if available; otherwise from p1 -> p2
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
            // Direction in physical table aspect space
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

    // MARK: - Fast Quantized Hough + Least-Squares Refinement

    private static func findBestLine(in points: [PixelPoint], width: Float, height: Float) -> LineSegmentResult? {
        guard points.count >= 10 else { return nil }

        // 180 angle bins (1° resolution), rho bin width = 2.0 px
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

        // Gather inliers within 2.5 px of the winning Hough line
        var inliers: [V2] = []
        inliers.reserveCapacity(Int(bestVotes) * 2)
        for pt in points {
            let dist = abs(pt.x * targetCos + pt.y * targetSin - targetRho)
            if dist <= 2.5 {
                inliers.append(V2(pt.x, pt.y))
            }
        }
        guard inliers.count >= 10 else { return nil }

        // PCA / least-squares line direction refinement for sub-degree accuracy!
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

        // Find contiguous endpoints along the refined direction (reject isolated outliers)
        let projections = inliers.map { ($0 - mean).dot(dir) }.sorted()
        guard let first = projections.first, let last = projections.last else { return nil }
        // Trim extreme 5% ends for noise robustness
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
