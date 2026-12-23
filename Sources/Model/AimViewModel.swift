import Foundation
import SwiftUI
import UIKit

public enum AimMode: String, Codable, CaseIterable {
    case direct = "DIRECT"
    case bank = "BANK"

    var label: String {
        self == .direct ? "TRỰC" : "BĂNG"
    }
}

public enum BackgroundMode: String, Codable {
    case practiceTable
    case screenshot
}

public enum ScreenshotFitMode: String, Codable {
    case fill
    case fit
}

public struct AimPersistedSettings: Codable {
    var leftFraction: Float = 0.255
    var topFraction: Float = 0.335
    var rightFraction: Float = 0.745
    var bottomFraction: Float = 0.765
    var axFraction: Float = 0.42
    var ayFraction: Float = 0.48
    var bxFraction: Float = 0.62
    var byFraction: Float = 0.56
    var ballRadiusFraction: Float = 0.017

    var maxBounces: Int = 5
    var mode: AimMode = .direct
    var showBounceGhosts: Bool = true
    var showEndGhost: Bool = true
    var showPrecisionCenter: Bool = true
    var pathOpacity: Int = 85
    var pathStrokePt: Float = 2.5
    var ghostStrokePt: Float = 2.0
    var boardStrokePt: Float = 2.0
    var multiColorPath: Bool = true
    var showOverlayLabel: Bool = false

    var stopAtPocketMouth: Bool = true
    var pocketLayout: PocketLayout = PocketLayout()

    var calibrationFixed: Bool = false
    var showTableFrame: Bool = false
    var handleOpacity: Int = 75
    var sensitivityA: Float = 1.0
    var sensitivityB: Float = 1.0
    var autoDimA: Bool = true
    var aDistancePt: Float = 86.0
    var showA: Bool = true
    var showB: Bool = true

    var menuXFraction: Float = 0.0
    var menuYFraction: Float = 0.10
    var screenshotFitMode: ScreenshotFitMode = .fit
}

public final class AimViewModel: ObservableObject {
    private static let storageKey = LiveAimIPC.settingsKey

    @Published public var settings: AimPersistedSettings {
        didSet { saveDebounced() }
    }

    @Published public var canvasSize: CGSize = CGSize(width: 375, height: 812)
    @Published public var collapsed: Bool = false
    @Published public var advancedOpen: Bool = false
    @Published public var pocketPanelOpen: Bool = false
    @Published public var quickHidden: Bool = false
    @Published public var calibrating: Bool = false
    @Published public var aHandleSettled: Bool = false

    @Published public var backgroundMode: BackgroundMode = .practiceTable
    @Published public var screenshotImage: UIImage?
    @Published public var showingPhotoPicker: Bool = false
    @Published public var toastMessage: String?

    private var saveWorkItem: DispatchWorkItem?
    private var toastWorkItem: DispatchWorkItem?

    public init() {
        if let data = LiveAimIPC.sharedDefaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(AimPersistedSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = AimPersistedSettings()
        }
    }

    // MARK: - Screen-space computed geometry

    public var screenW: Float { Float(max(canvasSize.width, 1)) }
    public var screenH: Float { Float(max(canvasSize.height, 1)) }

    public var board: Box2 {
        get {
            Box2(
                left: settings.leftFraction * screenW,
                top: settings.topFraction * screenH,
                right: settings.rightFraction * screenW,
                bottom: settings.bottomFraction * screenH
            )
        }
        set {
            let minGap: Float = 40
            let l = newValue.left.clamped(to: 8...(screenW - minGap - 8))
            let t = newValue.top.clamped(to: 20...(screenH - minGap - 20))
            let r = newValue.right.clamped(to: (l + minGap)...(screenW - 8))
            let b = newValue.bottom.clamped(to: (t + minGap)...(screenH - 20))
            settings.leftFraction = l / screenW
            settings.topFraction = t / screenH
            settings.rightFraction = r / screenW
            settings.bottomFraction = b / screenH
        }
    }

    public var pointA: V2 {
        get { V2(settings.axFraction * screenW, settings.ayFraction * screenH) }
        set {
            settings.axFraction = (newValue.x / screenW).clamped(to: 0.02...0.98)
            settings.ayFraction = (newValue.y / screenH).clamped(to: 0.02...0.98)
        }
    }

    public var pointB: V2 {
        get { V2(settings.bxFraction * screenW, settings.byFraction * screenH) }
        set {
            settings.bxFraction = (newValue.x / screenW).clamped(to: 0.02...0.98)
            settings.byFraction = (newValue.y / screenH).clamped(to: 0.02...0.98)
        }
    }

    public var ballRadius: Float {
        get { (settings.ballRadiusFraction * screenW).clamped(to: 3...48) }
        set { settings.ballRadiusFraction = newValue.clamped(to: 3...48) / screenW }
    }

    public var aOffset: V2 {
        AimControlMath.aOffset(
            anchor: pointA,
            screenWidth: screenW,
            screenHeight: screenH,
            desiredDistancePt: settings.aDistancePt,
            marginPt: 26
        )
    }

    public var cushionProfile: CushionProfile {
        CushionProfile(
            stopAtPockets: settings.stopAtPocketMouth,
            pocketLayout: settings.stopAtPocketMouth ? settings.pocketLayout.safe() : nil
        )
    }

    public var showBoardOutline: Bool {
        calibrating || settings.showTableFrame
    }

    public var showPocketGuides: Bool {
        !collapsed && !quickHidden && pocketPanelOpen && settings.stopAtPocketMouth
    }

    public var pathVisible: Bool {
        !quickHidden
    }

    // MARK: - Actions

    public func toggleAdvanced() {
        advancedOpen.toggle()
        if advancedOpen { pocketPanelOpen = false }
    }

    public func togglePocketPanel() {
        pocketPanelOpen.toggle()
        if pocketPanelOpen { advancedOpen = false }
    }

    public func toggleQuickHide() {
        quickHidden = true
        collapsed = true
    }

    public func tapGrip() {
        if quickHidden {
            quickHidden = false
            collapsed = true
        } else {
            collapsed.toggle()
            if !collapsed {
                aHandleSettled = false
            }
        }
    }

    public func cycleBounces() {
        settings.maxBounces = (settings.maxBounces + 1) % 6
    }

    public func resetPocketDefaults() {
        settings.pocketLayout = PocketLayout()
        saveImmediate()
        showToast("Đã đặt lại kích thước & má lỗ (giữ trạng thái BẬT/TẮT)")
    }

    public func pasteScreenshotFromClipboard() {
        if let img = UIPasteboard.general.image {
            screenshotImage = img
            backgroundMode = .screenshot
            showToast("Đã dán ảnh từ Clipboard")
        } else {
            showToast("Clipboard chưa có ảnh chụp màn hình")
        }
    }

    public func usePracticeTable() {
        backgroundMode = .practiceTable
        showToast("Đã chuyển sang Bàn tập mô phỏng")
    }

    public func showToast(_ text: String) {
        toastWorkItem?.cancel()
        toastMessage = text
        let item = DispatchWorkItem { [weak self] in
            withAnimation(.easeOut(duration: 0.25)) {
                self?.toastMessage = nil
            }
        }
        toastWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: item)
    }

    public func saveImmediate() {
        saveWorkItem?.cancel()
        if let data = try? JSONEncoder().encode(settings) {
            LiveAimIPC.sharedDefaults.set(data, forKey: Self.storageKey)
            LiveAimIPC.sharedDefaults.synchronize()
        }
    }

    private func saveDebounced() {
        saveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.saveImmediate()
        }
        saveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }
}
