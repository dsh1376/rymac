import AppKit
import SwiftUI

/// Mouse and trackpad input for the chart, which SwiftUI gestures do not
/// cover on macOS 14: scroll wheel, pinch, hover, shift-drag.
struct ChartInteraction: NSViewRepresentable {
    enum Drag { case began, changed, ended }

    var onScroll: (_ dx: CGFloat, _ dy: CGFloat, _ precise: Bool, _ zoomModifier: Bool, _ at: CGPoint) -> Void
    var onMagnify: (_ factor: CGFloat, _ at: CGPoint) -> Void
    var onPan: (_ phase: Drag, _ dx: CGFloat) -> Void
    var onSelect: (_ phase: Drag, _ at: CGPoint) -> Void
    var onHover: (_ at: CGPoint?) -> Void
    var onDoubleClick: () -> Void
    var onClick: () -> Void

    func makeNSView(context: Context) -> EventView {
        let v = EventView()
        v.handlers = self
        return v
    }

    func updateNSView(_ v: EventView, context: Context) { v.handlers = self }

    final class EventView: NSView {
        var handlers: ChartInteraction?
        private var dragStart: CGPoint?
        private var lastDrag: CGPoint?
        private var selecting = false
        private var moved = false
        private var tracking: NSTrackingArea?

        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            tracking = area
        }

        private func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }

        override func scrollWheel(with e: NSEvent) {
            let zoom = e.modifierFlags.contains(.command) || e.modifierFlags.contains(.option)
            handlers?.onScroll(e.scrollingDeltaX, e.scrollingDeltaY, e.hasPreciseScrollingDeltas, zoom, point(e))
        }

        override func magnify(with e: NSEvent) {
            handlers?.onMagnify(1 + e.magnification, point(e))
        }

        override func mouseDown(with e: NSEvent) {
            window?.makeFirstResponder(self)
            if e.clickCount == 2 { handlers?.onDoubleClick(); return }
            dragStart = point(e)
            lastDrag = dragStart
            moved = false
            selecting = e.modifierFlags.contains(.shift)
            if selecting { handlers?.onSelect(.began, dragStart!) } else { handlers?.onPan(.began, 0) }
        }

        override func mouseDragged(with e: NSEvent) {
            let p = point(e)
            moved = true
            if selecting {
                handlers?.onSelect(.changed, p)
            } else if let last = lastDrag {
                handlers?.onPan(.changed, last.x - p.x)
            }
            lastDrag = p
            handlers?.onHover(p)
        }

        override func mouseUp(with e: NSEvent) {
            if selecting { handlers?.onSelect(.ended, point(e)) } else { handlers?.onPan(.ended, 0) }
            if !moved && e.clickCount == 1 { handlers?.onClick() }
            dragStart = nil
            lastDrag = nil
        }

        override func mouseMoved(with e: NSEvent) { handlers?.onHover(point(e)) }
        override func mouseExited(with e: NSEvent) { handlers?.onHover(nil) }
    }
}
