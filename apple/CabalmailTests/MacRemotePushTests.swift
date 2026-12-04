import CabalmailKit
import UserNotifications
import XCTest
@testable import CabalmailUI

/// What the running Mac app does with a remote notification. macOS hands it
/// every push, alert or silent; the system shows an alert push itself, after
/// the Notification Service Extension has enriched it, so the app answers
/// only the silent ones. Answering both showed two banners for one message.
@MainActor
final class MacRemotePushTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suiteName = "mac-remote-push-\(UUID().uuidString)"
    private var posted: [String] = []

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suiteName)
        posted = []
    }

    override func tearDown() async throws {
        defaults?.removePersistentDomain(forName: suiteName)
        defaults = nil
    }

    /// A registrar with no session, so a silent push's enrichment fails and
    /// the generic notification is what it posts.
    private func makeRegistrar() -> PushRegistrar {
        PushRegistrar(
            notificationCenter: PushNotificationCenter(
                requestAuthorization: { _ in false },
                add: { [weak self] request in self?.posted.append(request.content.title) },
                removeAllDeliveredNotifications: {}
            ),
            defaults: defaults,
            enrichmentStore: PushEnrichmentStore(secureStore: nil, defaults: defaults)
        )
    }

    private let ref: [String: Any] = ["folder": "INBOX", "uid": 7, "msg_id": "<m1@example.com>"]

    func testASilentPushIsAnsweredWithANotification() async {
        await makeRegistrar().handleRemoteNotification(["aps": ["content-available": 1], "msgRef": ref])
        XCTAssertEqual(posted, ["New mail"])
    }

    func testAnAlertPushIsLeftToTheSystem() async {
        await makeRegistrar().handleRemoteNotification([
            "aps": ["alert": "New mail", "mutable-content": 1, "category": "MAIL_MESSAGE"],
            "msgRef": ref,
        ])
        XCTAssertEqual(posted, [])
    }

    func testASilentPushWithoutAMessageIsIgnored() async {
        await makeRegistrar().handleRemoteNotification(["aps": ["content-available": 1]])
        XCTAssertEqual(posted, [])
    }
}
