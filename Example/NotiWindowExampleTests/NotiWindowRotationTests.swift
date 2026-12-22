@testable import NotiWindow
import SwiftUI
import Testing
import UIKit

/// Rotation, driven through the scene rather than by setting the window's frame.
///
/// These use the window the example app itself installs with `.notiWindow(_:)`, because
/// what is under test is the order the modifier and UIKit act in when the scene turns.
/// A host built by hand has no modifier observing the scene, so it cannot show it.
///
/// Every suite in this target measures the same scene, so none may run while these turn it.
/// The scheme holds that, by running the target's tests one at a time (`parallelizable`).
@Suite("NotiWindow rotation", .serialized)
@MainActor
struct NotiWindowRotationTests {
    /// The root view's insets are what a toast is laid out inside, so insets left over
    /// from landscape make a portrait toast narrower than the screen even though the
    /// window around it is the right size.
    ///
    /// Several round trips, because the first one can come out right by luck of timing.
    @Test("The root view's safe area follows the window's through rotations")
    func rootSafeAreaFollowsRotation() async throws {
        let scene = try activeScene()
        let window = try installedWindow(in: scene)
        let root = try #require(window.rootViewController?.view)

        for _ in 0 ..< 3 {
            for orientation in [UIInterfaceOrientationMask.landscapeRight, .portrait] {
                try await rotate(scene, to: orientation)

                #expect(window.frame == scene.coordinateSpace.bounds)
                #expect(root.safeAreaInsets == window.safeAreaInsets)
            }
        }
    }

    /// The same thing as a user meets it. Measured against the screen rather than against a
    /// toast raised earlier, which would be just as narrow if the window were already stale.
    @Test("A toast raised after rotating back fills the portrait width")
    func toastFillsTheWidthAfterRotatingBack() async throws {
        let scene = try activeScene()
        let window = try installedWindow(in: scene)

        for _ in 0 ..< 2 {
            try await rotate(scene, to: .landscapeRight)
            _ = try await toastRect(in: window)
            try await rotate(scene, to: .portrait)
        }
        let rect = try await toastRect(in: window)

        // The 16pt gutters `NotiSlotView` puts either side of every toast.
        #expect(abs(rect.minX - 16) < 1)
        #expect(abs(rect.maxX - (scene.coordinateSpace.bounds.width - 16)) < 1)
    }

    private func activeScene() throws -> UIWindowScene {
        try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    }

    /// The window the example app's `.notiWindow(_:)` installed. The only one whose root
    /// is on screen between tests; hosts other suites build are torn down with them.
    private func installedWindow(in scene: UIWindowScene) throws -> PassthroughWindow {
        try #require(scene.windows.compactMap { $0 as? PassthroughWindow }.first { !$0.isHidden })
    }

    /// Turns the scene and waits out the rotation, failing if it never happens: a scene
    /// that did not turn would leave every expectation true.
    ///
    /// The wait is long because a CI machine can take many seconds over its first
    /// rotation; it ends as soon as the scene has turned.
    private func rotate(_ scene: UIWindowScene, to orientation: UIInterfaceOrientationMask) async throws {
        let wantsLandscape = orientation != .portrait
        func hasTurned() -> Bool {
            let bounds = scene.coordinateSpace.bounds
            return (bounds.width > bounds.height) == wantsLandscape
        }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientation)) { error in
            Issue.record(error, "UIKit refused the rotation")
        }

        let deadline = ContinuousClock.now + .seconds(30)
        while !hasTurned(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(hasTurned())

        let window = try installedWindow(in: scene)
        _ = try await settled {
            [window.safeAreaInsets, window.rootViewController?.view.safeAreaInsets]
        }
    }

    /// Where a full-width toast comes to rest, clearing it again before returning.
    private func toastRect(in window: PassthroughWindow) async throws -> CGRect {
        let center = try #require(window.notiCenter)
        let token = center.present(.bottom, duration: .indefinite) { NotiToast("toast") }
        defer { center.dismiss(token) }
        return try #require(try await settled { window.frameStore.liveFrames(for: [token]).first })
    }

    /// What `value` reads once it has stopped changing: a non-nil reading that holds for
    /// half a second, or whatever it reads after 20 seconds.
    private func settled<Value: Equatable>(_ value: () -> Value?) async throws -> Value? {
        let deadline = ContinuousClock.now + .seconds(20)
        var last = value()
        var steadyReadings = 0
        while steadyReadings < 10, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
            let next = value()
            steadyReadings = next != nil && next == last ? steadyReadings + 1 : 0
            last = next
        }
        return last
    }
}
