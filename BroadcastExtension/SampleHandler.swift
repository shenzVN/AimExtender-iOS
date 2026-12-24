import ReplayKit
import CoreVideo
import CoreMedia
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Foundation

/// Ultra-lightweight ReplayKit Broadcast Upload Extension (< 18 MB RAM).
/// Crops the StarMaker billiard table directly from NV12/BGRA pixel buffers,
/// detects white aim guidelines, encodes a compact ~5 KB JPEG preview,
/// and streams over BOTH localhost TCP (127.0.0.1:49152) and App Group fallback.
final class SampleHandler: RPBroadcastSampleHandler {

    private let gridW = 144
    private let gridH = 260
    private var scratchBGRA: [UInt8] = []
    private var lastProcessTime: CFAbsoluteTime = 0
    private let minFrameInterval: CFAbsoluteTime = 0.08 // ~12 FPS

    // StarMaker portrait billiard table defaults (overridden by App Group calibration if available)
    private var tableLeft: Float = 0.255
    private var tableTop: Float = 0.335
    private var tableRight: Float = 0.745
    private var tableBottom: Float = 0.765
    private var lastSettingsReload: CFAbsoluteTime = 0

    private let sender = LocalFrameSender()

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        scratchBGRA = [UInt8](repeating: 0, count: gridW * gridH * 4)
        reloadCalibration()
        sender.connect()
        let hello = LiveDetectedAim(isBroadcasting: true, tableAspect: currentAspect(), previewWidth: 0, previewHeight: 0, rays: [], junction: nil)
        sender.send(aim: hello, previewJPEG: nil)
        LiveAimIPC.writeLiveAim(hello, previewJPEG: nil)
    }

    override func broadcastPaused() {}
    override func broadcastResumed() {
        reloadCalibration()
        sender.connect()
    }

    override func broadcastFinished() {
        let bye = LiveDetectedAim(isBroadcasting: false, tableAspect: currentAspect(), previewWidth: 0, previewHeight: 0, rays: [], junction: nil)
        sender.send(aim: bye, previewJPEG: nil)
        LiveAimIPC.writeLiveAim(bye, previewJPEG: nil)
        sender.disconnect()
        scratchBGRA.removeAll(keepingCapacity: false)
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video else { return }

        let now = CFAbsoluteTimeGetCurrent()
        if now - lastProcessTime < minFrameInterval { return }
        lastProcessTime = now

        if now - lastSettingsReload > 2.0 {
            reloadCalibration()
            lastSettingsReload = now
        }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        if scratchBGRA.count != gridW * gridH * 4 {
            scratchBGRA = [UInt8](repeating: 0, count: gridW * gridH * 4)
        }

        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let srcW = CVPixelBufferGetWidth(pixelBuffer)
        let srcH = CVPixelBufferGetHeight(pixelBuffer)
        guard srcW > 64, srcH > 64 else { return }

        let cropX0 = max(0, min(srcW - 2, Int(Float(srcW) * tableLeft)))
        let cropY0 = max(0, min(srcH - 2, Int(Float(srcH) * tableTop)))
        let cropX1 = max(cropX0 + 2, min(srcW - 1, Int(Float(srcW) * tableRight)))
        let cropY1 = max(cropY0 + 2, min(srcH - 1, Int(Float(srcH) * tableBottom)))
        let cropW = cropX1 - cropX0
        let cropH = cropY1 - cropY0
        let aspect = Float(cropW) / Float(max(cropH, 1))

        let format = CVPixelBufferGetPixelFormatType(pixelBuffer)
        var sampledOK = false

        if format == kCVPixelFormatType_32BGRA {
            sampledOK = downsampleBGRA(
                pixelBuffer: pixelBuffer,
                cropX0: cropX0, cropY0: cropY0, cropW: cropW, cropH: cropH
            )
        } else if format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange ||
                  format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange {
            sampledOK = downsampleNV12(
                pixelBuffer: pixelBuffer,
                fullRange: format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                cropX0: cropX0, cropY0: cropY0, cropW: cropW, cropH: cropH
            )
        }

        guard sampledOK else { return }

        var detected = scratchBGRA.withUnsafeBufferPointer { ptr -> LiveDetectedAim in
            guard let base = ptr.baseAddress else {
                return LiveDetectedAim(isBroadcasting: true, tableAspect: aspect, rays: [], junction: nil)
            }
            return AimLineDetector.detectFromBGRA(
                base,
                width: gridW,
                height: gridH,
                bytesPerRow: gridW * 4,
                tableAspect: aspect
            )
        }
        detected.previewWidth = gridW
        detected.previewHeight = gridH

        let jpegData = encodePreviewJPEG()
        sender.send(aim: detected, previewJPEG: jpegData)
        LiveAimIPC.writeLiveAim(detected, previewJPEG: jpegData)
    }

    // MARK: - Compact JPEG Encoding (~4-7 KB)

    private func encodePreviewJPEG() -> Data? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        let rawData = Data(scratchBGRA)
        guard let provider = CGDataProvider(data: rawData as CFData),
              let cgImage = CGImage(
                width: gridW,
                height: gridH,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: gridW * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo,
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ) else { return nil }

        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let opts: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.58]
        CGImageDestinationAddImage(dest, cgImage, opts as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    // MARK: - Zero-Allocation Pixel Sampling

    private func downsampleBGRA(
        pixelBuffer: CVPixelBuffer,
        cropX0: Int, cropY0: Int, cropW: Int, cropH: Int
    ) -> Bool {
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer)?.assumingMemoryBound(to: UInt8.self) else {
            return false
        }
        let stride = CVPixelBufferGetBytesPerRow(pixelBuffer)
        for gy in 0..<gridH {
            let sy = cropY0 + (gy * cropH) / gridH
            let rowPtr = base + sy * stride
            let dstRow = gy * gridW * 4
            for gx in 0..<gridW {
                let sx = cropX0 + (gx * cropW) / gridW
                let sOff = sx * 4
                let dOff = dstRow + gx * 4
                scratchBGRA[dOff] = rowPtr[sOff]
                scratchBGRA[dOff + 1] = rowPtr[sOff + 1]
                scratchBGRA[dOff + 2] = rowPtr[sOff + 2]
                scratchBGRA[dOff + 3] = 255
            }
        }
        return true
    }

    private func downsampleNV12(
        pixelBuffer: CVPixelBuffer,
        fullRange: Bool,
        cropX0: Int, cropY0: Int, cropW: Int, cropH: Int
    ) -> Bool {
        guard let yBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0)?.assumingMemoryBound(to: UInt8.self),
              let uvBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1)?.assumingMemoryBound(to: UInt8.self) else {
            return false
        }
        let yStride = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
        let uvStride = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1)

        for gy in 0..<gridH {
            let sy = cropY0 + (gy * cropH) / gridH
            let yRow = yBase + sy * yStride
            let uvRow = uvBase + (sy >> 1) * uvStride
            let dstRow = gy * gridW * 4

            for gx in 0..<gridW {
                let sx = cropX0 + (gx * cropW) / gridW
                let yRaw = Int(yRow[sx])
                let uvIdx = (sx >> 1) * 2
                let cb = Int(uvRow[uvIdx]) - 128
                let cr = Int(uvRow[uvIdx + 1]) - 128

                let yVal = fullRange ? yRaw : max(0, (yRaw - 16) * 298 >> 8)
                let r = (yVal + ((359 * cr) >> 8)).clampedByte()
                let g = (yVal - ((88 * cb + 183 * cr) >> 8)).clampedByte()
                let b = (yVal + ((454 * cb) >> 8)).clampedByte()

                let dOff = dstRow + gx * 4
                scratchBGRA[dOff] = b
                scratchBGRA[dOff + 1] = g
                scratchBGRA[dOff + 2] = r
                scratchBGRA[dOff + 3] = 255
            }
        }
        return true
    }

    // MARK: - Calibration Sync

    private struct CalibrationSlice: Decodable {
        let leftFraction: Float
        let topFraction: Float
        let rightFraction: Float
        let bottomFraction: Float
    }

    private func reloadCalibration() {
        guard let data = LiveAimIPC.sharedDefaults.data(forKey: LiveAimIPC.settingsKey),
              let slice = try? JSONDecoder().decode(CalibrationSlice.self, from: data) else {
            return
        }
        tableLeft = slice.leftFraction.clamped(to: 0.0...0.9)
        tableTop = slice.topFraction.clamped(to: 0.0...0.9)
        tableRight = slice.rightFraction.clamped(to: (tableLeft + 0.05)...1.0)
        tableBottom = slice.bottomFraction.clamped(to: (tableTop + 0.05)...1.0)
    }

    private func currentAspect() -> Float {
        let w = max(tableRight - tableLeft, 0.05)
        let h = max(tableBottom - tableTop, 0.05)
        return (w * 0.4618) / h
    }
}

private extension Int {
    @inline(__always)
    func clampedByte() -> UInt8 {
        if self <= 0 { return 0 }
        if self >= 255 { return 255 }
        return UInt8(self)
    }
}
