import SwiftUI

public struct AimCanvasView: View {
    @ObservedObject var vm: AimViewModel

    private let segmentColors: [Color] = [
        Color(red: 1.0, green: 226/255, blue: 91/255),
        Color(red: 91/255, green: 215/255, blue: 1.0),
        Color(red: 1.0, green: 161/255, blue: 102/255),
        Color(red: 193/255, green: 144/255, blue: 1.0),
        Color(red: 138/255, green: 242/255, blue: 153/255),
        Color(red: 1.0, green: 134/255, blue: 192/255)
    ]

    public var body: some View {
        ZStack {
            backgroundLayer
            overlayCanvas
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var backgroundLayer: some View {
        if vm.backgroundMode == .screenshot, let img = vm.screenshotImage {
            Color.black
            Image(uiImage: img)
                .resizable()
                .aspectRatio(contentMode: vm.settings.screenshotFitMode == .fill ? .fill : .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
        } else {
            practiceTableBackground
        }
    }

    private var practiceTableBackground: some View {
        Canvas { ctx, size in
            // Dark room backdrop
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0.05, green: 0.08, blue: 0.10)))

            let b = vm.board
            guard b.valid() else { return }

            // Outer wood rail frame
            let railPad: CGFloat = 18
            let outerRect = CGRect(
                x: CGFloat(b.left) - railPad,
                y: CGFloat(b.top) - railPad,
                width: CGFloat(b.width) + railPad * 2,
                height: CGFloat(b.height) + railPad * 2
            )
            let outerPath = Path(roundedRect: outerRect, cornerRadius: 16)
            ctx.fill(outerPath, with: .color(Color(red: 0.24, green: 0.14, blue: 0.09)))
            ctx.stroke(outerPath, with: .color(Color(red: 0.42, green: 0.27, blue: 0.17)), lineWidth: 2)

            // Green billiard cloth
            let tableRect = CGRect(
                x: CGFloat(b.left),
                y: CGFloat(b.top),
                width: CGFloat(b.width),
                height: CGFloat(b.height)
            )
            ctx.fill(Path(tableRect), with: .color(Color(red: 0.06, green: 0.34, blue: 0.24)))

            // Subtle center line & spot
            let midY = tableRect.midY
            var headLine = Path()
            headLine.move(to: CGPoint(x: tableRect.minX, y: tableRect.minY + tableRect.height * 0.25))
            headLine.addLine(to: CGPoint(x: tableRect.maxX, y: tableRect.minY + tableRect.height * 0.25))
            ctx.stroke(headLine, with: .color(Color.white.opacity(0.12)), lineWidth: 1)

            let centerDot = CGRect(x: tableRect.midX - 3, y: midY - 3, width: 6, height: 6)
            ctx.fill(Path(ellipseIn: centerDot), with: .color(Color.white.opacity(0.22)))

            // Subtle pocket circles
            let pocketR: CGFloat = max(CGFloat(vm.ballRadius) * 1.45, 11)
            let pockets: [CGPoint] = [
                CGPoint(x: tableRect.minX, y: tableRect.minY),
                CGPoint(x: tableRect.maxX, y: tableRect.minY),
                CGPoint(x: tableRect.minX, y: tableRect.maxY),
                CGPoint(x: tableRect.maxX, y: tableRect.maxY),
                CGPoint(x: tableRect.minX, y: tableRect.midY),
                CGPoint(x: tableRect.maxX, y: tableRect.midY)
            ]
            for pt in pockets {
                let r = CGRect(x: pt.x - pocketR, y: pt.y - pocketR, width: pocketR * 2, height: pocketR * 2)
                ctx.fill(Path(ellipseIn: r), with: .color(Color.black.opacity(0.75)))
            }
        }
    }

    private var overlayCanvas: some View {
        Canvas { ctx, _ in
            let board = vm.board
            guard board.valid() else { return }

            let s = vm.settings
            let r = CGFloat(vm.ballRadius)
            let pathWidth = CGFloat(s.pathStrokePt.clamped(to: 1...12))
            let ringWidth = CGFloat(s.ghostStrokePt.clamped(to: 1...8))
            let boardWidth = CGFloat(s.boardStrokePt.clamped(to: 1...12))
            let pathAlpha = Double(min(max(s.pathOpacity, 10), 100)) / 100.0
            let centerBounds = board.inset(max(vm.ballRadius, 0))

            // 1. Table calibration border & pocket guides
            if vm.showBoardOutline {
                let rect = CGRect(
                    x: CGFloat(board.left),
                    y: CGFloat(board.top),
                    width: CGFloat(board.width),
                    height: CGFloat(board.height)
                )
                ctx.stroke(
                    Path(rect),
                    with: .color(Color(red: 130/255, green: 240/255, blue: 180/255).opacity(0.72)),
                    lineWidth: boardWidth
                )
                if s.stopAtPocketMouth {
                    drawPocketGuides(ctx: &ctx, board: board, layout: s.pocketLayout, width: boardWidth)
                }
            } else if vm.showPocketGuides {
                drawPocketGuides(ctx: &ctx, board: board, layout: s.pocketLayout, width: boardWidth)
            }

            guard vm.pathVisible else { return }

            let a = vm.pointA
            let b = vm.pointB
            let direction = (b - a).unit()
            guard direction.length() >= 0.001 else { return }

            let profile = vm.cushionProfile

            if s.mode == .direct {
                let impact = AimMath.ghostBall(target: a, desiredTargetDirection: direction, radius: vm.ballRadius)
                drawGhost(ctx: &ctx, center: impact, radius: r, ringWidth: ringWidth)

                if let fromBehind = AimMath.hitRail(start: impact, d: direction * -1.0, rect: centerBounds)?.point {
                    drawPolyline(
                        ctx: &ctx,
                        pts: [fromBehind, impact],
                        baseColor: Color.white.opacity(pathAlpha),
                        width: pathWidth,
                        multiColor: false,
                        alpha: pathAlpha
                    )
                }

                let outgoing = AdvancedBankMath.trace(
                    start: a,
                    direction: direction,
                    table: board,
                    radius: vm.ballRadius,
                    maxBounces: s.maxBounces,
                    profile: profile
                )
                drawPolyline(
                    ctx: &ctx,
                    pts: outgoing.points,
                    baseColor: Color.yellow.opacity(pathAlpha),
                    width: pathWidth,
                    multiColor: s.multiColorPath,
                    alpha: pathAlpha
                )
                if s.showBounceGhosts {
                    drawBounceGhosts(ctx: &ctx, contacts: outgoing.bouncePoints, radius: r, ringWidth: ringWidth)
                }
                if s.showEndGhost {
                    drawEndGhost(ctx: &ctx, pts: outgoing.points, radius: r, ringWidth: ringWidth)
                }
            } else {
                let railPath = AdvancedBankMath.trace(
                    start: a,
                    direction: direction,
                    table: board,
                    radius: vm.ballRadius,
                    maxBounces: s.maxBounces,
                    profile: profile
                )
                drawPolyline(
                    ctx: &ctx,
                    pts: railPath.points,
                    baseColor: Color.white.opacity(pathAlpha),
                    width: pathWidth,
                    multiColor: s.multiColorPath,
                    alpha: pathAlpha
                )
                if s.showBounceGhosts {
                    drawBounceGhosts(ctx: &ctx, contacts: railPath.bouncePoints, radius: r, ringWidth: ringWidth)
                }
                if s.showEndGhost {
                    drawEndGhost(ctx: &ctx, pts: railPath.points, radius: r, ringWidth: ringWidth)
                }
            }

            if s.showPrecisionCenter {
                drawPrecisionCenter(ctx: &ctx, p: a, radius: max(r, 3), ringWidth: ringWidth)
            }

            if s.showOverlayLabel {
                let text = Text("\(s.mode.label) | \(s.maxBounces) băng | bi Ø\(Int(vm.ballRadius * 2))pt")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                let labelPos = CGPoint(x: CGFloat(board.left), y: max(CGFloat(board.top) - 18, 46))
                ctx.draw(text, at: labelPos, anchor: .topLeading)
            }
        }
        .allowsHitTesting(false)
    }

    private func drawPolyline(
        ctx: inout GraphicsContext,
        pts: [V2],
        baseColor: Color,
        width: CGFloat,
        multiColor: Bool,
        alpha: Double
    ) {
        guard pts.count >= 2 else { return }
        let style = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
        for i in 1..<pts.count {
            var p = Path()
            p.move(to: CGPoint(x: CGFloat(pts[i - 1].x), y: CGFloat(pts[i - 1].y)))
            p.addLine(to: CGPoint(x: CGFloat(pts[i].x), y: CGFloat(pts[i].y)))
            let color = multiColor ? segmentColors[(i - 1) % segmentColors.count].opacity(alpha) : baseColor
            ctx.stroke(p, with: .color(color), style: style)
        }
    }

    private func drawGhost(ctx: inout GraphicsContext, center: V2, radius: CGFloat, ringWidth: CGFloat) {
        let rect = CGRect(x: CGFloat(center.x) - radius, y: CGFloat(center.y) - radius, width: radius * 2, height: radius * 2)
        ctx.stroke(Path(ellipseIn: rect), with: .color(.cyan), lineWidth: ringWidth)
        let dot = CGRect(x: CGFloat(center.x) - 2.2, y: CGFloat(center.y) - 2.2, width: 4.4, height: 4.4)
        ctx.stroke(Path(ellipseIn: dot), with: .color(.cyan), lineWidth: 1.5)
    }

    private func drawBounceGhosts(ctx: inout GraphicsContext, contacts: [V2], radius: CGFloat, ringWidth: CGFloat) {
        let fill = Color(red: 125/255, green: 230/255, blue: 1.0).opacity(0.25)
        let stroke = Color(red: 120/255, green: 245/255, blue: 245/255).opacity(0.85)
        for pt in contacts {
            let rect = CGRect(x: CGFloat(pt.x) - radius, y: CGFloat(pt.y) - radius, width: radius * 2, height: radius * 2)
            let circle = Path(ellipseIn: rect)
            ctx.fill(circle, with: .color(fill))
            ctx.stroke(circle, with: .color(stroke), lineWidth: ringWidth)
        }
    }

    private func drawEndGhost(ctx: inout GraphicsContext, pts: [V2], radius: CGFloat, ringWidth: CGFloat) {
        guard pts.count >= 2, let last = pts.last else { return }
        let fill = Color(red: 1.0, green: 232/255, blue: 105/255).opacity(0.33)
        let stroke = Color(red: 1.0, green: 232/255, blue: 105/255)
        let rect = CGRect(x: CGFloat(last.x) - radius, y: CGFloat(last.y) - radius, width: radius * 2, height: radius * 2)
        let circle = Path(ellipseIn: rect)
        ctx.fill(circle, with: .color(fill))
        ctx.stroke(circle, with: .color(stroke), lineWidth: ringWidth)
        let dot = CGRect(x: CGFloat(last.x) - 2.2, y: CGFloat(last.y) - 2.2, width: 4.4, height: 4.4)
        ctx.stroke(Path(ellipseIn: dot), with: .color(stroke), lineWidth: 1.5)
    }

    private func drawPrecisionCenter(ctx: inout GraphicsContext, p: V2, radius: CGFloat, ringWidth: CGFloat) {
        let cx = CGFloat(p.x)
        let cy = CGFloat(p.y)
        let rect = CGRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2)
        let circle = Path(ellipseIn: rect)
        ctx.stroke(circle, with: .color(Color(red: 0, green: 21/255, blue: 27/255).opacity(0.78)), lineWidth: ringWidth + 1.4)
        ctx.stroke(circle, with: .color(Color(red: 45/255, green: 239/255, blue: 249/255)), lineWidth: ringWidth)

        let inner = max(radius * 0.20, 2.5)
        let outer = max(radius * 0.63, inner + 1.0)
        var hair = Path()
        hair.move(to: CGPoint(x: cx - inner, y: cy)); hair.addLine(to: CGPoint(x: cx - outer, y: cy))
        hair.move(to: CGPoint(x: cx + inner, y: cy)); hair.addLine(to: CGPoint(x: cx + outer, y: cy))
        hair.move(to: CGPoint(x: cx, y: cy - inner)); hair.addLine(to: CGPoint(x: cx, y: cy - outer))
        hair.move(to: CGPoint(x: cx, y: cy + inner)); hair.addLine(to: CGPoint(x: cx, y: cy + outer))
        ctx.stroke(hair, with: .color(.white), lineWidth: 1.2)

        let dot = CGRect(x: cx - 1.35, y: cy - 1.35, width: 2.7, height: 2.7)
        ctx.fill(Path(ellipseIn: dot), with: .color(.white))
    }

    private func drawPocketGuides(ctx: inout GraphicsContext, board: Box2, layout: PocketLayout, width: CGFloat) {
        let shape = PocketJawMath.shape(table: board, layout: layout)
        let jawStyle = StrokeStyle(lineWidth: width, lineCap: .round)
        let mouthStyle = StrokeStyle(lineWidth: 2.0, lineCap: .round, dash: [5, 3])
        let jawColor = Color(red: 1.0, green: 203/255, blue: 86/255)
        let mouthColor = Color(red: 85/255, green: 235/255, blue: 250/255).opacity(0.85)

        for seg in shape.cushions where seg.jaw {
            var p = Path()
            p.move(to: CGPoint(x: CGFloat(seg.a.x), y: CGFloat(seg.a.y)))
            p.addLine(to: CGPoint(x: CGFloat(seg.b.x), y: CGFloat(seg.b.y)))
            ctx.stroke(p, with: .color(jawColor), style: jawStyle)
        }
        for opening in shape.openings {
            var p = Path()
            p.move(to: CGPoint(x: CGFloat(opening.a.x), y: CGFloat(opening.a.y)))
            p.addLine(to: CGPoint(x: CGFloat(opening.b.x), y: CGFloat(opening.b.y)))
            ctx.stroke(p, with: .color(mouthColor), style: mouthStyle)
        }
    }
}
