@testable import HotwireNative
import UserNotifications
import XCTest

/// The reply shape the web's push-permission controller relies on, and that
/// only `request` ever asks the system to prompt.
@MainActor
final class PushPermissionComponentTests: XCTestCase {
    private var delegate: BridgeDelegateSpy!
    private var component: PushPermissionComponent!
    private var authorization: FakePushAuthorization!
    private var savedAuthorization: PushAuthorizationProviding!
    private var savedTimeout: TimeInterval = 0

    override func setUp() async throws {
        savedAuthorization = PushPermissionComponent.authorization
        savedTimeout = PushPermissionComponent.tokenTimeout
        authorization = FakePushAuthorization()
        PushPermissionComponent.authorization = authorization
        PushPermissionComponent.device = nil
        delegate = BridgeDelegateSpy()
        component = PushPermissionComponent(destination: AppBridgeDestination(), delegate: delegate)
    }

    override func tearDown() async throws {
        PushPermissionComponent.authorization = savedAuthorization
        PushPermissionComponent.tokenTimeout = savedTimeout
        PushPermissionComponent.device = nil
        component = nil
    }

    func test_name() {
        XCTAssertEqual(PushPermissionComponent.name, "push-permission")
    }

    // MARK: - connect

    func test_connect_repliesWithEachStatus_andNeverPrompts() async throws {
        let cases: [(UNAuthorizationStatus, String)] = [
            (.notDetermined, "not_determined"),
            (.denied, "denied"),
            (.authorized, "granted"),
            (.provisional, "granted"),
            (.ephemeral, "granted")
        ]
        for (system, expected) in cases {
            authorization.status = system
            let reply = try await send("connect")
            XCTAssertEqual(reply, ["status": expected], "for \(system.rawValue)")
        }
        XCTAssertEqual(authorization.requestCount, 0)
    }

    func test_connect_whenGrantedWithADevice_includesTokenAndEnvironment() async throws {
        authorization.status = .authorized
        PushPermissionComponent.device = PushDevice(token: "abc123", environment: "sandbox")

        let reply = try await send("connect")

        XCTAssertEqual(reply, ["status": "granted", "token": "abc123", "environment": "sandbox"])
    }

    func test_connect_whenDeniedWithAStaleDevice_omitsTheToken() async throws {
        authorization.status = .denied
        PushPermissionComponent.device = PushDevice(token: "abc123", environment: "sandbox")

        let reply = try await send("connect")

        XCTAssertEqual(reply, ["status": "denied"])
    }

    func test_settingTheDevice_repliesToConnectAgainWithTheToken() async throws {
        authorization.status = .authorized
        _ = try await send("connect")
        delegate.replyWithMessageArg = nil

        PushPermissionComponent.device = PushDevice(token: "feed", environment: "production")

        let reply = try await waitForReply()
        XCTAssertEqual(delegate.replyWithMessageArg?.event, "connect")
        XCTAssertEqual(reply, ["status": "granted", "token": "feed", "environment": "production"])
    }

    func test_settingTheDevice_beforeConnect_sendsNothing() async throws {
        PushPermissionComponent.device = PushDevice(token: "feed", environment: "production")
        try await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertFalse(delegate.replyWithMessageWasCalled)
    }

    // MARK: - request

    func test_request_whenNotDetermined_promptsOnce_postsTheChange_andRepliesWithTheToken() async throws {
        authorization.status = .notDetermined
        authorization.statusAfterRequest = .authorized
        let changed = expectation(forNotification: PushPermissionComponent.didChangeStatusNotification, object: nil) { note in
            // The app registers for remote notifications here; APNs then hands it a token.
            // The notification is posted on the main thread.
            MainActor.assumeIsolated {
                PushPermissionComponent.device = PushDevice(token: "0a0b", environment: "production")
            }
            return note.userInfo?["status"] as? PushPermissionStatus == .granted
        }

        let reply = try await send("request")

        await fulfillment(of: [changed], timeout: 1)
        XCTAssertEqual(authorization.requestCount, 1)
        XCTAssertEqual(reply, ["status": "granted", "token": "0a0b", "environment": "production"])
    }

    func test_request_whenTheUserDeclinesThePrompt_repliesDenied() async throws {
        authorization.status = .notDetermined
        authorization.statusAfterRequest = .denied

        let reply = try await send("request")

        XCTAssertEqual(authorization.requestCount, 1)
        XCTAssertEqual(reply, ["status": "denied"])
    }

    func test_request_whenAlreadyDecided_neverPromptsAgain() async throws {
        for (system, expected) in [(UNAuthorizationStatus.denied, "denied"), (.authorized, "granted")] {
            authorization.status = system
            PushPermissionComponent.device = system == .authorized ? PushDevice(token: "aa", environment: "sandbox") : nil
            let reply = try await send("request")
            XCTAssertEqual(reply?["status"], expected)
        }
        XCTAssertEqual(authorization.requestCount, 0)
    }

    func test_request_grantedButNoTokenInTime_repliesWithoutIt() async throws {
        PushPermissionComponent.tokenTimeout = 0.1
        authorization.status = .notDetermined
        authorization.statusAfterRequest = .authorized

        let reply = try await send("request")

        XCTAssertEqual(reply, ["status": "granted"])
    }

    // MARK: - openSettings

    func test_openSettings_opensSettings_neverPrompts_andReplies() async throws {
        authorization.status = .denied

        let reply = try await send("openSettings")

        XCTAssertEqual(authorization.openSettingsCount, 1)
        XCTAssertEqual(authorization.requestCount, 0)
        XCTAssertEqual(delegate.replyWithMessageArg?.event, "openSettings")
        XCTAssertEqual(reply, ["status": "denied"])
    }

    func test_pushDevice_hexEncodesTheAPNsToken() {
        let device = PushDevice(deviceToken: Data([0x00, 0x0f, 0xa0, 0xff]), environment: "sandbox")
        XCTAssertEqual(device.token, "000fa0ff")
    }

    // MARK: - Helpers

    private func send(_ event: String) async throws -> [String: String]? {
        delegate.replyWithMessageWasCalled = false
        delegate.replyWithMessageArg = nil
        component.didReceive(message: Message(
            id: UUID().uuidString,
            component: PushPermissionComponent.name,
            event: event,
            metadata: .init(url: "https://example.com/account"),
            jsonData: "{}"
        ))
        return try await waitForReply()
    }

    private func waitForReply(timeout: TimeInterval = 2) async throws -> [String: String]? {
        let deadline = Date().addingTimeInterval(timeout)
        while delegate.replyWithMessageArg == nil, Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        guard let data = delegate.replyWithMessageArg?.jsonData.data(using: .utf8) else { return nil }
        return try JSONSerialization.jsonObject(with: data) as? [String: String]
    }
}

@MainActor
private final class FakePushAuthorization: PushAuthorizationProviding {
    var status: UNAuthorizationStatus = .notDetermined
    var statusAfterRequest: UNAuthorizationStatus?
    private(set) var requestCount = 0
    private(set) var openSettingsCount = 0

    func authorizationStatus() async -> UNAuthorizationStatus { status }

    func requestAuthorization() async throws -> Bool {
        requestCount += 1
        if let statusAfterRequest { status = statusAfterRequest }
        return status == .authorized
    }

    func openNotificationSettings() {
        openSettingsCount += 1
    }
}
