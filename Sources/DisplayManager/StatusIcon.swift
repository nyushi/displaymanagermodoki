import AppKit
import SwiftUI

/// A native SwiftUI menu-bar label. Let macOS choose the foreground and layout.
struct DisplayStatusIcon: View {
    static let symbol = "display.2"
    static let accessibilityLabel = "DisplayManagerModoki"

    var body: some View {
        Label(Self.accessibilityLabel, systemImage: Self.symbol)
            .labelStyle(.iconOnly)
            .symbolRenderingMode(.monochrome)
            .font(.system(size: 15, weight: .medium))
            .accessibilityLabel(Self.accessibilityLabel)
    }
}
