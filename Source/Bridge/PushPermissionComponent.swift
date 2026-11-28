import UIKit
import UserNotifications

/// Built-in, opt-in bridge component for push notification permission.
///
/// Register it alongside your app's components:
///
///     Hotwire.registerBridgeComponents([PushPermissionComponent.self])
///
/// Messages from the web (component name `"push-permission"`):
/// - `connect`: replies with the current state. Never shows a prompt.
/// - `request`: shows Apple's permission prompt if the user hasn't been asked
///   yet, then replies with the new state. When permission is granted, it
///   waits briefly for the device token (see `device`) so the reply can carry it.
/// - `openSettings`: opens this app's notification settings, then replies.
///
/// Every reply is `{ "status": "granted" | "not_determined" | "denied" }`,
/// plus `"token"` and `"environment"` once the app has set `device`.
///
/// The component never registers for remote notifications itself. It posts
/// `didChangeStatusNotification` after a prompt; the app registers then, and
/// hands the APNs token back through `device`. Each connected component then
/// replies to its `connect` message again with the token, so the web can send
/// it to the server.
@MainActor
public final class PushPermissionComponent: BridgeComponent {
    override nonisolated public class var name: String { "push-permission" }

    /// Posted after `request` changes the authorization status. `userInfo["status"]`
    /// is the new `PushPermissionStatus`.
    public static let didChangeStatusNotification = Notification.Name("HotwireNative.PushPermission.didChangeStatus")

    static let deviceNotification = Notification.Name("HotwireNative.PushPermission.device")

    /// The system calls this component makes. Tests replace it.
    public static var authorization: PushAuthorizationProviding = SystemPushAuthorization()

    /// How long `request` waits for the device token after a grant before
    /// replying without it.
    public static var tokenTimeout: TimeInterval = 10

    /// The APNs device, set by the app in
    /// `application(_:didRegisterForRemoteNotificationsWithDeviceToken:)`.
    /// Setting it re-sends the state, with the token, to every connected component.
    public static var device: PushDevice? {
        didSet {
            guard device != oldValue else { return }
            NotificationCenter.default.post(name: deviceNotification, object: nil)
        }
    }

    private var deviceObserver: NSObjectProtocol?

    public required init(destination: BridgeDestination, delegate: BridgingDelegate) {
        super.init(destination: destination, delegate: delegate)
        deviceObserver = NotificationCenter.default.addObserver(
            forName: Self.deviceNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.deviceDidChange() }
        }
    }

    deinit {
        if let deviceObserver {
            NotificationCenter.default.removeObserver(deviceObserver)
        }
    }

    override public func onReceive(message: Message) {
        switch message.event {
        case "connect":
            Task { await self.replyWithState(to: "connect") }
        case "request":
            Task { await self.request() }
        case "openSettings":
            Self.authorization.openNotificationSettings()
            Task { await self.replyWithState(to: "openSettings") }
        default:
            break
        }
    }

    // MARK: - Private

    private func request() async {
        let before = PushPermissionStatus(await Self.authorization.authorizationStatus())
        var status = before
        if before == .notDetermined {
            _ = try? await Self.authorization.requestAuthorization()
            status = PushPermissionStatus(await Self.authorization.authorizationStatus())
            NotificationCenter.default.post(
                name: Self.didChangeStatusNotification,
                object: nil,
                userInfo: ["status": status]
            )
        }
        if status == .granted, Self.device == nil {
            await waitForDevice()
        }
        await replyWithState(to: "request", status: status)
    }

    private func waitForDevice() async {
        let deadline = Date().addingTimeInterval(Self.tokenTimeout)
        while Self.device == nil, Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    private func deviceDidChange() {
        // Only pages that asked for the state get it again.
        guard receivedMessage(for: "connect") != nil else { return }
        Task { await self.replyWithState(to: "connect") }
    }

    private func replyWithState(to event: String, status: PushPermissionStatus? = nil) async {
        let resolved: PushPermissionStatus
        if let status {
            resolved = status
        } else {
            resolved = PushPermissionStatus(await Self.authorization.authorizationStatus())
        }
        let device = resolved == .granted ? Self.device : nil
        let state = PushPermissionState(status: resolved, token: device?.token, environment: device?.environment)
        _ = try? await reply(to: event, with: state)
    }
}

/// The permission as the web and the app's cookie see it.
public enum PushPermissionStatus: String, Codable, Sendable {
    case granted
    case notDetermined = "not_determined"
    case denied

    /// Provisional and ephemeral authorization can deliver notifications, so
    /// they count as granted.
    public init(_ status: UNAuthorizationStatus) {
        switch status {
        case .notDetermined: self = .notDetermined
        case .denied: self = .denied
        default: self = .granted
        }
    }
}

/// An APNs device token, as a hex string, and the APNs environment it belongs to.
public struct PushDevice: Equatable, Sendable {
    public let token: String
    /// The server's name for the APNs environment, such as `"sandbox"` or `"production"`.
    public let environment: String

    public init(token: String, environment: String) {
        self.token = token
        self.environment = environment
    }

    /// Hex-encodes the token APNs hands the app.
    public init(deviceToken: Data, environment: String) {
        self.init(token: deviceToken.map { String(format: "%02x", $0) }.joined(), environment: environment)
    }
}

struct PushPermissionState: Encodable {
    let status: PushPermissionStatus
    let token: String?
    let environment: String?
}

/// The system notification calls `PushPermissionComponent` makes.
@MainActor
public protocol PushAuthorizationProviding {
    func authorizationStatus() async -> UNAuthorizationStatus
    /// Shows Apple's prompt. Only called while the status is `.notDetermined`.
    func requestAuthorization() async throws -> Bool
    func openNotificationSettings()
}

/// `UNUserNotificationCenter` and the Settings app.
public struct SystemPushAuthorization: PushAuthorizationProviding {
    public init() {}

    public func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    public func requestAuthorization() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
    }

    public func openNotificationSettings() {
        let urlString: String
        if #available(iOS 16.0, *) {
            urlString = UIApplication.openNotificationSettingsURLString
        } else {
            urlString = UIApplication.openSettingsURLString
        }
        guard let url = URL(string: urlString) else { return }
        UIApplication.shared.open(url)
    }
}
