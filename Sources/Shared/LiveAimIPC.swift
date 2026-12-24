import Foundation
#if canImport(Network)
import Network
#endif

/// Shared constants & IPC between Main App and ReplayKit Broadcast Extension.
/// Uses BOTH localhost TCP (127.0.0.1:49152 — works 100% on free Apple IDs / Sideloadly without App Groups!)
/// and App Group file fallback.
public enum LiveAimIPC {
    public static let defaultAppGroup = "group.vn.aimextender.ios"
    public static let settingsKey = "vn.aimextender.ios.settings.v19"
    public static let liveFrameFileName = "live_detected_aim.json"
    public static let darwinNotificationName = "vn.aimextender.ios.liveFrameReady" as CFString
    public static let localPort: UInt16 = 49152

    public static var appGroupID: String {
        var candidates: [String] = []
        if let bundleID = Bundle.main.bundleIdentifier {
            let mainID = bundleID.hasSuffix(".broadcast")
                ? String(bundleID.dropLast(".broadcast".count))
                : bundleID
            candidates.append("group.\(mainID)")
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

    public static func writeLiveAim(_ payload: LiveDetectedAim) {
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

    public static func readLiveAim() -> LiveDetectedAim? {
        guard let url = liveFrameURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(LiveDetectedAim.self, from: data) else {
            return nil
        }
        return decoded
    }

    /// Encode a wire packet: [4-byte BE jsonLen][jsonBytes][4-byte BE bgraLen][bgraBytes]
    public static func packFrame(aim: LiveDetectedAim, previewBGRA: Data?) -> Data? {
        guard let json = try? JSONEncoder().encode(aim) else { return nil }
        let bgra = previewBGRA ?? Data()
        var packet = Data(capacity: 8 + json.count + bgra.count)
        var jLen = UInt32(json.count).bigEndian
        var bLen = UInt32(bgra.count).bigEndian
        withUnsafeBytes(of: &jLen) { packet.append(contentsOf: $0) }
        packet.append(json)
        withUnsafeBytes(of: &bLen) { packet.append(contentsOf: $0) }
        packet.append(bgra)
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

    public func send(aim: LiveDetectedAim, previewBGRA: Data?) {
        guard let packet = LiveAimIPC.packFrame(aim: aim, previewBGRA: previewBGRA) else { return }
        queue.async { [weak self] in
            guard let self = self else { return }
            if self.connection == nil {
                self.openConnectionLocked()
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
        connection?.cancel()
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

/// Lightweight localhost TCP receiver used inside Main App's LivePiPManager.
public final class LocalFrameReceiver {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "vn.aimextender.local.receiver")
    public var onFrameReceived: ((LiveDetectedAim, Data?) -> Void)?

    public init() {}

    public func start() {
        queue.async { [weak self] in
            guard let self = self, self.listener == nil else { return }
            guard let port = NWEndpoint.Port(rawValue: LiveAimIPC.localPort) else { return }
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            guard let listener = try? NWListener(using: params, on: port) else { return }
            listener.newConnectionHandler = { [weak self] conn in
                self?.handle(connection: conn)
            }
            listener.stateUpdateHandler = { [weak self] state in
                if case .failed = state {
                    self?.listener?.cancel()
                    self?.listener = nil
                }
            }
            self.listener = listener
            listener.start(queue: self.queue)
        }
    }

    public func stop() {
        queue.async { [weak self] in
            self?.listener?.cancel()
            self?.listener = nil
        }
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        readNextPacket(on: connection)
    }

    private func readNextPacket(on connection: NWConnection) {
        // Read 4-byte json length
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] data, _, isComplete, error in
            guard let self = self, error == nil, let d = data, d.count == 4 else {
                connection.cancel()
                return
            }
            let jsonLen = Int(d.withUnsafeBytes { $0.load(as: UInt32.self).bigEndian })
            guard jsonLen > 0, jsonLen < 65536 else {
                connection.cancel()
                return
            }
            connection.receive(minimumIncompleteLength: jsonLen, maximumLength: jsonLen) { jsonData, _, _, err2 in
                guard err2 == nil, let jd = jsonData, jd.count == jsonLen,
                      let aim = try? JSONDecoder().decode(LiveDetectedAim.self, from: jd) else {
                    connection.cancel()
                    return
                }
                connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { bLenData, _, _, err3 in
                    guard err3 == nil, let bd = bLenData, bd.count == 4 else {
                        connection.cancel()
                        return
                    }
                    let bgraLen = Int(bd.withUnsafeBytes { $0.load(as: UInt32.self).bigEndian })
                    guard bgraLen >= 0, bgraLen < 512_000 else {
                        connection.cancel()
                        return
                    }
                    if bgraLen == 0 {
                        DispatchQueue.main.async { self.onFrameReceived?(aim, nil) }
                        if !isComplete { self.readNextPacket(on: connection) }
                        return
                    }
                    connection.receive(minimumIncompleteLength: bgraLen, maximumLength: bgraLen) { imgData, _, _, err4 in
                        guard err4 == nil, let idata = imgData, idata.count == bgraLen else {
                            connection.cancel()
                            return
                        }
                        DispatchQueue.main.async {
                            self.onFrameReceived?(aim, idata)
                        }
                        self.readNextPacket(on: connection)
                    }
                }
            }
        }
    }
}
#endif
