import SwiftUI

public struct ContentView: View {
    @StateObject private var vm = AimViewModel()
    @StateObject private var pipManager = LivePiPManager()

    public init() {}

    public var body: some View {
        GeometryReader { geo in
            ZStack {
                AimCanvasView(vm: vm)
                DraggableHandlesView(vm: vm)

                // Visible compact PiP video preview in bottom-right corner so iOS 16 marks PiP eligible
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        PiPHostLayerView(pipManager: pipManager)
                            .frame(width: 96, height: 170)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(pipManager.isPiPPossible ? Color.green.opacity(0.7) : Color.white.opacity(0.25), lineWidth: 1)
                            )
                            .padding(.trailing, 10)
                            .padding(.bottom, 26)
                            .allowsHitTesting(false)
                    }
                }

                FloatingMenuView(vm: vm, pipManager: pipManager)

                if let toast = vm.toastMessage {
                    VStack {
                        Spacer()
                        Text(toast)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(Capsule().fill(Color.black.opacity(0.82)))
                            .padding(.bottom, 34)
                    }
                    .transition(.opacity)
                    .allowsHitTesting(false)
                }
            }
            .onAppear {
                vm.canvasSize = geo.size
                pipManager.bindSettingsProvider { vm.settings }
                pipManager.onStatusMessage = { msg in
                    vm.showToast(msg)
                }
            }
            .onChange(of: geo.size) { newSize in
                vm.canvasSize = newSize
            }
        }
        .ignoresSafeArea()
        .statusBar(hidden: true)
        .sheet(isPresented: $vm.showingPhotoPicker) {
            PhotoPicker { image in
                vm.screenshotImage = image
                vm.backgroundMode = .screenshot
                vm.showToast("Đã tải ảnh chụp màn hình")
            }
        }
    }
}
