import SwiftUI

extension View {
    /// Shared sidebar row frame (`SidebarRowMetrics`). Apply to the row's content, before its background.
    func sidebarRowLayout() -> some View {
        padding(.horizontal, SidebarRowMetrics.horizontalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: SidebarRowMetrics.height)
    }
}
