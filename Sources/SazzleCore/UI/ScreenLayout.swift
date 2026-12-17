import AppKit
import Foundation

public enum PanelPlacementSide: Equatable {
    case leading   // Side panel sits on the LEFT of the orb (used when orb is on right half of display)
    case trailing  // Side panel sits on the RIGHT of the orb (used when orb is on left half of display)
}

/// Computes strictly display-bounded frames for the orb, side panels (Workshop / Editor / Pages / AI Summary), and toasts.
public enum ScreenLayout {
    public static func editorFrame(in visibleFrame: NSRect) -> NSRect {
        visibleFrame.insetBy(dx: visibleFrame.width * 0.1, dy: visibleFrame.height * 0.1)
    }

    public static func safeBounds(for visibleFrame: NSRect, edgePadding: CGFloat = 16) -> NSRect {
        let padX = min(edgePadding, max(0, (visibleFrame.width - 100) / 2))
        let padY = min(edgePadding, max(0, (visibleFrame.height - 100) / 2))
        return visibleFrame.insetBy(dx: padX, dy: padY)
    }

    public static func clampOrigin(_ proposed: NSPoint, size: NSSize, visibleFrame: NSRect, edgePadding: CGFloat = 16) -> NSPoint {
        let safe = safeBounds(for: visibleFrame, edgePadding: edgePadding)
        let maxX = max(safe.minX, safe.maxX - size.width)
        let maxY = max(safe.minY, safe.maxY - size.height)
        return NSPoint(
            x: min(max(proposed.x, safe.minX), maxX),
            y: min(max(proposed.y, safe.minY), maxY)
        )
    }

    /// Keep the drag outside the panel, choosing the shorter inward approach near edges.
    public static func clampedOrbOrigin(
        around point: NSPoint,
        orbSize: NSSize,
        offsetAside: Bool,
        visibleFrame: NSRect,
        edgePadding: CGFloat = 16
    ) -> NSPoint {
        func origin(dx: CGFloat, dy: CGFloat) -> NSPoint {
            let proposed = NSPoint(x: point.x + dx - orbSize.width / 2, y: point.y + dy - orbSize.height / 2)
            return clampOrigin(proposed, size: orbSize, visibleFrame: visibleFrame, edgePadding: edgePadding)
        }
        guard offsetAside else { return origin(dx: 0, dy: 0) }

        let gap: CGFloat = 25
        let dx = (orbSize.width / 2 + gap) * (point.x > visibleFrame.midX ? -1 : 1)
        let dy = (orbSize.height / 2 + gap) * (point.y > visibleFrame.midY ? -1 : 1)
        let horizontal = NSRect(origin: origin(dx: dx, dy: 0), size: orbSize)
        let vertical = NSRect(origin: origin(dx: 0, dy: dy), size: orbSize)
        let xClear = abs(horizontal.midX - point.x) >= abs(dx) - 0.5
        let yClear = abs(vertical.midY - point.y) >= abs(dy) - 0.5
        let verticalTravel = hypot(vertical.midX - point.x, vertical.midY - point.y)
        let horizontalTravel = hypot(horizontal.midX - point.x, horizontal.midY - point.y)
        if yClear && (!xClear || verticalTravel + 0.5 < horizontalTravel) {
            return vertical.origin
        }
        return horizontal.origin
    }

    /// Computes side-panel placement side (opening inward away from nearest display edge) and bounds strictly clamped inside visibleFrame.
    public static func sidePanelFrameAndSide(
        orbFrame: NSRect,
        desiredSize: NSSize,
        visibleFrame: NSRect,
        edgePadding: CGFloat = 16
    ) -> (frame: NSRect, side: PanelPlacementSide) {
        let safe = safeBounds(for: visibleFrame, edgePadding: edgePadding)
        let w = min(desiredSize.width, max(320, safe.width))
        let h = min(desiredSize.height, max(320, safe.height))

        let side: PanelPlacementSide = orbFrame.midX > visibleFrame.midX ? .leading : .trailing
        var x: CGFloat
        if side == .leading {
            // Keep orb pinned on the right, expand panel leftwards inward
            x = min(orbFrame.maxX, safe.maxX) - w
        } else {
            // Keep orb pinned on the left, expand panel rightwards inward
            x = max(orbFrame.minX, safe.minX)
        }
        x = min(max(x, safe.minX), max(safe.minX, safe.maxX - w))

        var y = orbFrame.maxY - h
        y = min(max(y, safe.minY), max(safe.minY, safe.maxY - h))

        return (NSRect(x: x, y: y, width: w, height: h), side)
    }

    /// Computes compact 320x320 orb frame when closing an expanded side panel, keeping the orb at the edge it occupied.
    public static func orbReturnFrame(
        panelFrame: NSRect,
        side: PanelPlacementSide,
        orbSize: NSSize = NSSize(width: 320, height: 320),
        visibleFrame: NSRect,
        edgePadding: CGFloat = 16
    ) -> NSRect {
        let safe = safeBounds(for: visibleFrame, edgePadding: edgePadding)
        var x = side == .leading ? (panelFrame.maxX - orbSize.width) : panelFrame.minX
        var y = panelFrame.maxY - orbSize.height
        x = min(max(x, safe.minX), max(safe.minX, safe.maxX - orbSize.width))
        y = min(max(y, safe.minY), max(safe.minY, safe.maxY - orbSize.height))
        return NSRect(x: x, y: y, width: orbSize.width, height: orbSize.height)
    }

    /// Places a floating toast cleanly beside the orb (flipping inward when near right edge) and clamps inside all 4 screen edges.
    public static func clampedToastOrigin(
        orbFrame: NSRect?,
        toastSize: NSSize,
        visibleFrame: NSRect,
        edgePadding: CGFloat = 16
    ) -> NSPoint {
        let safe = safeBounds(for: visibleFrame, edgePadding: edgePadding)
        var x: CGFloat
        var y: CGFloat
        if let orb = orbFrame {
            let rightX = orb.maxX + 8
            if rightX + toastSize.width <= safe.maxX {
                x = rightX
            } else {
                x = orb.minX - toastSize.width - 8
            }
            y = orb.maxY - toastSize.height - 16
        } else {
            x = safe.maxX - toastSize.width
            y = safe.maxY - toastSize.height
        }
        x = min(max(x, safe.minX), max(safe.minX, safe.maxX - toastSize.width))
        y = min(max(y, safe.minY), max(safe.minY, safe.maxY - toastSize.height))
        return NSPoint(x: x, y: y)
    }

    /// Anchors a menu bar popover directly below the status item icon while staying strictly inside display bounds.
    public static func clampedPopoverFrame(
        anchorRect: NSRect,
        size: NSSize,
        visibleFrame: NSRect,
        edgePadding: CGFloat = 12
    ) -> NSRect {
        let safe = safeBounds(for: visibleFrame, edgePadding: edgePadding)
        let w = min(size.width, safe.width)
        let h = min(size.height, safe.height)
        var x = anchorRect.midX - w / 2
        x = min(max(x, safe.minX), max(safe.minX, safe.maxX - w))
        let y = min(max(anchorRect.minY - h - 6, safe.minY), max(safe.minY, safe.maxY - h))
        return NSRect(x: x, y: y, width: w, height: h)
    }

    /// Expands the orb window centered around its current midpoint for modal sheets while staying strictly inside screen bounds.
    public static func clampedPromptOrbFrame(
        currentFrame: NSRect,
        promptSize: NSSize,
        visibleFrame: NSRect,
        edgePadding: CGFloat = 16
    ) -> NSRect {
        let safe = safeBounds(for: visibleFrame, edgePadding: edgePadding)
        let w = min(promptSize.width, max(320, safe.width))
        let h = min(promptSize.height, max(320, safe.height))
        let proposed = NSPoint(x: currentFrame.midX - w / 2, y: currentFrame.midY - h / 2)
        let origin = clampOrigin(proposed, size: NSSize(width: w, height: h), visibleFrame: visibleFrame, edgePadding: edgePadding)
        return NSRect(origin: origin, size: NSSize(width: w, height: h))
    }
}
