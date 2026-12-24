import Foundation
#if canImport(Network)
import Network
#endif

/// Shared constants & IPC between Main App and ReplayKit Broadcast Extension.
/// Dual-transport:
/// 1) Localhost TCP (127.0.0.1:49152) with buffered chunk reader & compact JPEG frames (~5 KB/frame)
/// 2) App Group container file fallback (live_detected_aim.json + live_preview.jpg)
public enum LiveAimIPC {
    public static let defaultAppGroup = "group.vn.aimextender.ios"
    public static let settingsKey = "vn.aimextender.ios.settings.v19"
    public static let liveFrameFileName = "live_detected_aim.json"
    public static let livePreviewFileName = "live_preview.jpg"
    public static let darwinNotificationName = "vn.aimextender.ios.liveFrameReady" as CFString
    public static let localPort: UInt16 = 49152
    public static let packetMagic: UInt32 = 0x4149_4D31 // "AIM1"

    /// Discover the exact embedded Broadcast Extension bundle ID at runtime
    /// (works even when SideStore or Sideloadly appends a Team ID suffix).
    public static func broadcastExtensionBundleID() -> String? {
        if let plugInsURL = Bundle.main.builtInPlugInsURL,
           let items = try? FileManager.default.contentsOfDirectory(
               at: plugInsURL,
               includingPropertiesForKeys: nil,
               options: [.skipsHiddenFiles]
           ) {
            for item in items where item.pathExtension == "appex" {
                if let extBundle = Bundle(url: item),
                   let extID = extBundle.bundleIdentifier,
                   !extID.isEmpty {
                    return extID
                }
            }
        }
        if let bundleID = Bundle.main.bundleIdentifier {
            return "\(bundleID).broadcast"
        }
        return nil
    }

    public static var appGroupID: String {
        var candidates: [String] = []
        if let bundleID = Bundle.main.bundleIdentifier {
            let mainID: String
            if bundleID.hasSuffix(".broadcast") {
                mainID = String(bundleID.dropLast(".broadcast".count))
            } else if bundleID.contains(".broadcast.") {
                mainID = bundleID.replacingOccurrences(of: ".broadcast.", with: ".")
            } else {
                mainID = bundleID
            }
            candidates.append("group.\(mainID)")
            let parts = mainID.split(separator: ".")
            if parts.count >= 4 {
                let team = parts.last!
                candidates.append("group.vn.aimextender.ios.\(team)")
            }
        }
        if let id = Bundle.main.object(forInfoDictionaryKey: "AimAppGroupID") as? String, !id.isEmpty {
            candidates.append(id)
        }
        candidates.append(defaultAppGroup)

        for candidate in candidates {
            if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: candidate) != nil {
                return candidate
            }
        }
        return candidates.first ?? defaultAppGroup
    }

    public static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: appGroupID) ?? .standard
    }

    public static var liveFrameURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupID)?
            .appendingPathComponent(liveFrameFileName)
    }

    public static var livePreviewURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupID)?
            .appendingPathComponent(livePreviewFileName)
    }

    public static func writeLiveAim(_ payload: LiveDetectedAim, previewJPEG: Data? = nil) {
        if let img = previewJPEG, let imgURL = livePreviewURL {
            try? img.write(to: imgURL, options: .atomic)
        }
        guard let url = liveFrameURL,
              let data = try? JSONEncoder().encode(payload) else { return }
        try? data.write(to: url, options: .atomic)
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(darwinNotificationName),
            nil,
            nil,
            true
        )
    }

    public static func readLiveAim() -> (aim: LiveDetectedAim, previewJPEG: Data?)? {
        guard let url = liveFrameURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(LiveDetectedAim.self, from: data) else {
            return nil
        }
        let img = livePreviewURL.flatMap { try? Data(contentsOf: $0) }
        return (decoded, img)
    }

    /// Wire packet: [4B BE magic][4B BE jsonLen][json][4B BE imgLen][jpegBytes]
    public static func packFrame(aim: LiveDetectedAim, previewJPEG: Data?) -> Data? {
        guard let json = try? JSONEncoder().encode(aim) else { return nil }
        let img = previewJPEG ?? Data()
        var packet = Data(capacity: 12 + json.count + img.count)
        var magic = packetMagic.bigEndian
        var jLen = UInt32(json.count).bigEndian
        var iLen = UInt32(img.count).bigEndian
        withUnsafeBytes(of: &magic) { packet.append(contentsOf: $0) }
        withUnsafeBytes(of: &jLen) { packet.append(contentsOf: $0) }
        packet.append(json)
        withUnsafeBytes(of: &iLen) { packet.append(contentsOf: $0) }
        packet.append(img)
        return packet
    }
}

public struct DetectedRay: Codable, Equatable {
    public var origin: V2
    public var direction: V2
    public var supportLength: Float
    public var confidence: Float

    public init(origin: V2, direction: V2, supportLength: Float, confidence: Float) {
        self.origin = origin
        self.direction = direction
        self.supportLength = supportLength
        self.confidence = confidence
    }
}

public struct LiveDetectedAim: Codable, Equatable {
    public var timestamp: Double
    public var isBroadcasting: Bool
    public var tableAspect: Float
    public var previewWidth: Int
    public var previewHeight: Int
    public var rays: [DetectedRay]
    public var junction: V2?

    public init(
        timestamp: Double = Date().timeIntervalSince1970,
        isBroadcasting: Bool = true,
        tableAspect: Float = 0.52,
        previewWidth: Int = 0,
        previewHeight: Int = 0,
        rays: [DetectedRay] = [],
        junction: V2? = nil
    ) {
        self.timestamp = timestamp
        self.isBroadcasting = isBroadcasting
        self.tableAspect = tableAspect
        self.previewWidth = previewWidth
        self.previewHeight = previewHeight
        self.rays = rays
        self.junction = junction
    }
}

#if canImport(Network)
/// Lightweight localhost TCP sender used inside ReplayKit Broadcast Extension.
public final class LocalFrameSender {
    private var connection: NWConnection?
    private let queue = DispatchQueue(label: "vn.aimextender.local.sender")
    private var isReady = false
    private var isSending = false
    private var lastConnectAttempt: CFAbsoluteTime = 0

    public init() {}

    public func connect() {
        queue.async { [weak self] in
            self?.openConnectionLocked()
        }
    }

    public func disconnect() {
        queue.async { [weak self] in
            self?.connection?.cancel()
            self?.connection = nil
            self?.isReady = false
            self?.isSending = false
        }
    }

    public func send(aim: LiveDetectedAim, previewJPEG: Data?) {
        guard let packet = LiveAimIPC.packFrame(aim: aim, previewJPEG: previewJPEG) else { return }
        queue.async { [weak self] in
            guard let self = self else { return }
            if self.connection == nil {
                let now = CFAbsoluteTimeGetCurrent()
                if now - self.lastConnectAttempt > 0.6 {
                    self.openConnectionLocked()
                }
                return
            }
            guard self.isReady, !self.isSending else { return }
            self.isSending = true
            self.connection?.send(content: packet, completion: .contentProcessed { [weak self] err in
                guard let self = self else { return }
                self.isSending = false
                if err != nil {
                    self.connection?.cancel()
                    self.connection = nil
                    self.isReady = false
                }
            })
        }
    }

    private func openConnectionLocked() {
        lastConnectAttempt = CFAbsoluteTimeGetCurrent()
        connection?.cancel()
        isReady = false
        isSending = false
        guard let port = NWEndpoint.Port(rawValue: LiveAimIPC.localPort) else { return }
        let conn = NWConnection(host: NWEndpoint.Host("127.0.0.1"), port: port, using: .tcp)
        conn.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .ready:
                self.isReady = true
            case .failed, .cancelled:
                self.isReady = false
                self.isSending = false
                self.connection = nil
            default:
                break
            }
        }
        self.connection = conn
        conn.start(queue: queue)
    }
}

/// Lightweight buffered localhost TCP receiver used inside Main App's LivePiPManager.
public final class LocalFrameReceiver {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "vn.aimextender.local.receiver")
    private var activeConnections: [ObjectIdentifier: ConnectionState] = [:]
    public var onFrameReceived: ((LiveDetectedAim, Data?) -> Void)?

    private final class ConnectionState {
        let connection: NWConnection
        var buffer = Data()
        init(connection: NWConnection) {
            self.connection = connection
        }
    }

    public init() {}

    public func ensureRunning() {
        queue.async { [weak self] in
            guard let self = self, self.listener == nil else { return }
            self.startLocked()
        }
    }

    public func start() {
        ensureRunning()
    }

    public func stop() {
        queue.async { [weak self] in
            self?.listener?.cancel()
            self?.listener = nil
            self?.activeConnections.values.forEach { $0.connection.cancel() }
            self?.activeConnections.removeAll()
        }
    }

    private func startLocked() {
        guard let port = NWEndpoint.Port(rawValue: LiveAimIPC.localPort) else { return }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: params, on: port) else { return }
        listener.newConnectionHandler = { [weak self] conn in
            self?.handle(connection: conn)
        }
        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.listener = nil
            default:
                break
            }
        }
        self.listener = listener
        listener.start(queue: self.queue)
    }

    private func handle(connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        let state = ConnectionState(connection: connection)
        activeConnections[id] = state
        connection.start(queue: queue)
        receiveChunk(for: id)
    }

    private func receiveChunk(for id: ObjectIdentifier) {
        guard let state = activeConnections[id] else { return }
        state.connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, isComplete, error in
            guard let self = self, let st = self.activeConnections[id] else { return }
            if let chunk = data, !chunk.isEmpty {
                st.buffer.append(chunk)
                self.drainBuffer(st)
            }
            if error != nil || isComplete {
                st.connection.cancel()
                self.activeConnections.removeValue(forKey: id)
                return
            }
            self.receiveChunk(for: id)
        }
    }

    private func drainBuffer(_ st: ConnectionState) {
        while true {
            guard st.buffer.count >= 12 else { return }
            let magic = readUInt32BE(st.buffer, offset: 0)
            if magic != LiveAimIPC.packetMagic {
                st.buffer.removeAll(keepingCapacity: true)
                return
            }
            let jsonLen = Int(readUInt32BE(st.buffer, offset: 4))
            guard jsonLen > 0, jsonLen < 65536 else {
                st.buffer.removeAll(keepingCapacity: true)
                return
            }
            guard st.buffer.count >= 8 + jsonLen + 4 else { return }
            let imgLen = Int(readUInt32BE(st.buffer, offset: 8 + jsonLen))
            guard imgLen >= 0, imgLen < 256_000 else {
                st.buffer.removeAll(keepingCapacity: true)
                return
            }
            let totalLen = 12 + jsonLen + imgLen
            guard st.buffer.count >= totalLen else { return }

            let jsonSlice = st.buffer.subdata(in: 8..<(8 + jsonLen))
            let imgSlice: Data? = imgLen > 0
                ? st.buffer.subdata(in: (12 + jsonLen)..<totalLen)
                : nil
            st.buffer.removeSubrange(0..<totalLen)

            if let aim = try? JSONDecoder().decode(LiveDetectedAim.self, from: jsonSlice) {
                DispatchQueue.main.async { [weak self] in
                    self?.onFrameReceived?(aim, imgSlice)
                }
            }
        }
    }

    private func readUInt32BE(_ data: Data, offset: Int) -> UInt32 {
        let b0 = UInt32(data[data.startIndex + offset]) << 24
        let b1 = UInt32(data[data.startIndex + offset + 1]) << 16
        let b2 = UInt32(data[data.startIndex + offset + 2]) << 8
        let b3 = UInt32(data[data.startIndex + offset + 3])
        return b0 | b1 | b2 | b3
    }
}
#endif
