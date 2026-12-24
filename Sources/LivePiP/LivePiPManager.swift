import AVFoundation
import AVKit
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ReplayKit
import SwiftUI
import UIKit

/// Drives the Picture-in-Picture floating window using AVSampleBufferDisplayLayer (iOS 15+).
/// Renders a crisp vector mini-table + extended V1.9 trajectories from ReplayKit's LiveDetectedAim.
public final class LivePiPManager: NSObject, ObservableObject {
    @Published public private(set) var isPiPActive: Bool = false
    @Published public private(set) var isPiPPossible: Bool = false
    @Published public private(set) var isReceivingBroadcast: Bool = false
    @Published public private(set) var detectedRayCount: Int = 0
    @Published public var onStatusMessage: ((String) -> Void)?

    private let displayLayer = AVSampleBufferDisplayLayer()
    private var pipController: AVPictureInPictureController?
    private var pipPossibleObservation: NSKeyValueObservation?
    private var renderTimer: Timer?
    private var pixelBufferPool: CVPixelBufferPool?
    private var timebase: CMTimebase?

    private let frameW = 360
    private let frameH = 640
    private var latestAim = LiveDetectedAim(isBroadcasting: false)
    private var settingsProvider: (() -> AimPersistedSettings)?

    private let segmentColors: [CGColor] = [
        UIColor(red: 1.0, green: 226/255, blue: 91/255, alpha: 1).cgColor,
        UIColor(red: 91/255, green: 215/255, blue: 1.0, alpha: 1).cgColor,
        UIColor(red: 1.0, green: 161/255, blue: 102/255, alpha: 1).cgColor,
        UIColor(red: 193/255, green: 144/255, blue: 1.0, alpha: 1).cgColor,
        UIColor(red: 138/255, green: 242/255, blue: 153/255, alpha: 1).cgColor,
        UIColor(red: 1.0, green: 134/255, blue: 192/255, alpha: 1).cgColor
    ]

    public override init() {
        super.init()
        setupAudioSession()
        setupTimebase()
        setupPixelBufferPool()
        setupPiPController()
        registerDarwinObserver()
    }

    deinit {
        pipPossibleObservation?.invalidate()
        renderTimer?.invalidate()
        CFNotificationCenterRemoveEveryObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque()
        )
    }

    private func setupTimebase() {
        var tb: CMTimebase?
        let status = CMTimebaseCreateWithSourceClock(
            allocator: kCFAllocatorDefault,
            sourceClock: CMClockGetHostTimeClock(),
            timebaseOut: &tb
        )
        if status == noErr, let tb = tb {
            CMTimebaseSetTime(tb, time: CMTime.zero)
            CMTimebaseSetRate(tb, rate: 1.0)
            displayLayer.controlTimebase = tb
            self.timebase = tb
        }
    }

    public func bindSettingsProvider(_ provider: @escaping () -> AimPersistedSettings) {
        self.settingsProvider = provider
    }

    public func attachDisplayLayer(to hostView: UIView) {
        if displayLayer.superlayer !== hostView.layer {
            displayLayer.removeFromSuperlayer()
            displayLayer.videoGravity = .resizeAspect
            displayLayer.frame = hostView.bounds
            hostView.layer.addSublayer(displayLayer)
            // Warm up PiP layer immediately so isPictureInPicturePossible becomes true before user taps BẬT PiP
            enqueueFrame()
            startHeartbeatTimer()
        } else {
            displayLayer.frame = hostView.bounds
        }
    }

    public func startPiP() {
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            onStatusMessage?("Thiết bị không hỗ trợ PiP")
            return
        }
        guard let pip = pipController else {
            onStatusMessage?("Chưa khởi tạo được PiP Controller")
            return
        }
        setupAudioSession()
        enqueueFrame()
        startHeartbeatTimer()

        if pip.isPictureInPictureActive { return }

        if pip.isPictureInPicturePossible {
            pip.startPictureInPicture()
        } else {
            onStatusMessage?("Đang khởi động PiP...")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self = self, let pip = self.pipController else { return }
                self.enqueueFrame()
                if pip.isPictureInPicturePossible {
                    pip.startPictureInPicture()
                } else {
                    self.onStatusMessage?("PiP chưa sẵn sàng (hãy kiểm tra Cài đặt → Cài đặt chung → Hình trong hình)")
                }
            }
        }
    }

    public func stopPiP() {
        renderTimer?.invalidate()
        renderTimer = nil
        pipController?.stopPictureInPicture()
    }

    public func togglePiP() {
        if isPiPActive { stopPiP() } else { startPiP() }
    }

    // MARK: - Setup

    private func setupAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
    }

    private func setupPiPController() {
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            isPiPPossible = false
            return
        }
        let source = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: displayLayer,
            playbackDelegate: self
        )
        let controller = AVPictureInPictureController(contentSource: source)
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        self.pipController = controller
        self.pipPossibleObservation = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] ctrl, _ in
            DispatchQueue.main.async {
                self?.isPiPPossible = ctrl.isPictureInPicturePossible
            }
        }
    }

    private func setupPixelBufferPool() {
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: frameW,
            kCVPixelBufferHeightKey as String: frameH,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &pixelBufferPool)
    }

    private func startHeartbeatTimer() {
        renderTimer?.invalidate()
        renderTimer = Timer.scheduledTimer(withTimeInterval: 0.20, repeats: true) { [weak self] _ in
            self?.refreshFromIPCAndRender()
        }
    }

    private func registerDarwinObserver() {
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            observer,
            { _, observerPtr, _, _, _ in
                guard let ptr = observerPtr else { return }
                let mgr = Unmanaged<LivePiPManager>.fromOpaque(ptr).takeUnretainedValue()
                DispatchQueue.main.async {
                    mgr.refreshFromIPCAndRender()
                }
            },
            LiveAimIPC.darwinNotificationName,
            nil,
            .deliverImmediately
        )
    }

    private func refreshFromIPCAndRender() {
        if let live = LiveAimIPC.readLiveAim() {
            let fresh = (Date().timeIntervalSince1970 - live.timestamp) < 3.0
            latestAim = live
            isReceivingBroadcast = live.isBroadcasting && fresh
            detectedRayCount = fresh ? live.rays.count : 0
        } else {
            isReceivingBroadcast = false
            detectedRayCount = 0
        }
        enqueueFrame()
    }

    // MARK: - Crisp Vector Mini-Table Rendering into CVPixelBuffer

    private func enqueueFrame() {
        guard let pool = pixelBufferPool else { return }
        var pbOut: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pbOut) == kCVReturnSuccess,
              let pixelBuffer = pbOut else { return }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

        guard let ctx = CGContext(
            data: base,
            width: frameW,
            height: frameH,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return }

        // Flip to top-left origin to match V2 geometry coordinates
        ctx.translateBy(x: 0, y: CGFloat(frameH))
        ctx.scaleBy(x: 1, y: -1)

        renderMiniTable(ctx: ctx)

        // Wrap pixel buffer in CMSampleBuffer
        var formatDesc: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescriptionOut: &formatDesc)
        guard let fmt = formatDesc else { return }

        let pts: CMTime
        if let tb = timebase {
            pts = CMTimebaseGetTime(tb)
        } else {
            pts = CMClockGetTime(CMClockGetHostTimeClock())
        }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 20),
            presentationTimeStamp: pts,
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: fmt,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        )

        if let sb = sampleBuffer {
            if let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true) {
                let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
                CFDictionarySetValue(
                    dict,
                    Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                    Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
                )
            }
            if displayLayer.status == .failed {
                displayLayer.flush()
            }
            displayLayer.enqueue(sb)
        }
    }

    private func renderMiniTable(ctx: CGContext) {
        let settings = settingsProvider?() ?? AimPersistedSettings()
        let w = CGFloat(frameW)
        let h = CGFloat(frameH)

        // Background
        ctx.setFillColor(UIColor(red: 0.05, green: 0.08, blue: 0.11, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))

        // Table rect inside PiP frame
        let padX: CGFloat = 24
        let padTop: CGFloat = 44
        let padBot: CGFloat = 24
        let availW = w - padX * 2
        let availH = h - padTop - padBot
        let aspect = CGFloat(max(0.35, min(0.85, latestAim.tableAspect)))
        let tableW = min(availW, availH * aspect)
        let tableH = tableW / aspect
        let tx = (w - tableW) * 0.5
        let ty = padTop + (availH - tableH) * 0.5

        let board = Box2(
            left: Float(tx),
            top: Float(ty),
            right: Float(tx + tableW),
            bottom: Float(ty + tableH)
        )

        // Outer wood border
        let outerRect = CGRect(x: tx - 10, y: ty - 10, width: tableW + 20, height: tableH + 20)
        ctx.setFillColor(UIColor(red: 0.30, green: 0.17, blue: 0.09, alpha: 1).cgColor)
        ctx.fill(outerRect)

        // Green felt
        let tableRect = CGRect(x: tx, y: ty, width: tableW, height: tableH)
        ctx.setFillColor(UIColor(red: 0.05, green: 0.34, blue: 0.22, alpha: 1).cgColor)
        ctx.fill(tableRect)

        // Subtle table border
        ctx.setStrokeColor(UIColor(red: 0.5, green: 0.95, blue: 0.72, alpha: 0.55).cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(tableRect)

        // 6 dark pockets
        let ballRadius = max(Float(tableW) * 0.036, 5.0)
        let pocketR = CGFloat(ballRadius) * 1.45
        let pocketPts: [CGPoint] = [
            CGPoint(x: tx, y: ty), CGPoint(x: tx + tableW, y: ty),
            CGPoint(x: tx, y: ty + tableH), CGPoint(x: tx + tableW, y: ty + tableH),
            CGPoint(x: tx, y: ty + tableH * 0.5), CGPoint(x: tx + tableW, y: ty + tableH * 0.5)
        ]
        ctx.setFillColor(UIColor.black.withAlphaComponent(0.85).cgColor)
        for p in pocketPts {
            ctx.fillEllipse(in: CGRect(x: p.x - pocketR, y: p.y - pocketR, width: pocketR * 2, height: pocketR * 2))
        }

        // V1.9 Pocket jaws guide
        let profile = CushionProfile(
            stopAtPockets: settings.stopAtPocketMouth,
            pocketLayout: settings.stopAtPocketMouth ? settings.pocketLayout.safe() : nil
        )
        if settings.stopAtPocketMouth {
            let shape = PocketJawMath.shape(table: board, layout: settings.pocketLayout.safe())
            ctx.setStrokeColor(UIColor(red: 1.0, green: 0.80, blue: 0.34, alpha: 0.75).cgColor)
            ctx.setLineWidth(2.0)
            for seg in shape.cushions where seg.jaw {
                ctx.move(to: CGPoint(x: CGFloat(seg.a.x), y: CGFloat(seg.a.y)))
                ctx.addLine(to: CGPoint(x: CGFloat(seg.b.x), y: CGFloat(seg.b.y)))
            }
            ctx.strokePath()
        }

        // Draw extended V1.9 trajectories for each detected ray
        let isFresh = isReceivingBroadcast && !latestAim.rays.isEmpty
        if isFresh {
            let strokeW = CGFloat(settings.pathStrokePt.clamped(to: 1.5...6.0))
            for (rayIndex, ray) in latestAim.rays.enumerated() {
                let start = V2(
                    board.left + ray.origin.x * board.width,
                    board.top + ray.origin.y * board.height
                )
                let path = AdvancedBankMath.trace(
                    start: start,
                    direction: ray.direction,
                    table: board,
                    radius: ballRadius,
                    maxBounces: settings.maxBounces,
                    profile: profile
                )
                drawPath(ctx: ctx, pts: path.points, strokeW: strokeW, primary: rayIndex == 0, multiColor: settings.multiColorPath)
                if settings.showBounceGhosts {
                    drawGhosts(ctx: ctx, pts: path.bouncePoints, r: CGFloat(ballRadius), color: UIColor.cyan)
                }
                if settings.showEndGhost, let last = path.points.last, path.points.count >= 2 {
                    drawGhosts(ctx: ctx, pts: [last], r: CGFloat(ballRadius), color: UIColor.yellow)
                }
            }

            if let j = latestAim.junction {
                let jx = CGFloat(board.left + j.x * board.width)
                let jy = CGFloat(board.top + j.y * board.height)
                let jr = CGFloat(ballRadius)
                ctx.setStrokeColor(UIColor.white.cgColor)
                ctx.setLineWidth(2.2)
                ctx.strokeEllipse(in: CGRect(x: jx - jr, y: jy - jr, width: jr * 2, height: jr * 2))
            }
        }

        // Top status pill bar
        let statusColor: UIColor = isFresh ? UIColor(red: 0.18, green: 0.90, blue: 0.55, alpha: 1)
            : (isReceivingBroadcast ? UIColor.orange : UIColor.systemRed)
        ctx.setFillColor(statusColor.cgColor)
        ctx.fillEllipse(in: CGRect(x: 18, y: 14, width: 12, height: 12))

        let statusText = isFresh
            ? "LIVE PiP • \(latestAim.rays.count) TIA • \(settings.maxBounces) BĂNG"
            : (isReceivingBroadcast ? "LIVE PiP • ĐANG CHỜ TIA NGẮM..." : "CHƯA BẬT PHÁT MÀN HÌNH")
        drawLabel(ctx: ctx, text: statusText, x: 38, y: 11)
    }

    private func drawPath(ctx: CGContext, pts: [V2], strokeW: CGFloat, primary: Bool, multiColor: Bool) {
        guard pts.count >= 2 else { return }
        ctx.setLineCap(.round)
        ctx.setLineWidth(primary ? strokeW : max(strokeW * 0.75, 1.5))
        for i in 1..<pts.count {
            let color: CGColor = multiColor
                ? segmentColors[(i - 1) % segmentColors.count]
                : (primary ? UIColor.yellow.cgColor : UIColor.white.withAlphaComponent(0.85).cgColor)
            ctx.setStrokeColor(color)
            ctx.move(to: CGPoint(x: CGFloat(pts[i - 1].x), y: CGFloat(pts[i - 1].y)))
            ctx.addLine(to: CGPoint(x: CGFloat(pts[i].x), y: CGFloat(pts[i].y)))
            ctx.strokePath()
        }
    }

    private func drawGhosts(ctx: CGContext, pts: [V2], r: CGFloat, color: UIColor) {
        ctx.setLineWidth(1.8)
        for p in pts {
            let rect = CGRect(x: CGFloat(p.x) - r, y: CGFloat(p.y) - r, width: r * 2, height: r * 2)
            ctx.setFillColor(color.withAlphaComponent(0.24).cgColor)
            ctx.fillEllipse(in: rect)
            ctx.setStrokeColor(color.cgColor)
            ctx.strokeEllipse(in: rect)
        }
    }

    private func drawLabel(ctx: CGContext, text: String, x: CGFloat, y: CGFloat) {
        UIGraphicsPushContext(ctx)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 13, weight: .bold),
            .foregroundColor: UIColor.white
        ]
        (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: attrs)
        UIGraphicsPopContext()
    }
}

extension LivePiPManager: AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate {
    public func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        DispatchQueue.main.async { self.isPiPActive = true }
    }

    public func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        DispatchQueue.main.async { self.isPiPActive = false }
    }

    public func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        DispatchQueue.main.async {
            self.isPiPActive = false
            self.onStatusMessage?("Lỗi PiP: \(error.localizedDescription)")
        }
    }

    public func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {}

    public func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .zero, duration: .positiveInfinity)
    }

    public func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
        false
    }

    public func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

    public func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion completionHandler: @escaping () -> Void) {
        completionHandler()
    }
}

/// Full-size background host view required by iOS 15/16 AVSampleBufferDisplayLayer to activate PiP.
public struct PiPHostLayerView: UIViewRepresentable {
    let pipManager: LivePiPManager

    public func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 180, height: 320))
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false
        pipManager.attachDisplayLayer(to: view)
        return view
    }

    public func updateUIView(_ uiView: UIView, context: Context) {
        pipManager.attachDisplayLayer(to: uiView)
    }
}

/// Native iOS ReplayKit Broadcast Picker button (1 tap opens iOS Broadcast sheet for AimExtender Live).
public struct BroadcastPickerButton: UIViewRepresentable {
    public init() {}

    public func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 30))
        picker.showsMicrophoneButton = false
        if let bundleID = Bundle.main.bundleIdentifier {
            picker.preferredExtension = "\(bundleID).broadcast"
        }
        for subview in picker.subviews {
            if let btn = subview as? UIButton {
                btn.imageView?.tintColor = .white
            }
        }
        return picker
    }

    public func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {}
}
