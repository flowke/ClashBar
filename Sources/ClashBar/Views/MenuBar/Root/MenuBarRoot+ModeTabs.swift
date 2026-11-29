import SwiftUI

// swiftlint:disable:next type_name
private typealias T = MenuBarLayoutTokens

extension MenuBarRootView {
    private struct SegmentedControlStyle {
        let isMode: Bool

        static let mode = SegmentedControlStyle(isMode: true)
        static let tab = SegmentedControlStyle(isMode: false)

        var selectionBackgroundID: String {
            self.isMode ? "mode-segmented-selection-background" : "tab-segmented-selection-background"
        }

        var indicatorWidth: CGFloat {
            self.isMode ? 0 : 16
        }

        var indicatorBottomPadding: CGFloat {
            self.isMode ? 0 : 2
        }

        var cornerRadius: CGFloat {
            self.isMode ? 8 : 0
        }

        var containerInset: CGFloat {
            self.isMode ? T.space2 : 0
        }

        var rowHeight: CGFloat {
            self.isMode ? 24 : 26
        }

        var contentVerticalPadding: CGFloat {
            2
        }

        func selectedFillOpacity(isDark: Bool) -> CGFloat {
            self.isMode ? (isDark ? 0.24 : 0.16) : (isDark ? 0.22 : 0.12)
        }

        func selectedBorderOpacity(isDark: Bool) -> CGFloat {
            self.isMode ? 0 : (isDark ? 0.20 : 0.14)
        }

        func hoverFillOpacity(isDark: Bool) -> CGFloat {
            self.isMode ? (isDark ? 0.10 : 0.07) : 0
        }

        func selectedForegroundOpacity(isDark: Bool) -> CGFloat {
            self.isMode ? (isDark ? 1.0 : 0.98) : (isDark ? 0.96 : 0.92)
        }

        func selectedIconOpacity(isDark: Bool) -> CGFloat {
            self.isMode ? 1.0 : (isDark ? 0.98 : 0.94)
        }
    }

    var modeAndTabSection: some View {
        VStack(spacing: T.space2) {
            HStack(spacing: T.space6) {
                self.modeSwitcher

                Spacer(minLength: 0)

                self.modeActionButtons
            }
            self.topTabs
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var modeSwitcher: some View {
        let style = SegmentedControlStyle.mode
        let shape = RoundedRectangle(
            cornerRadius: style.cornerRadius + style.containerInset,
            style: .continuous)

        return HStack(spacing: 0) {
            self.modeSegmentButton(
                title: tr("ui.mode.rule"),
                mode: .rule,
                symbol: "shield.lefthalf.filled")
            self.modeSegmentButton(
                title: tr("ui.mode.global"),
                mode: .global,
                symbol: "globe")
            self.modeSegmentButton(
                title: tr("ui.mode.direct"),
                mode: .direct,
                symbol: "bolt.fill")
        }
        .padding(style.containerInset)
        .frame(width: 170)
        .background {
            shape
                .fill(
                    Color(nsColor: .controlBackgroundColor)
                        .opacity(self.isDarkAppearance ? 0.78 : 0.92))
                .overlay {
                    shape
                        .stroke(
                            self.nativeControlBorder.opacity(self.isDarkAppearance ? 0.48 : 0.22),
                            lineWidth: T.stroke)
                }
        }
    }

    var modeActionButtons: some View {
        return HStack(spacing: T.space4) {
            self.modeActionButton(
                id: "dashboard",
                symbol: nil,
                title: self.tr("ui.action.open_dashboard"),
                tint: nativeInfo)
            {
                self.openDashboard()
            }

            if self.appViewModel.isRemoteTarget {
                self.modeActionButton(
                    id: "webui",
                    symbol: "globe.americas.fill",
                    title: self.tr("ui.action.open_webui"),
                    tint: nativeInfo,
                    isDisabled: self.isSwitchingMachine)
                {
                    self.appViewModel.openControllerWebUI()
                }
            } else {
                ForEach(WebUIKind.allCases) { kind in
                    let available = self.appViewModel.isWebUIAvailable(kind)
                    self.modeActionButton(
                        id: "webui-\(kind.id)",
                        symbol: nil,
                        title: self.tr(kind.titleKey),
                        tint: nativeInfo,
                        isDisabled: self.isSwitchingMachine || !available,
                        isUnavailable: !available,
                        helpText: !available ? self.tr("ui.webui.unavailable") : nil)
                    {
                        self.appViewModel.openWebUI(kind)
                    }
                }
            }

        }
        .frame(width: 160)
        .padding(.trailing, T.space8)
    }

    func modeActionButton(
        id: String,
        symbol: String?,
        title: String,
        tint: Color,
        isDisabled: Bool = false,
        isUnavailable: Bool = false,
        helpText: String? = nil,
        isLoading: Bool = false,
        action: @escaping () async -> Void) -> some View
    {
        let hovered = self.hoveredModeAction == id
        let disabled = isDisabled || isUnavailable || isLoading

        return Button {
            Task { await action() }
        } label: {
            HStack(spacing: T.space2) {
                if isLoading {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(tint)
                } else if let symbol {
                    Image(systemName: symbol)
                        .font(.app(size: T.FontSize.caption, weight: .semibold))
                        .foregroundStyle(isUnavailable ? tint.opacity(0.78) : disabled ? nativeTertiaryLabel : tint)
                }

                Text(title)
                    .font(.app(size: T.FontSize.caption, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(isUnavailable ? nativeSecondaryLabel : disabled ? nativeTertiaryLabel :
                        (hovered ? nativePrimaryLabel : nativeSecondaryLabel))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 26)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(isDarkAppearance ? 0.85 : 0.95))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(hovered && !disabled ? nativeHoverFill.opacity(isDarkAppearance ? 0.45 : 0.25) : .clear)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(nativeControlBorder.opacity(isDarkAppearance ? 0.6 : 0.42), lineWidth: T.stroke)
                    }
            }
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(isUnavailable ? 0.9 : disabled ? 0.78 : 1)
        .help(helpText ?? title)
        .accessibilityLabel(title)
        .onHover { isHovering in
            self.hoveredModeAction = isHovering ? id :
                (self.hoveredModeAction == id ? nil : self.hoveredModeAction)
        }
    }

    func modeSegmentButton(title: String, mode: CoreMode, symbol: String) -> some View {
        let style = SegmentedControlStyle.mode
        let selected = appViewModel.currentMode == mode
        let switchingThisMode = switchingMode == mode
        let isEnabled = appViewModel.isModeSwitchEnabled && switchingMode == nil
        let hovered = isEnabled && hoveredMode == mode

        return Button {
            guard appViewModel.isModeSwitchEnabled, switchingMode == nil,
                  mode != appViewModel.currentMode else { return }

            switchingMode = mode
            Task { @MainActor in
                await appViewModel.switchMode(to: mode)
                switchingMode = nil
            }
        } label: {
            ZStack(alignment: .bottom) {
                HStack(spacing: T.space4) {
                    if switchingThisMode {
                        ProgressView()
                            .controlSize(.small)
                            .tint(self.segmentedAccentColor(style: style))
                    } else {
                        Image(systemName: symbol)
                            .font(.app(size: T.FontSize.caption, weight: .bold))
                            .foregroundStyle(self.segmentedIconColor(
                                style: style,
                                selected: selected,
                                hovered: hovered,
                                enabled: isEnabled))
                    }

                    Text(title)
                        .font(.app(size: T.FontSize.caption, weight: .semibold))
                        .lineLimit(1)
                        .foregroundStyle(self.segmentedLabelColor(
                            style: style,
                            selected: selected,
                            hovered: hovered,
                            enabled: isEnabled))
                }
                .padding(.vertical, style.contentVerticalPadding)
                .frame(maxWidth: .infinity)
                .frame(height: style.rowHeight)
                .background(self.segmentedButtonBackground(
                    style: style,
                    selected: selected,
                    hovered: hovered,
                    enabled: isEnabled))
                .contentShape(RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous))
            }
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.94)
        .onHover { hoveredMode = self.nextHovered(current: hoveredMode, target: mode, isHovering: $0) }
        .animation(.snappy(duration: 0.18), value: appViewModel.currentMode)
        .animation(.easeOut(duration: 0.12), value: hoveredMode)
    }

    var topTabs: some View {
        let tabs = RootTab.allCases
        let style = SegmentedControlStyle.tab
        let segmentWidth = (self.contentWidth - T.space2 * CGFloat(tabs.count - 1)) / CGFloat(tabs.count)
        let selectedIndex = tabs.firstIndex(of: self.appViewModel.activeMenuTab) ?? 0

        return HStack(spacing: T.space2) {
            ForEach(tabs, id: \.self) { tab in
                self.tabSegmentButton(tab)
                    .frame(width: segmentWidth)
            }
        }
        .frame(width: contentWidth)
        .overlay(alignment: .bottomLeading) {
            Capsule(style: .continuous)
                .fill(self.segmentedAccentColor(style: style))
                .frame(width: style.indicatorWidth, height: 2)
                .padding(.bottom, style.indicatorBottomPadding)
                .offset(x: (segmentWidth - style.indicatorWidth) / 2 + CGFloat(selectedIndex) * (segmentWidth + T.space2))
                .animation(self.reduceMotion ? nil : .snappy(duration: 0.18), value: selectedIndex)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    func tabSegmentButton(_ tab: RootTab) -> some View {
        let style = SegmentedControlStyle.tab
        let selected = self.appViewModel.activeMenuTab == tab
        let hovered = hoveredTab == tab

        return Button {
            self.selectTab(tab, animateIndicator: true)
        } label: {
            Text(self.tr(tab.titleKey))
                .font(.app(size: T.FontSize.body, weight: selected ? .semibold : .medium))
                .lineLimit(1)
                .minimumScaleFactor(T.minimumScale)
                .foregroundStyle(self.segmentedLabelColor(style: style, selected: selected, hovered: hovered))
                .frame(maxWidth: .infinity)
                .frame(height: style.rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { hoveredTab = self.nextHovered(current: hoveredTab, target: tab, isHovering: $0) }
        .animation(.easeOut(duration: 0.12), value: hoveredTab)
    }

    @ViewBuilder
    private func segmentedButtonBackground(
        style: SegmentedControlStyle,
        selected: Bool,
        hovered: Bool,
        enabled: Bool = true) -> some View
    {
        let shape = RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
        if selected, style.isMode {
            let fill = enabled
                ? self.nativeHoverFill.opacity(isDarkAppearance ? 0.22 : 0.14)
                : self.nativeControlFill.opacity(isDarkAppearance ? 0.56 : 0.72)
            let border = enabled
                ? self.nativeHoverFill.opacity(isDarkAppearance ? 0.38 : 0.24)
                : self.nativeControlBorder.opacity(isDarkAppearance ? 0.24 : 0.18)
            shape
                .fill(fill)
                .overlay {
                    shape.stroke(
                        border,
                        lineWidth: enabled ? 0 : T.stroke)
                }
                .matchedGeometryEffect(id: style.selectionBackgroundID, in: self.segmentedSelectionNamespace)
        } else if hovered {
            shape.fill(self.segmentedHoverFill(style: style))
        } else {
            Color.clear
        }
    }

    private func segmentedLabelColor(
        style: SegmentedControlStyle,
        selected: Bool,
        hovered: Bool,
        enabled: Bool = true) -> Color
    {
        guard enabled else {
            return nativePrimaryLabel.opacity(
                selected
                    ? (isDarkAppearance ? 0.82 : 0.72)
                    : (isDarkAppearance ? 0.68 : 0.56))
        }

        if selected {
            return style.isMode
                ? nativePrimaryLabel
                : nativePrimaryLabel
        }
        if hovered {
            return nativePrimaryLabel.opacity(isDarkAppearance ? 0.82 : (style.isMode ? 0.72 : 0.74))
        }
        return nativeSecondaryLabel
    }

    private func segmentedIconColor(
        style: SegmentedControlStyle,
        selected: Bool,
        hovered: Bool,
        enabled: Bool = true) -> Color
    {
        guard enabled else {
            return nativePrimaryLabel.opacity(
                selected
                    ? (isDarkAppearance ? 0.82 : 0.72)
                    : (isDarkAppearance ? 0.68 : 0.56))
        }

        if selected {
            return style.isMode
                ? nativePrimaryLabel
                : self.segmentedSelectedForeground(style: style)
        }
        if hovered {
            return nativeSecondaryLabel.opacity(isDarkAppearance ? 0.96 : 0.84)
        }
        return nativeTertiaryLabel
    }

    private func segmentedAccentColor(style: SegmentedControlStyle) -> Color {
        let accent = self.appViewModel.appTheme.palette(isDark: self.isDarkAppearance).accent
        return style.isMode ? accent : accent.opacity(0.88)
    }

    private func segmentedSelectionFill(style: SegmentedControlStyle) -> Color {
        self.segmentedAccentColor(style: style).opacity(style.selectedFillOpacity(isDark: isDarkAppearance))
    }

    private func segmentedSelectionBorder(style: SegmentedControlStyle) -> Color {
        self.segmentedAccentColor(style: style).opacity(style.selectedBorderOpacity(isDark: isDarkAppearance))
    }

    private func segmentedHoverFill(style: SegmentedControlStyle) -> Color {
        nativeHoverFill.opacity(style.hoverFillOpacity(isDark: isDarkAppearance))
    }

    private func segmentedSelectedForeground(style: SegmentedControlStyle) -> Color {
        self.segmentedAccentColor(style: style)
            .opacity(style.selectedForegroundOpacity(isDark: self.isDarkAppearance))
    }
}
