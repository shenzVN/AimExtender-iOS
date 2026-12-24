import Foundation
import UIKit

/// Checks the public SideStore/AltStore Source (`apps.json`) on GitHub Releases
/// to notify the user of new AimExtender iOS builds and deep-link to SideStore for 1-tap updates.
public final class GitHubUpdateChecker: ObservableObject {
    public static let sourceURLString = "https://github.com/shenzVN/AimExtender-iOS/releases/download/latest/apps.json"

    @Published public private(set) var isChecking: Bool = false
    @Published public private(set) var hasUpdate: Bool = false
    @Published public private(set) var latestVersionLabel: String?
    @Published public private(set) var latestBuildNumber: Int = 0

    private struct SourceManifest: Decodable {
        struct AppEntry: Decodable {
            struct VersionEntry: Decodable {
                let version: String
                let buildVersion: String?
                let downloadURL: String?
            }
            let versions: [VersionEntry]
        }
        let apps: [AppEntry]
    }

    public init() {}

    public var currentBuildNumber: Int {
        Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0
    }

    public var currentVersionLabel: String {
        let ver = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.9.0"
        return "\(ver) (#\(currentBuildNumber))"
    }

    public func checkForUpdates(silent: Bool = false, onMessage: @escaping (String) -> Void) {
        guard !isChecking, let url = URL(string: Self.sourceURLString) else { return }
        isChecking = true

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        req.setValue("AimExtender-iOS", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isChecking = false

                if let error = error {
                    if !silent { onMessage("Lỗi kiểm tra cập nhật: \(error.localizedDescription)") }
                    return
                }
                if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                    if !silent { onMessage("Chưa đọc được nguồn cập nhật (HTTP \(http.statusCode))") }
                    return
                }
                guard let data = data,
                      let manifest = try? JSONDecoder().decode(SourceManifest.self, from: data),
                      let latest = manifest.apps.first?.versions.first else {
                    if !silent { onMessage("Không đọc được dữ liệu apps.json") }
                    return
                }

                let remoteBuild = Int(latest.buildVersion ?? "0") ?? 0
                self.latestBuildNumber = remoteBuild
                self.latestVersionLabel = latest.version

                if remoteBuild > self.currentBuildNumber {
                    self.hasUpdate = true
                    onMessage("Có bản mới v\(latest.version) (build #\(remoteBuild))! Bấm MỞ SIDESTORE để cập nhật.")
                } else {
                    self.hasUpdate = false
                    if !silent {
                        onMessage("Đang dùng bản mới nhất (\(self.currentVersionLabel))")
                    }
                }
            }
        }.resume()
    }

    /// Opens SideStore directly (1-tap update) or copies the source URL if SideStore isn't installed yet.
    public func openSideStoreOrCopySource(onMessage: @escaping (String) -> Void) {
        UIPasteboard.general.string = Self.sourceURLString
        if let sideStoreURL = URL(string: "sidestore://source?url=\(Self.sourceURLString)"),
           UIApplication.shared.canOpenURL(sideStoreURL) {
            UIApplication.shared.open(sideStoreURL)
            onMessage("Đang mở SideStore để cập nhật...")
        } else if let plainSideStore = URL(string: "sidestore://"),
                  UIApplication.shared.canOpenURL(plainSideStore) {
            UIApplication.shared.open(plainSideStore)
            onMessage("Đã copy link nguồn & mở SideStore")
        } else {
            onMessage("Đã copy link nguồn apps.json — dán vào SideStore → Sources!")
        }
    }
}
