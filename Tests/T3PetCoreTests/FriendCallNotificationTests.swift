import Foundation
import Testing
@testable import T3Pet

struct FriendCallNotificationTests {
    @Test func acceptsOnlyTheNamedNotificationAndSupportedScenes() throws {
        let name = FriendCallNotification.name
        let random = try #require(FriendCallNotification.Request(Notification(name: name)))
        #expect(random.scene == nil)
        let scene = try #require(FriendCallNotification.Request(Notification(name: name, object: " High-Five ")))
        #expect(scene.scene == .highFive)
        #expect(FriendCallNotification.Request(Notification(name: .init("unrelated"))) == nil)
        #expect(FriendCallNotification.Request(Notification(name: name, object: 17)) == nil)
        #expect(FriendCallNotification.Request(Notification(name: name, object: "unrecognized")) == nil)
        #expect(FriendCallNotification.Request(Notification(name: name, object: String(repeating: " ", count: 33))) == nil)
        #expect(FriendCallNotification.Request(Notification(name: name, userInfo: ["ignored": true])) == nil)
    }

    @Test func rejectsRepeatedCallsAndCallsDuringAVisit() {
        var calls = FriendCallNotification()
        let first = calls.accept(at: 100, visitActive: false)
        let repeated = calls.accept(at: 101, visitActive: false)
        let whileVisiting = calls.accept(at: 102, visitActive: true)
        let afterVisit = calls.accept(at: 102, visitActive: false)
        #expect(first && !repeated && !whileVisiting && afterVisit)
    }
}
