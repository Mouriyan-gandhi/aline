import SwiftUI

#if DEBUG
import UIKit

/// Temporary, passive input diagnostics. This recognizer always fails immediately,
/// never recognizes an action, and never cancels or delays the app's touches.
private final class AlinePassiveTouchObserver: UIGestureRecognizer {
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches {
            let point = touch.location(in: view)
            let receiver = touch.view.map { String(reflecting: type(of: $0)) } ?? "nil"
            NSLog("[AlineTap] TOUCH began x=%.1f y=%.1f receiver=%@", point.x, point.y, receiver)
            var ancestor = touch.view
            var depth = 0
            while let current = ancestor, depth < 16 {
                let typeName = String(reflecting: type(of: current))
                NSLog("[AlineTap] layer=%d type=%@ interaction=%@ hidden=%@ alpha=%.3f", depth, typeName,
                      current.isUserInteractionEnabled ? "on" : "off",
                      current.isHidden ? "yes" : "no", current.alpha)
                ancestor = current.superview
                depth += 1
            }
        }
        state = .failed
    }
}

private final class AlineTapProbeView: UIView {
    private weak var observedWindow: UIWindow?
    private var observer: AlinePassiveTouchObserver?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard observedWindow !== window else { return }
        removeObserver()
        guard let window else { return }
        let recognizer = AlinePassiveTouchObserver(target: nil, action: nil)
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesBegan = false
        recognizer.delaysTouchesEnded = false
        window.addGestureRecognizer(recognizer)
        observedWindow = window
        observer = recognizer
        NSLog("[AlineTap] INSTALLED passive observer; windowInteraction=%@", window.isUserInteractionEnabled ? "on" : "off")
    }

    func removeObserver() {
        if let observer { observer.view?.removeGestureRecognizer(observer) }
        observer = nil
        observedWindow = nil
    }
}

private struct AlineTapInputProbe: UIViewRepresentable {
    func makeUIView(context: Context) -> AlineTapProbeView {
        let view = AlineTapProbeView(frame: .zero)
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ uiView: AlineTapProbeView, context: Context) {}

    static func dismantleUIView(_ uiView: AlineTapProbeView, coordinator: ()) {
        uiView.removeObserver()
    }
}
#endif

extension View {
    @ViewBuilder
    func alineTapInputDiagnostics() -> some View {
        #if DEBUG
        background {
            AlineTapInputProbe()
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        }
        #else
        self
        #endif
    }
}
