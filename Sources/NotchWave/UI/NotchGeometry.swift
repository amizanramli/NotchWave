import AppKit
import Foundation

/// Pure geometry description of either a hardware MacBook notch or a notchless top floating pill.
public struct NotchMetrics: Equatable, Sendable {
    /// Full display frame in AppKit global screen coordinates.
    public let screenFrame: CGRect
    /// True if this screen has a physical camera housing notch.
    public let hasPhysicalNotch: Bool
    /// Width of the physical notch cutout (0 on notchless displays).
    public let notchWidth: CGFloat
    /// Height of the notch / menu bar strip housing the compact island.
    public let notchHeight: CGFloat
    /// Top offset from `screenFrame.maxY` (0 when flush to hardware notch).
    public let topInset: CGFloat

    public init(
        screenFrame: CGRect,
        hasPhysicalNotch: Bool,
        notchWidth: CGFloat,
        notchHeight: CGFloat,
        topInset: CGFloat
    ) {
        self.screenFrame = screenFrame
        self.hasPhysicalNotch = hasPhysicalNotch
        self.notchWidth = notchWidth
        self.notchHeight = notchHeight
        self.topInset = topInset
    }

    /// Computes centered panel frame for a given total width & height anchored to the notch.
    public func centeredPanelFrame(width: CGFloat, height: CGFloat) -> CGRect {
        let x = screenFrame.midX - (width / 2.0)
        let y = screenFrame.maxY - topInset - height
        return CGRect(x: round(x), y: round(y), width: round(width), height: round(height))
    }

    /// Picks the best screen to host the Dynamic Island:
    /// prefers a built-in display with a physical notch, otherwise `NSScreen.main` or first screen.
    @MainActor
    public static func detectPreferredScreen() -> NotchMetrics? {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return nil }

        let target = screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main ?? screens[0]
        return fromScreen(target)
    }

    @MainActor
    public static func fromScreen(_ screen: NSScreen) -> NotchMetrics {
        let frame = screen.frame
        let safeTop = screen.safeAreaInsets.top

        if safeTop > 0,
           let leftArea = screen.auxiliaryTopLeftArea,
           let rightArea = screen.auxiliaryTopRightArea {
            let computedNotchWidth = max(140, frame.width - leftArea.width - rightArea.width)
            return NotchMetrics(
                screenFrame: frame,
                hasPhysicalNotch: true,
                notchWidth: computedNotchWidth,
                notchHeight: safeTop,
                topInset: 0
            )
        }

        // Graceful fallback for notchless external displays: slim pill just below the menu bar edge.
        let fallbackHeight: CGFloat = 30
        return NotchMetrics(
            screenFrame: frame,
            hasPhysicalNotch: false,
            notchWidth: 0,
            notchHeight: fallbackHeight,
            topInset: 6
        )
    }
}
