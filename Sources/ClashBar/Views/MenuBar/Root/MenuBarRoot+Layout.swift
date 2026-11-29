import SwiftUI

extension MenuBarRootView {
    private var hasMeasuredFixedSections: Bool {
        topHeaderHeight > 0 && modeAndTabSectionHeight > 0 && footerBarHeight > 0
    }

    struct TabContentMeasurement: Equatable, Sendable {
        let tab: RootTab
        let height: CGFloat
    }

    var preferredPanelHeight: CGFloat? {
        guard self.hasMeasuredFixedSections,
              let measurement = self.tabContentMeasurement,
              measurement.tab == self.appViewModel.activeMenuTab else { return nil }
        return (self.topHeaderHeight + self.modeAndTabSectionHeight + self.footerBarHeight + measurement.height)
            .rounded(.up)
    }

    enum SectionHeightTarget {
        case header
        case modeAndTab
        case footer
    }

    func updateSectionHeight(_ measured: CGFloat, target: SectionHeightTarget) {
        let normalized = max(0, measured)

        switch target {
        case .header:
            if abs(topHeaderHeight - normalized) > 0.5 {
                topHeaderHeight = normalized
            }
        case .modeAndTab:
            if abs(modeAndTabSectionHeight - normalized) > 0.5 {
                modeAndTabSectionHeight = normalized
            }
        case .footer:
            if abs(footerBarHeight - normalized) > 0.5 {
                footerBarHeight = normalized
            }
        }
    }

    func publishPreferredPanelHeight() {
        guard let height = self.preferredPanelHeight else { return }
        self.popoverLayoutModel.requestPanelHeight(height)
    }
}
