import Foundation

/// Shared constants & lightweight IPC between Main App and ReplayKit Broadcast Extension.
public enum LiveAimIPC {
    public static let defaultAppGroup = "group.vn.aimextender.ios"
    public static let settingsKey = "vn.aimextender.ios.settings.v19"
    public static let liveFrameFileName = "live_detected_aim.json"
    public static let darwinNotificationName = "vn.aimextender.ios.liveFrameReady" as CFString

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
}

/// Normalized (0..1 relative to the calibrated table box) ray detected from StarMaker's white guideline.
public struct DetectedRay: Codable, Equatable {
    /// Start point in normalized table coordinates (0..1 along table width/height).
    public var origin: V2
    /// Unit direction vector in table pixel-aspect space.
    public var direction: V2
    /// Length of the detected white segment in normalized table units.
    public var supportLength: Float
    /// Confidence score (0..1).
    public var confidence: Float

    public init(origin: V2, direction: V2, supportLength: Float, confidence: Float) {
        self.origin = origin
        self.direction = direction
        self.supportLength = supportLength
        self.confidence = confidence
    }
}

/// Lightweight payload (~200 bytes) written by Broadcast Extension and rendered by Main App's PiP.
public struct LiveDetectedAim: Codable, Equatable {
    public var timestamp: Double
    public var isBroadcasting: Bool
    /// Aspect ratio (width / height) of the calibrated table box on screen.
    public var tableAspect: Float
    /// Up to 2 detected white aim rays (e.g., target ball outgoing ray & cue deflection ray).
    public var rays: [DetectedRay]
    /// Optional detected ghost-circle / impact junction in normalized table coordinates (0..1).
    public var junction: V2?

    public init(
        timestamp: Double = Date().timeIntervalSince1970,
        isBroadcasting: Bool = true,
        tableAspect: Float = 0.52,
        rays: [DetectedRay] = [],
        junction: V2? = nil
    ) {
        self.timestamp = timestamp
        self.isBroadcasting = isBroadcasting
        self.tableAspect = tableAspect
        self.rays = rays
        self.junction = junction
    }
}
