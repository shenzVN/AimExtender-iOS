import SwiftUI

public struct DraggableHandlesView: View {
    @ObservedObject var vm: AimViewModel

    private let handleSize: CGFloat = 42

    public var body: some View {
        ZStack {
            if !vm.quickHidden {
                if vm.settings.showA {
                    HandleCircleView(
                        id: "A",
                        strokeColor: .white,
                        center: HandleMath.handleCenter(anchor: vm.pointA, offset: vm.aOffset),
                        size: handleSize,
                        opacity: aHandleOpacity,
                        gain: vm.settings.sensitivityA,
                        screenW: vm.screenW,
                        screenH: vm.screenH,
                        onDragBegin: { vm.aHandleSettled = false },
                        onDragCenter: { newCenter in
                            let newAnchor = PrecisionCenterMath.aimingPoint(handleCenter: newCenter, handleOffset: vm.aOffset)
                            vm.pointA = newAnchor
                        },
                        onDragEnd: {
                            if vm.settings.autoDimA { vm.aHandleSettled = true }
                            vm.saveImmediate()
                        }
                    )
                }

                if vm.settings.showB {
                    HandleCircleView(
                        id: "B",
                        strokeColor: .yellow,
                        center: vm.pointB,
                        size: handleSize,
                        opacity: Double(vm.settings.handleOpacity) / 100.0,
                        gain: vm.settings.sensitivityB,
                        screenW: vm.screenW,
                        screenH: vm.screenH,
                        onDragBegin: {},
                        onDragCenter: { newCenter in
                            vm.pointB = newCenter
                        },
                        onDragEnd: { vm.saveImmediate() }
                    )
                }

                if vm.calibrating && !vm.settings.calibrationFixed {
                    HandleCircleView(
                        id: "T",
                        strokeColor: .green,
                        center: V2(vm.board.left, vm.board.top),
                        size: handleSize,
                        opacity: Double(vm.settings.handleOpacity) / 100.0,
                        gain: 1.0,
                        screenW: vm.screenW,
                        screenH: vm.screenH,
                        onDragBegin: {},
                        onDragCenter: { newCenter in
                            var b = vm.board
                            b.left = newCenter.x
                            b.top = newCenter.y
                            vm.board = b
                        },
                        onDragEnd: { vm.saveImmediate() }
                    )

                    HandleCircleView(
                        id: "R",
                        strokeColor: .cyan,
                        center: V2(vm.board.right, vm.board.bottom),
                        size: handleSize,
                        opacity: Double(vm.settings.handleOpacity) / 100.0,
                        gain: 1.0,
                        screenW: vm.screenW,
                        screenH: vm.screenH,
                        onDragBegin: {},
                        onDragCenter: { newCenter in
                            var b = vm.board
                            b.right = newCenter.x
                            b.bottom = newCenter.y
                            vm.board = b
                        },
                        onDragEnd: { vm.saveImmediate() }
                    )
                }
            }
        }
        .ignoresSafeArea()
    }

    private var aHandleOpacity: Double {
        let base = Double(vm.settings.handleOpacity) / 100.0
        return (vm.settings.autoDimA && vm.aHandleSettled) ? max(base * 0.25, 0.14) : base
    }
}

private struct HandleCircleView: View {
    let id: String
    let strokeColor: Color
    let center: V2
    let size: CGFloat
    let opacity: Double
    let gain: Float
    let screenW: Float
    let screenH: Float
    let onDragBegin: () -> Void
    let onDragCenter: (V2) -> Void
    let onDragEnd: () -> Void

    @State private var dragStartCenter: V2?

    var body: some View {
        ZStack {
            Circle()
                .fill(Color(red: 19/255, green: 30/255, blue: 40/255).opacity(0.86))
            Circle()
                .stroke(strokeColor, lineWidth: 2)
            Text(id)
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundColor(.white)
        }
        .frame(width: size, height: size)
        .opacity(opacity)
        .position(x: CGFloat(center.x), y: CGFloat(center.y))
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { value in
                    if dragStartCenter == nil {
                        dragStartCenter = center
                        onDragBegin()
                    }
                    guard let start = dragStartCenter else { return }
                    let updated = PrecisionCenterMath.dragHandleCenter(
                        startCenter: start,
                        touchDeltaX: Float(value.translation.width),
                        touchDeltaY: Float(value.translation.height),
                        gain: gain,
                        handleSize: Float(size),
                        screenWidth: screenW,
                        screenHeight: screenH
                    )
                    onDragCenter(updated)
                }
                .onEnded { _ in
                    dragStartCenter = nil
                    onDragEnd()
                }
        )
    }
}
