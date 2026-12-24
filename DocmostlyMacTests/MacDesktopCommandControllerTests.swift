import Foundation
import Testing
@testable import DocmostlyMac

@MainActor
struct MacDesktopCommandControllerTests {
    @Test func onlyTheAddressedWindowClaimsASpaceSettingsRequest() {
        let controller = MacDesktopCommandController()
        let front = UUID()
        let other = UUID()

        controller.requestSpaceSettingsPresentation(in: front)

        #expect(controller.claimSpaceSettingsRequest(for: other) == false)
        #expect(controller.claimSpaceSettingsRequest(for: front))
        #expect(controller.claimSpaceSettingsRequest(for: front) == false)
    }

    @Test func requestWithoutAnOpenWindowIsClaimedOnceByTheNextOne() {
        let controller = MacDesktopCommandController()

        controller.requestSpaceSettingsPresentation(in: nil)

        #expect(controller.claimSpaceSettingsRequest(for: UUID()))
        #expect(controller.claimSpaceSettingsRequest(for: UUID()) == false)
    }

    @Test func eachRequestCanBeClaimedAgain() {
        let controller = MacDesktopCommandController()
        let window = UUID()
        #expect(controller.claimSpaceSettingsRequest(for: window) == false)

        for _ in 0..<2 {
            controller.requestSpaceSettingsPresentation(in: window)
            #expect(controller.claimSpaceSettingsRequest(for: window))
        }
    }
}
