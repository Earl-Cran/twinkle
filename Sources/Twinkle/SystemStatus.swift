import AppKit
import Combine

/// Live system state the settings window shows (the login item).
/// Polled every couple of seconds because macOS doesn't announce changes to it.
@MainActor
final class SystemStatus: NSObject, ObservableObject {
    static let shared = SystemStatus()

    @Published private(set) var launchAtLogin: Bool
    private var timer: Timer?

    private override init() {
        launchAtLogin = LaunchAtLogin.isEnabled
        super.init()
        timer = Timer.scheduledTimer(timeInterval: 2, target: self, selector: #selector(refresh),
                                     userInfo: nil, repeats: true)
        timer?.tolerance = 0.5
    }

    @objc func refresh() {
        let login = LaunchAtLogin.isEnabled
        if login != launchAtLogin { launchAtLogin = login }
    }

    func setLaunchAtLogin(_ on: Bool) {
        LaunchAtLogin.set(on)
        refresh()
    }
}
