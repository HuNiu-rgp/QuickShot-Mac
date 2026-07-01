import AppKit

final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var bounds = super.constrainBoundsRect(proposedBounds)
        guard let documentView else { return bounds }

        let documentFrame = documentView.frame
        if documentFrame.width < self.bounds.width {
            bounds.origin.x = floor((documentFrame.width - self.bounds.width) / 2)
        }
        if documentFrame.height < self.bounds.height {
            bounds.origin.y = floor((documentFrame.height - self.bounds.height) / 2)
        }
        return bounds
    }

    override func layout() {
        super.layout()
        scroll(to: constrainBoundsRect(bounds).origin)
    }
}
