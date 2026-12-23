import XCTest
@testable import AimExtenderMath

final class AimExtenderMathTests: XCTestCase {
    private let portraitTable = Box2(left: 50, top: 100, right: 325, bottom: 650)

    func testFourWallReflection() {
        let path = AdvancedBankMath.trace(
            start: V2(180, 350),
            direction: V2(1, -0.5),
            table: portraitTable,
            radius: 10,
            maxBounces: 3,
            profile: CushionProfile(stopAtPockets: false)
        )
        XCTAssertEqual(path.points.count, 5) // start + 3 bounces + 1 terminal
        XCTAssertEqual(path.bouncePoints.count, 3)
        XCTAssertFalse(path.pocketReached)
    }

    func testPocketJawDirectionChangesBevelGeometry() {
        let protruding = PocketJawMath.shape(table: portraitTable, layout: PocketLayout(cornerJawDirection: 1.0, middleJawDirection: 1.0))
        let straight = PocketJawMath.shape(table: portraitTable, layout: PocketLayout(cornerJawDirection: 0.0, middleJawDirection: 0.0))
        let recessed = PocketJawMath.shape(table: portraitTable, layout: PocketLayout(cornerJawDirection: -1.0, middleJawDirection: -1.0))

        XCTAssertEqual(protruding.openings.count, 6)
        XCTAssertEqual(straight.openings.count, 6)
        XCTAssertEqual(recessed.openings.count, 6)

        // Jaw tip positions must differ between protruding (+1), straight (0), and recessed (-1)
        let jawP = protruding.cushions.filter { $0.jaw }
        let jawS = straight.cushions.filter { $0.jaw }
        let jawR = recessed.cushions.filter { $0.jaw }
        XCTAssertEqual(jawP.count, 12)
        XCTAssertNotEqual(jawP[0].b, jawS[0].b)
        XCTAssertNotEqual(jawS[0].b, jawR[0].b)
    }

    func testPocketCaptureStopsTrajectory() {
        // Shoot directly toward top-left corner pocket from inside the table
        let start = V2(120, 170)
        let corner = V2(portraitTable.left, portraitTable.top)
        let path = PocketJawMath.trace(
            start: start,
            direction: corner - start,
            table: portraitTable,
            ballRadius: 8,
            maxBounces: 5,
            layout: PocketLayout()
        )
        XCTAssertTrue(path.pocketReached)
        XCTAssertEqual(path.pocket, .topLeft)
        XCTAssertEqual(path.bouncePoints.count, 0)
    }

    func testPrecisionDragGain() {
        let start = V2(100, 200)
        let moved = PrecisionCenterMath.dragHandleCenter(
            startCenter: start,
            touchDeltaX: 100,
            touchDeltaY: -50,
            gain: 0.2,
            handleSize: 42,
            screenWidth: 375,
            screenHeight: 812
        )
        XCTAssertEqual(moved.x, 120, accuracy: 0.001)
        XCTAssertEqual(moved.y, 190, accuracy: 0.001)
    }

    func testStarMakerWhiteLineDetectorTwoIntersectingRays() {
        // Synthesize two perpendicular white guidelines meeting at junction (60, 140)
        // matching StarMaker's target-ball ray + cue deflection ray.
        var pts: [AimLineDetector.PixelPoint] = []
        let jx: Float = 60, jy: Float = 140
        // Ray 1: going down-left (-0.707, 0.707) for 45 px
        for i in 4...48 {
            let t = Float(i)
            pts.append(AimLineDetector.PixelPoint(jx - t * 0.707, jy + t * 0.707))
        }
        // Ray 2: going down-right (0.707, 0.707) for 40 px
        for i in 4...44 {
            let t = Float(i)
            pts.append(AimLineDetector.PixelPoint(jx + t * 0.707, jy + t * 0.707))
        }

        let detected = AimLineDetector.detectFromWhitePoints(pts, width: 160, height: 320, tableAspect: 0.52)
        XCTAssertEqual(detected.rays.count, 2)
        XCTAssertNotNil(detected.junction)
        if let j = detected.junction {
            XCTAssertEqual(j.x, jx / 160.0, accuracy: 0.03)
            XCTAssertEqual(j.y, jy / 320.0, accuracy: 0.03)
        }
    }
}
