import SwiftUI

// swiftlint:disable:next type_name
private typealias T = MenuBarLayoutTokens

struct SeparatedForEach<Element: Equatable, ID: Hashable, RowContent: View>: View {
    private struct Item: Identifiable {
        let id: ID
        let element: Element
        let isLast: Bool
    }

    private let items: [Item]
    private let separator: Color
    private let content: (Element) -> RowContent

    init<Data: RandomAccessCollection>(
        data: Data,
        id idPath: KeyPath<Element, ID>,
        separator: Color,
        @ViewBuilder content: @escaping (Element) -> RowContent) where Data.Element == Element
    {
        let array = Array(data)
        self.items = array.enumerated().map { index, el in
            Item(id: el[keyPath: idPath], element: el, isLast: index == array.count - 1)
        }
        self.separator = separator
        self.content = content
    }

    var body: some View {
        ForEach(self.items) { item in
            self.content(item.element)
            if !item.isLast {
                Rectangle()
                    .fill(self.separator)
                    .frame(height: T.stroke)
            }
        }
    }
}

struct CompactSelectionMenuConfiguration<Option: Hashable & Identifiable> {
    let selection: Option
    let options: [Option]
    let symbol: String
    let helpText: String
    let optionTitle: (Option) -> String
    let onSelect: (Option) -> Void
}

extension MenuBarRootView {
    var footerBar: some View {
        let mihomoRepositoryURL = URL(string: "https://github.com/MetaCubeX/mihomo")
        let mihomoSymbol = "cpu"

        return VStack(spacing: 0) {
            HStack(spacing: T.space6) {
                HStack(spacing: T.space4) {
                    switch self.appViewModel.coreUpgradeState {
                    case .idle, .installing:
                        self.footerInfo(
                            tr("ui.footer.core_mihomo", self.footerMihomoVersionText),
                            url: mihomoRepositoryURL, iconSystemName: mihomoSymbol)
                        if let package = self.appViewModel.availableCoreUpdate {
                            self.footerCoreUpgradeControl(version: package.version)
                        }
                    case let .downloading(version):
                        CoreDownloadView(progress: self.appViewModel.coreDownloadProgress, version: version)
                        Button { self.appViewModel.cancelCoreDownload() } label: {
                            Image(systemName: "xmark.circle.fill")
                                .frame(width: 18, height: 18)
                        }
                        .buttonStyle(.plain)
                        .help(self.tr("ui.action.cancel"))
                        .accessibilityLabel(self.tr("ui.action.cancel"))
                    case .verifying: self.footerActivity("ui.footer.core_upgrade.verifying")
                    case .switching: self.footerActivity("ui.footer.core_upgrade.switching")
                    case .restoring: self.footerActivity("ui.footer.core_upgrade.restoring")
                    case .rollingBack: self.footerActivity("ui.footer.core_upgrade.rolling_back")
                    case .succeeded:
                        Label(self.tr("ui.footer.core_upgrade.success", self.footerMihomoVersionText),
                              systemImage: "checkmark.circle.fill").foregroundStyle(self.nativePositive)
                    case let .rolledBack(message):
                        Label(self.tr("ui.footer.core_upgrade.rolled_back"), systemImage: "arrow.uturn.backward.circle.fill")
                            .foregroundStyle(self.nativeWarning).help(message)
                    case let .failed(message):
                        Label(self.tr("ui.footer.core_upgrade.failed"), systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(self.nativeCritical).help(message)
                    }
                }
                .font(.app(size: T.FontSize.caption, weight: .medium))
                .lineLimit(1)
                .frame(minHeight: 18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)

                self.footerVersionInfo
                    .fixedSize(horizontal: true, vertical: false)
            }
            .menuRowPadding(vertical: T.space2)
            .background(self.footerSurfaceBackground)
        }
    }

    var footerSurfaceBackground: some View {
        self.nativeControlSurface()
    }

    var footerMihomoVersionText: String {
        let version = self.appViewModel.version.trimmingCharacters(in: .whitespacesAndNewlines)
        guard version.first?.isNumber == true else { return version }
        return "v\(version)"
    }

    @ViewBuilder
    func footerInfo(_ text: String, url: URL?, iconSystemName: String? = nil) -> some View {
        if let url {
            Link(destination: url) {
                self.footerInfoLabel(text, iconSystemName: iconSystemName)
            }
            .buttonStyle(.plain)
        } else {
            self.footerInfoLabel(text, iconSystemName: iconSystemName)
        }
    }

    func footerInfoLabel(_ text: String, iconSystemName: String?) -> some View {
        HStack(spacing: T.space4) {
            if let iconSystemName {
                Image(systemName: iconSystemName)
                    .font(.app(size: T.FontSize.caption, weight: .semibold))
                    .foregroundStyle(self.nativeSecondaryLabel)
            }

            Text(text)
                .font(.app(size: T.FontSize.caption, weight: .medium))
                .foregroundStyle(self.nativeSecondaryLabel)
                .lineLimit(1)
                .truncationMode(.middle)
                .minimumScaleFactor(T.minimumScale)
                .allowsTightening(true)
        }
        .help(text)
    }

    private func footerCoreUpgradeControl(version: String) -> some View {
        let title = self.tr("ui.footer.core_upgrade.help", version)
        return Button {
            Task { await self.appViewModel.installOrUpgradeCore() }
        } label: {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.orange)
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!self.appViewModel.canUpgradeCore)
        .help(self.appViewModel.isRuntimeRunning ? title : self.tr("ui.footer.core_upgrade.help.disabled"))
        .accessibilityLabel(title)
    }

    private func footerActivity(_ key: String) -> some View {
        HStack(spacing: T.space4) {
            ProgressView().controlSize(.mini)
            Text(self.tr(key))
        }
    }

    @ViewBuilder
    var footerVersionInfo: some View {
        if let update = self.appViewModel.availableAppUpdate {
            Link(destination: update.releaseURL) {
                self.footerVersionBadge(
                    text: tr("ui.footer.version", update.displayVersion),
                    symbol: "arrow.down.circle.fill",
                    tint: self.nativeAccent.opacity(T.Opacity.solid),
                    emphasized: true)
            }
            .buttonStyle(.plain)
            .help(tr("ui.footer.version_update_help", update.displayVersion))
            .accessibilityLabel(tr(
                "ui.footer.version_update_accessibility",
                self.appViewModel.currentAppVersionText,
                update.displayVersion))
        } else {
            if let releaseIndexURL = self.appViewModel.appReleaseIndexURL {
                Link(destination: releaseIndexURL) {
                    self.footerVersionBadge(
                        text: tr("ui.footer.version", self.appViewModel.currentAppVersionText),
                        symbol: nil,
                        tint: self.nativeSecondaryLabel,
                        emphasized: false)
                }
                .buttonStyle(.plain)
                .help(tr("ui.footer.version", self.appViewModel.currentAppVersionText))
            } else {
                self.footerVersionBadge(
                    text: tr("ui.footer.version", self.appViewModel.currentAppVersionText),
                    symbol: nil,
                    tint: self.nativeSecondaryLabel,
                    emphasized: false)
            }
        }
    }

    func footerVersionBadge(text: String, symbol: String?, tint: Color, emphasized: Bool) -> some View {
        HStack(spacing: T.space4) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.app(size: T.FontSize.caption, weight: .semibold))
            }

            Text(text)
                .font(.app(
                    size: T.FontSize.caption,
                    weight: emphasized ? .bold : .medium))
                .lineLimit(1)
                .minimumScaleFactor(T.minimumScale)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, T.space6)
        .padding(.vertical, T.space2)
    }
}

extension TranslatingView {
    var statusColor: Color {
        self.appViewModel.runtimeVisualStatus.color
    }
}

extension RuntimeVisualStatus {
    var color: Color {
        switch self {
        case .runningHealthy: Color(nsColor: .systemGreen).opacity(T.Opacity.solid)
        case .runningDegraded: Color(nsColor: .systemOrange).opacity(T.Opacity.solid)
        case .starting: Color(nsColor: .systemBlue).opacity(T.Opacity.solid)
        case .failed: Color(nsColor: .systemRed).opacity(T.Opacity.solid)
        case .stopped: Color(nsColor: .secondaryLabelColor)
        }
    }
}

struct MenuHover<Content: View>: View {
    @State private var isHovered = false
    @ViewBuilder let content: (Bool) -> Content

    var body: some View {
        self.content(self.isHovered)
            .onHover { self.isHovered = $0 }
    }
}

private struct MenuRowHover: ViewModifier {
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .background(content.nativeHoverRowBackground(self.isHovered))
            .onHover { self.isHovered = $0 }
    }
}

extension View {
    func menuRowHover() -> some View {
        self.modifier(MenuRowHover())
    }

    var isDarkAppearance: Bool {
        // swiftlint:disable:next implicit_return
        NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    var nativeAccent: Color {
        Color(nsColor: .controlAccentColor)
    }

    var nativeInfo: Color {
        Color(nsColor: .systemBlue)
    }

    var nativePositive: Color {
        Color(nsColor: .systemGreen)
    }

    var nativeWarning: Color {
        Color(nsColor: .systemOrange)
    }

    var nativeCritical: Color {
        Color(nsColor: .systemRed)
    }

    var nativeTeal: Color {
        Color(nsColor: .systemTeal)
    }

    var nativeIndigo: Color {
        Color(nsColor: .systemIndigo)
    }

    var nativePurple: Color {
        Color(nsColor: .systemPurple)
    }

    var nativePrimaryLabel: Color {
        Color(nsColor: .labelColor)
    }

    var nativeBadgeFill: Color {
        Color(nsColor: .quaternaryLabelColor).opacity(T.Opacity.tint)
    }

    var nativeSelectedMenuText: Color {
        Color(nsColor: .selectedMenuItemTextColor)
    }

    var nativeShadow: Color {
        Color(nsColor: .shadowColor)
    }

    var nativeSecondaryLabel: Color {
        Color(nsColor: .secondaryLabelColor)
    }

    var nativeTertiaryLabel: Color {
        Color(nsColor: .tertiaryLabelColor)
    }

    var nativeSeparator: Color {
        Color(nsColor: .separatorColor)
    }

    var nativeControlFill: Color {
        Color(nsColor: .windowBackgroundColor)
    }

    var nativeControlBorder: Color {
        Color(nsColor: .separatorColor)
    }

    var nativeHoverFill: Color {
        Color(nsColor: .selectedContentBackgroundColor)
    }

    func nativeHoverRowBackground(
        _ hovered: Bool,
        cornerRadius: CGFloat = T.cornerRadius) -> some View
    {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(hovered ? self.nativeHoverFill : .clear)
    }

    func nativeBadgeCapsule() -> some View {
        Capsule(style: .continuous).fill(self.nativeBadgeFill)
    }

    func filterChip(
        title: String,
        count: Int? = nil,
        selected: Bool,
        action: @escaping () -> Void) -> some View
    {
        Button(action: action) {
            HStack(spacing: T.space2) {
                Text(title)
                    .font(.app(size: T.FontSize.caption, weight: .medium))
                if let count {
                    Text("\(count)")
                        .font(.app(size: T.FontSize.caption, weight: selected ? .bold : .medium))
                        .foregroundStyle(selected ? Color.white.opacity(0.75) : self.nativeTertiaryLabel)
                }
            }
            .foregroundStyle(selected ? Color.white : self.nativeSecondaryLabel)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, T.space6)
            .padding(.vertical, T.space2)
            .background {
                if selected {
                    Capsule(style: .continuous).fill(self.nativeInfo.opacity(T.Opacity.solid))
                } else {
                    self.nativeBadgeCapsule()
                }
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
    }

    func nativeRowFill(active: Bool, hovered: Bool) -> Color {
        if active {
            return self.nativeAccent.opacity(T.Opacity.selection)
        }
        if hovered {
            return self.nativeHoverFill
        }
        return self.nativeControlFill
    }

    func nativeActionBackground(hovered: Bool, destructive: Bool = false) -> Color {
        guard hovered else { return .clear }
        return destructive ? self.nativeCritical.opacity(T.Opacity.tint) : self.nativeHoverFill
    }

    func nativeActionForeground(hovered: Bool, destructive: Bool = false) -> Color {
        if destructive {
            return hovered ? self.nativeCritical : self.nativeSecondaryLabel
        }
        return hovered ? self.nativePrimaryLabel : self.nativeSecondaryLabel
    }

    func nativeControlSurface(cornerRadius: CGFloat = T.cornerRadius) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(self.nativeControlFill.opacity(self.isDarkAppearance ? 0.54 : 0.38))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        self.nativeControlBorder.opacity(self.isDarkAppearance ? 0.40 : 0.12),
                        lineWidth: T.stroke)
            }
    }

    func tabControlCard(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: T.space4) {
            content()
        }
        .menuRowPadding(vertical: T.space4)
    }

    func filterTextField(_ placeholder: String, text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.roundedBorder)
            .font(.app(size: T.FontSize.body, weight: .regular))
            .foregroundStyle(self.nativePrimaryLabel)
    }

    func emptyCard(_ text: String) -> some View {
        Text(text)
            .font(.app(size: T.FontSize.body, weight: .regular))
            .foregroundStyle(self.nativeSecondaryLabel)
            .frame(maxWidth: .infinity, alignment: .leading)
            .menuRowPadding()
    }

    func fractionSummaryBadge(current: Int, total: Int) -> some View {
        HStack(spacing: T.space1) {
            Text("\(current)")
                .font(.app(size: T.FontSize.caption, weight: .bold))
                .foregroundStyle(self.nativePrimaryLabel)
            Text("/")
                .font(.app(size: T.FontSize.caption, weight: .medium))
                .foregroundStyle(self.nativeTertiaryLabel)
            Text("\(total)")
                .font(.app(size: T.FontSize.caption, weight: .medium))
                .foregroundStyle(self.nativeSecondaryLabel)
        }
        .padding(.horizontal, T.space6)
        .padding(.vertical, T.space2)
        .background(self.nativeBadgeCapsule())
    }

    func compactAsyncIconButton(
        symbol: String,
        label: String,
        tint: Color,
        baseTint: Color? = nil,
        role: ButtonRole? = nil,
        isLoading: Bool = false,
        size: CGFloat = 20,
        fontSize: CGFloat = T.FontSize.body,
        hierarchicalSymbol: Bool = false,
        action: @escaping () async -> Void) -> some View
    {
        CompactAsyncIconButton(
            symbol: symbol,
            tint: tint,
            baseTint: baseTint ?? self.nativeSecondaryLabel,
            role: role,
            isLoading: isLoading,
            size: size,
            fontSize: fontSize,
            hierarchicalSymbol: hierarchicalSymbol,
            action: action)
            .accessibilityLabel(label)
            .help(label)
    }

    func compactTopIcon(
        _ symbol: String,
        label: String,
        role: ButtonRole? = nil,
        warning: Bool = false,
        toneOverride: Color? = nil,
        baseTint: Color? = nil,
        isLoading: Bool = false,
        action: @escaping () async -> Void) -> some View
    {
        let tone: Color = if let toneOverride {
            toneOverride
        } else if warning {
            self.nativeCritical
        } else {
            self.nativeSecondaryLabel
        }

        return self.compactAsyncIconButton(
            symbol: symbol,
            label: label,
            tint: tone.opacity(T.Opacity.solid),
            baseTint: baseTint,
            role: role,
            isLoading: isLoading,
            action: action)
    }

    func compactSelectionMenu(
        _ configuration: CompactSelectionMenuConfiguration<some Hashable & Identifiable>) -> some View
    {
        Menu {
            ForEach(configuration.options) { option in
                Button {
                    configuration.onSelect(option)
                } label: {
                    if configuration.selection == option {
                        Label(configuration.optionTitle(option), systemImage: "checkmark")
                    } else {
                        Text(configuration.optionTitle(option))
                    }
                }
            }
        } label: {
            Label(configuration.optionTitle(configuration.selection), systemImage: configuration.symbol)
                .font(.app(size: T.FontSize.caption, weight: .medium))
                .lineLimit(1)
        }
        .appBorderedButtonStyle()
        .controlSize(.small)
        .help(configuration.helpText)
    }

    func compareLatency(lhs: Int?, rhs: Int?, ascending: Bool) -> ComparisonResult {
        let leftAvailable = self.isProxyNodeAvailable(lhs)
        let rightAvailable = self.isProxyNodeAvailable(rhs)
        if leftAvailable != rightAvailable {
            return leftAvailable ? .orderedAscending : .orderedDescending
        }
        guard leftAvailable, rightAvailable, let lhs, let rhs, lhs != rhs else {
            return .orderedSame
        }
        return (ascending ? lhs < rhs : lhs > rhs) ? .orderedAscending : .orderedDescending
    }

    func isProxyNodeAvailable(_ latency: Int?) -> Bool {
        guard let latency else { return false }
        return latency > 0
    }

    func latencyColor(_ value: Int?) -> Color {
        guard let value else { return self.nativeTertiaryLabel }
        if value == 0 {
            return self.nativeCritical.opacity(T.Opacity.solid)
        }
        if value <= 400 {
            return self.nativePositive.opacity(T.Opacity.solid)
        }
        return self.nativeWarning.opacity(T.Opacity.solid)
    }

    func machineStatusTint(_ status: MachineConnectionStatus) -> Color {
        switch status {
        case .unknown:
            self.nativeSecondaryLabel
        case .checking:
            self.nativeWarning.opacity(T.Opacity.solid)
        case .connected:
            self.nativePositive.opacity(T.Opacity.solid)
        case .failed:
            self.nativeCritical.opacity(T.Opacity.solid)
        }
    }
}

struct CompactAsyncIconButton: View {
    let symbol: String
    let tint: Color
    let baseTint: Color
    let role: ButtonRole?
    let isLoading: Bool
    let size: CGFloat
    let fontSize: CGFloat
    let hierarchicalSymbol: Bool
    let action: () async -> Void

    @State private var hovered = false

    var body: some View {
        Button(role: self.role) {
            Task { await self.action() }
        } label: {
            ZStack {
                Image(systemName: self.symbol)
                    .font(.app(size: self.fontSize, weight: .semibold))
                    .foregroundStyle(self.hovered ? self.tint : self.baseTint)
                    .symbolRenderingMode(self.hierarchicalSymbol ? .hierarchical : .monochrome)
                    .opacity(self.isLoading ? 0 : 1)

                ProgressView()
                    .controlSize(.mini)
                    .opacity(self.isLoading ? 1 : 0)
            }
            .frame(width: self.size, height: self.size)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(self.isLoading)
        .onHover { self.hovered = $0 }
    }
}

private struct CoreDownloadView: View {
    @ObservedObject var progress: CoreDownloadProgress
    let version: String

    var body: some View {
        HStack(spacing: T.space4) {
            if let percent = self.progress.percent {
                Text("MIHOMO \(self.version)  \(percent)%")
                    .monospacedDigit()
            } else {
                ProgressView().controlSize(.mini)
                Text("MIHOMO \(self.version)")
            }
        }
        .frame(minHeight: 18)
        .overlay(alignment: .topLeading) {
            if let percent = self.progress.percent {
                GeometryReader { geometry in
                    Capsule().fill(.orange)
                        .frame(width: geometry.size.width * CGFloat(percent) / 100, height: 2)
                }
            }
        }
    }
}
