import SwiftUI
import UIKit

/// Стежить за справжнім UIScrollView сторінки: наскільки її потягнули вниз понад верх і коли палець відпустили.
/// Надійніше за PreferenceKey, який під час «пружинення» на деяких iOS не оновлюється.
struct PullObserver: UIViewRepresentable {
    let onPull: (CGFloat) -> Void
    let onRelease: (CGFloat) -> Void

    func makeCoordinator() -> Coord { Coord() }

    func makeUIView(context: Context) -> UIView {
        let v = UIView(frame: .zero)
        v.isUserInteractionEnabled = false
        let c = context.coordinator
        for t in [0.0, 0.3, 1.0] { DispatchQueue.main.asyncAfter(deadline: .now() + t) { c.attach(from: v) } }
        return v
    }

    func updateUIView(_ v: UIView, context: Context) {
        context.coordinator.onPull = onPull
        context.coordinator.onRelease = onRelease
        if context.coordinator.sv == nil { DispatchQueue.main.async { context.coordinator.attach(from: v) } }
    }

    final class Coord: NSObject {
        weak var sv: UIScrollView?
        var onPull: (CGFloat) -> Void = { _ in }
        var onRelease: (CGFloat) -> Void = { _ in }
        private var obs: NSKeyValueObservation?

        func attach(from v: UIView) {
            guard sv == nil else { return }
            var p = v.superview
            while let x = p, !(x is UIScrollView) { p = x.superview }
            guard let s = p as? UIScrollView else { return }
            sv = s
            s.alwaysBounceVertical = true
            obs = s.observe(\.contentOffset, options: [.new]) { [weak self] s, _ in
                guard let self else { return }
                let pull = max(0, -(s.contentOffset.y + s.adjustedContentInset.top))
                self.onPull(pull)
            }
            s.panGestureRecognizer.addTarget(self, action: #selector(pan(_:)))
        }

        @objc private func pan(_ g: UIPanGestureRecognizer) {
            guard let s = sv, g.state == .ended || g.state == .cancelled else { return }
            onRelease(max(0, -(s.contentOffset.y + s.adjustedContentInset.top)))
        }

        deinit { obs?.invalidate() }
    }
}
