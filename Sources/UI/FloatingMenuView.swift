import SwiftUI

public struct FloatingMenuView: View {
    @ObservedObject var vm: AimViewModel
    @ObservedObject var pipManager: LivePiPManager
    @StateObject private var updater = GitHubUpdateChecker()

    @State private var dragStartOrigin: CGPoint?
    @State private var isDraggingMenu = false

    private var menuWidth: CGFloat {
        (vm.collapsed || vm.quickHidden) ? 46 : 238
    }

    private var gripTitle: String {
        if vm.quickHidden { return "◉" }
        return vm.collapsed ? "◎" : "◎ AIM V1.9"
    }

    public var body: some View {
        let origin = currentOrigin()

        VStack(spacing: 4) {
            // Grip header (tap to expand/collapse, drag to move & snap)
            Text(gripTitle)
                .font(.system(size: vm.collapsed || vm.quickHidden ? 20 : 13, weight: .bold, design: .rounded))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onChanged { value in
                            if dragStartOrigin == nil {
                                dragStartOrigin = origin
                                isDraggingMenu = false
                            }
                            if abs(value.translation.width) > 7 || abs(value.translation.height) > 7 {
                                isDraggingMenu = true
                            }
                            if isDraggingMenu, let start = dragStartOrigin {
                                let newX = (start.x + value.translation.width).clamped(to: 4...(max(vm.canvasSize.width - menuWidth - 4, 4)))
                                let newY = (start.y + value.translation.height).clamped(to: 44...(max(vm.canvasSize.height - 90, 44)))
                                vm.settings.menuXFraction = Float(newX / max(vm.canvasSize.width, 1))
                                vm.settings.menuYFraction = Float(newY / max(vm.canvasSize.height, 1))
                            }
                        }
                        .onEnded { _ in
                            if !isDraggingMenu {
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                    vm.tapGrip()
                                }
                            } else {
                                // Snap to nearest left/right edge
                                let curX = CGFloat(vm.settings.menuXFraction) * vm.canvasSize.width
                                let snapLeft = (curX + menuWidth * 0.5) < vm.canvasSize.width * 0.5
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                    vm.settings.menuXFraction = snapLeft ? 0.01 : Float(max(vm.canvasSize.width - menuWidth - 4, 4) / max(vm.canvasSize.width, 1))
                                }
                                vm.saveImmediate()
                            }
                            dragStartOrigin = nil
                            isDraggingMenu = false
                        }
                )

            if !vm.collapsed && !vm.quickHidden {
                mainControls
                if vm.advancedOpen {
                    advancedPanel
                }
                if vm.pocketPanelOpen {
                    pocketPanel
                }
            }
        }
        .padding(5)
        .frame(width: menuWidth)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(red: 15/255, green: 31/255, blue: 42/255).opacity(0.93))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color(red: 90/255, green: 160/255, blue: 165/255).opacity(0.65), lineWidth: 1)
                )
        )
        .shadow(color: .black.opacity(0.45), radius: 8, y: 4)
        .position(x: origin.x + menuWidth * 0.5, y: origin.y + estimatedHeight() * 0.5)
    }

    private func currentOrigin() -> CGPoint {
        let maxX = max(vm.canvasSize.width - menuWidth - 4, 4)
        let maxY = max(vm.canvasSize.height - estimatedHeight() - 24, 44)
        let x = (CGFloat(vm.settings.menuXFraction) * vm.canvasSize.width).clamped(to: 4...maxX)
        let y = (CGFloat(vm.settings.menuYFraction) * vm.canvasSize.height).clamped(to: 44...maxY)
        return CGPoint(x: x, y: y)
    }

    private func estimatedHeight() -> CGFloat {
        if vm.collapsed || vm.quickHidden { return 46 }
        if vm.advancedOpen || vm.pocketPanelOpen { return 505 }
        return 232
    }

    // MARK: - Main Controls

    private var mainControls: some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                menuButton("TRỰC", active: vm.settings.mode == .direct) {
                    vm.settings.mode = .direct
                }
                menuButton("BĂNG", active: vm.settings.mode == .bank) {
                    vm.settings.mode = .bank
                }
                menuButton("\(vm.settings.maxBounces) BĂNG") {
                    vm.cycleBounces()
                }
            }

            HStack(spacing: 4) {
                menuButton("HIỆN A") {
                    vm.settings.showA = true
                    vm.aHandleSettled = false
                }
                menuButton("ẨN NHANH") {
                    vm.toggleQuickHide()
                }
                menuButton(vm.advancedOpen ? "THU NHỎ" : "TÙY CHỈNH", active: vm.advancedOpen) {
                    vm.toggleAdvanced()
                }
            }

            menuButton(vm.pocketPanelOpen ? "ĐÓNG LỖ" : "LỖ / MÁ LỖ", active: vm.pocketPanelOpen) {
                vm.togglePocketPanel()
            }

            // iOS Background Row: Pick screenshot, Paste clipboard, or Practice Table
            HStack(spacing: 4) {
                menuButton("CHỌN ẢNH", active: vm.backgroundMode == .screenshot) {
                    vm.showingPhotoPicker = true
                }
                menuButton("DÁN ẢNH") {
                    vm.pasteScreenshotFromClipboard()
                }
                menuButton("BÀN TẬP", active: vm.backgroundMode == .practiceTable) {
                    vm.usePracticeTable()
                }
            }

            // Live ReplayKit + PiP Row for StarMaker
            HStack(spacing: 4) {
                menuButton(pipManager.isPiPActive ? "TẮT PiP" : "BẬT PiP", active: pipManager.isPiPActive) {
                    vm.saveImmediate()
                    pipManager.togglePiP()
                }
                ZStack {
                    RoundedRectangle(cornerRadius: 7)
                        .fill(pipManager.isReceivingBroadcast
                              ? Color(red: 46/255, green: 215/255, blue: 130/255)
                              : Color.white.opacity(0.14))
                    HStack(spacing: 4) {
                        BroadcastPickerButton()
                            .frame(width: 24, height: 24)
                        Text(pipManager.isReceivingBroadcast ? "ĐANG PHÁT" : "PHÁT MÀN")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(pipManager.isReceivingBroadcast ? .black : .white)
                            .lineLimit(1)
                            .allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 30)
            }
        }
    }

    // MARK: - Advanced Panel

    private var advancedPanel: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 6) {
                sectionTitle("NỀN ẢNH CHỤP")
                menuButton(vm.settings.screenshotFitMode == .fit ? "TỶ LỆ ẢNH: VỪA KHUNG" : "TỶ LỆ ẢNH: TRÀN MÀN") {
                    vm.settings.screenshotFitMode = vm.settings.screenshotFitMode == .fit ? .fill : .fit
                }

                sectionTitle("NHÃN HIỂN THỊ")
                menuButton(vm.settings.showOverlayLabel ? "NHÃN: BẬT" : "NHÃN: TẮT", active: vm.settings.showOverlayLabel) {
                    vm.settings.showOverlayLabel.toggle()
                }

                sectionTitle("CĂN BÀN / KÍCH THƯỚC BI")
                HStack(spacing: 4) {
                    menuButton("CĂN BÀN", active: vm.calibrating) {
                        if vm.settings.calibrationFixed {
                            vm.showToast("Mở khóa bàn trước")
                        } else {
                            vm.calibrating.toggle()
                        }
                    }
                    menuButton(vm.settings.calibrationFixed ? "MỞ KHÓA" : "KHÓA BÀN", active: vm.settings.calibrationFixed) {
                        vm.settings.calibrationFixed.toggle()
                        if vm.settings.calibrationFixed { vm.calibrating = false }
                    }
                }
                menuButton(vm.settings.showTableFrame ? "ẨN VIỀN BÀN" : "HIỆN VIỀN BÀN", active: vm.settings.showTableFrame) {
                    vm.settings.showTableFrame.toggle()
                }
                HStack(spacing: 4) {
                    menuButton("BI −") {
                        if !vm.settings.calibrationFixed {
                            vm.ballRadius = max(vm.ballRadius - 0.5, 3)
                        } else {
                            vm.showToast("Đường kính bi đã khóa")
                        }
                    }
                    menuButton("BI +") {
                        if !vm.settings.calibrationFixed {
                            vm.ballRadius = min(vm.ballRadius + 0.5, 48)
                        } else {
                            vm.showToast("Đường kính bi đã khóa")
                        }
                    }
                }

                sectionTitle("ĐỘ DÀY NÉT (KHÔNG ĐỔI QUỸ ĐẠO)")
                sliderRow("Nét 4 cạnh bàn: \(String(format: "%.1f", vm.settings.boardStrokePt)) pt",
                          value: Binding(get: { Double(vm.settings.boardStrokePt) }, set: { vm.settings.boardStrokePt = Float($0) }),
                          range: 1...12, step: 0.5)
                sliderRow("Nét đường ngắm: \(String(format: "%.1f", vm.settings.pathStrokePt)) pt",
                          value: Binding(get: { Double(vm.settings.pathStrokePt) }, set: { vm.settings.pathStrokePt = Float($0) }),
                          range: 1...12, step: 0.5)
                sliderRow("Viền bi ảo: \(String(format: "%.1f", vm.settings.ghostStrokePt)) pt",
                          value: Binding(get: { Double(vm.settings.ghostStrokePt) }, set: { vm.settings.ghostStrokePt = Float($0) }),
                          range: 1...8, step: 0.5)

                HStack(spacing: 4) {
                    menuButton("TÂM NGẮM", active: vm.settings.showPrecisionCenter) {
                        vm.settings.showPrecisionCenter.toggle()
                    }
                    menuButton("A TỰ MỜ", active: vm.settings.autoDimA) {
                        vm.settings.autoDimA.toggle()
                        if !vm.settings.autoDimA { vm.aHandleSettled = false }
                    }
                }
                HStack(spacing: 4) {
                    menuButton("ĐA MÀU", active: vm.settings.multiColorPath) {
                        vm.settings.multiColorPath.toggle()
                    }
                    menuButton("BI BĂNG", active: vm.settings.showBounceGhosts) {
                        vm.settings.showBounceGhosts.toggle()
                    }
                    menuButton("BI CUỐI", active: vm.settings.showEndGhost) {
                        vm.settings.showEndGhost.toggle()
                    }
                }
                HStack(spacing: 4) {
                    menuButton(vm.settings.showA ? "ẨN A" : "HIỆN A") {
                        vm.settings.showA.toggle()
                    }
                    menuButton(vm.settings.showB ? "ẨN B" : "HIỆN B") {
                        vm.settings.showB.toggle()
                    }
                }

                sliderRow("Độ hiện đường: \(vm.settings.pathOpacity)%",
                          value: Binding(get: { Double(vm.settings.pathOpacity) }, set: { vm.settings.pathOpacity = Int($0) }),
                          range: 10...100, step: 1)
                sliderRow("Độ hiện nút: \(vm.settings.handleOpacity)%",
                          value: Binding(get: { Double(vm.settings.handleOpacity) }, set: { vm.settings.handleOpacity = Int($0) }),
                          range: 25...100, step: 1)
                sliderRow("Cách bi A: \(Int(vm.settings.aDistancePt)) pt",
                          value: Binding(get: { Double(vm.settings.aDistancePt) }, set: { vm.settings.aDistancePt = Float($0) }),
                          range: 36...142, step: 1)

                sectionTitle("TỐC ĐỘ KÉO TÂM A: \(String(format: "%.2fx", vm.settings.sensitivityA))")
                HStack(spacing: 4) {
                    menuButton("A 1×", active: vm.settings.sensitivityA == 1.0) { vm.settings.sensitivityA = 1.0 }
                    menuButton("A 0,2×", active: abs(vm.settings.sensitivityA - 0.2) < 0.01) { vm.settings.sensitivityA = 0.2 }
                    menuButton("A 0,05×", active: abs(vm.settings.sensitivityA - 0.05) < 0.01) { vm.settings.sensitivityA = 0.05 }
                }
                sectionTitle("TỐC ĐỘ KÉO TÂM B: \(String(format: "%.2fx", vm.settings.sensitivityB))")
                HStack(spacing: 4) {
                    menuButton("B 0,5×", active: abs(vm.settings.sensitivityB - 0.5) < 0.01) { vm.settings.sensitivityB = 0.5 }
                    menuButton("B 1×", active: vm.settings.sensitivityB == 1.0) { vm.settings.sensitivityB = 1.0 }
                    menuButton("B 2×", active: vm.settings.sensitivityB == 2.0) { vm.settings.sensitivityB = 2.0 }
                }

                menuButton("LƯU CÀI ĐẶT") {
                    vm.saveImmediate()
                    vm.showToast("Đã lưu toàn bộ cài đặt")
                }

                sectionTitle("CẬP NHẬT TỰ ĐỘNG (SIDESTORE)")
                HStack(spacing: 4) {
                    menuButton(updater.isChecking ? "ĐANG KIỂM TRA..." : "KIỂM TRA BẢN MỚI", active: updater.hasUpdate) {
                        updater.checkForUpdates(silent: false) { msg in
                            vm.showToast(msg)
                        }
                    }
                    menuButton("MỞ SIDESTORE") {
                        updater.openSideStoreOrCopySource { msg in
                            vm.showToast(msg)
                        }
                    }
                }
                caption("Phiên bản: \(updater.currentVersionLabel)")
            }
            .padding(.vertical, 2)
        }
        .frame(height: 255)
    }

    // MARK: - Pocket Panel (V1.9 Custom Jaw Direction)

    private var pocketPanel: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 6) {
                sectionTitle("LỖ & MÁ LỖ • V1.9")
                menuButton(vm.settings.stopAtPocketMouth ? "LỖ: BẬT" : "LỖ: TẮT", active: vm.settings.stopAtPocketMouth) {
                    vm.settings.stopAtPocketMouth.toggle()
                }
                caption("TẮT = phản xạ 4 cạnh bàn, không xử lý lỗ/má lỗ.")

                pocketPctSlider("Miệng 4 lỗ góc", keyPath: \.cornerMouth, range: 6...20)
                pocketPctSlider("Miệng 2 lỗ giữa", keyPath: \.middleMouth, range: 5...22)
                pocketPctSlider("Độ sâu má góc", keyPath: \.cornerJaw, range: 0...6)
                pocketPctSlider("Độ sâu má giữa", keyPath: \.middleJaw, range: 0...6)
                pocketDirectionSlider("Hướng vát GÓC", keyPath: \.cornerJawDirection)
                pocketDirectionSlider("Hướng vát GIỮA", keyPath: \.middleJawDirection)
                pocketOffsetSlider("Dời lỗ giữa trái", keyPath: \.leftMiddleOffset)
                pocketOffsetSlider("Dời lỗ giữa phải", keyPath: \.rightMiddleOffset)

                caption("HƯỚNG VÁT: +100% lồi • 0% thẳng • -100% lõm.")
                menuButton("RESET MẶC ĐỊNH") {
                    vm.resetPocketDefaults()
                }
                caption("Vàng = má lỗ phản xạ • Xanh = miệng lỗ mở.")
            }
            .padding(.vertical, 2)
        }
        .frame(height: 255)
    }

    // MARK: - UI Helpers

    private func pocketPctSlider(_ title: String, keyPath: WritableKeyPath<PocketLayout, Float>, range: ClosedRange<Int>) -> some View {
        let pct = Int(round(vm.settings.pocketLayout[keyPath: keyPath] * 100))
        return sliderRow("\(title): \(pct)%",
                         value: Binding(
                            get: { Double(pct) },
                            set: {
                                var p = vm.settings.pocketLayout
                                p[keyPath: keyPath] = Float($0) / 100.0
                                vm.settings.pocketLayout = p.safe()
                            }
                         ),
                         range: Double(range.lowerBound)...Double(range.upperBound),
                         step: 1)
    }

    private func pocketDirectionSlider(_ title: String, keyPath: WritableKeyPath<PocketLayout, Float>) -> some View {
        let pct = Int(round(vm.settings.pocketLayout[keyPath: keyPath] * 100))
        let tag = pct < 0 ? " • LÕM" : (pct > 0 ? " • LỒI" : " • THẲNG")
        let sign = pct > 0 ? "+" : ""
        return sliderRow("\(title): \(sign)\(pct)%\(tag)",
                         value: Binding(
                            get: { Double(pct) },
                            set: {
                                var p = vm.settings.pocketLayout
                                p[keyPath: keyPath] = Float($0) / 100.0
                                vm.settings.pocketLayout = p.safe()
                            }
                         ),
                         range: -100...100,
                         step: 5)
    }

    private func pocketOffsetSlider(_ title: String, keyPath: WritableKeyPath<PocketLayout, Float>) -> some View {
        let pct = Int(round(vm.settings.pocketLayout[keyPath: keyPath] * 100))
        let sign = pct > 0 ? "+" : ""
        return sliderRow("\(title): \(sign)\(pct)%",
                         value: Binding(
                            get: { Double(pct) },
                            set: {
                                var p = vm.settings.pocketLayout
                                p[keyPath: keyPath] = Float($0) / 100.0
                                vm.settings.pocketLayout = p.safe()
                            }
                         ),
                         range: -16...16,
                         step: 1)
    }

    private func sliderRow(_ label: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(.white.opacity(0.92))
            Slider(value: value, in: range, step: step)
                .tint(Color(red: 45/255, green: 239/255, blue: 249/255))
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .foregroundColor(Color(red: 130/255, green: 240/255, blue: 220/255))
            .padding(.top, 3)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10))
            .foregroundColor(.white.opacity(0.75))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func menuButton(_ title: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundColor(active ? .black : .white)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(active ? Color(red: 85/255, green: 235/255, blue: 250/255) : Color.white.opacity(0.14))
                )
        }
        .buttonStyle(.plain)
    }
}

private extension CGFloat {
    func clamped(to range: ClosedRange<CGFloat>) -> CGFloat {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
