import AppKit
import SwiftUI

// swiftlint:disable:next type_name
private typealias T = MenuBarLayoutTokens

struct AttachedPopoverMenu<Label: View, Content: View>: View {
    let width: CGFloat?
    let maxWidth: CGFloat?
    let maxHeight: CGFloat?
    let expandAnchor: Bool
    let isPinned: Bool
    let onWillPresent: (() -> Void)?
    let label: (_ isHovered: Bool) -> Label
    let content: (_ dismiss: @escaping () -> Void) -> Content

    @State private var isAnchorHovered = false
    @State private var isPopoverRequested = false
    @State private var suppressAutoOpen = false
    @State private var shouldBuildPopoverContent = false
    @State private var popoverOpenTask: Task<Void, Never>?

    init(
        width: CGFloat? = nil,
        maxWidth: CGFloat? = nil,
        maxHeight: CGFloat? = nil,
        expandAnchor: Bool = true,
        isPinned: Bool = false,
        onWillPresent: (() -> Void)? = nil,
        @ViewBuilder label: @escaping (_ isHovered: Bool) -> Label,
        @ViewBuilder content: @escaping (_ dismiss: @escaping () -> Void) -> Content)
    {
        self.width = width
        self.maxWidth = maxWidth
        self.maxHeight = maxHeight
        self.expandAnchor = expandAnchor
        self.isPinned = isPinned
        self.onWillPresent = onWillPresent
        self.label = label
        self.content = content
    }

    var body: some View {
        Button(action: self.activateAnchor) {
            self.anchorLabel
        }
        .buttonStyle(.plain)
        .onAppear {
            if self.isPinned {
                self.requestPinnedOpen()
            }
        }
        .onChange(of: self.isPinned) { isPinned in
            if isPinned {
                self.requestPinnedOpen()
            } else {
                self.suppressAutoOpen = false
                self.isPopoverRequested = false
                self.isAnchorHovered = false
            }
        }
        .onHover { hovering in
            self.isAnchorHovered = hovering

            if hovering, (!self.suppressAutoOpen || self.isPinned) {
                if self.shouldBuildPopoverContent {
                    self.isPopoverRequested = true
                } else {
                    self.popoverOpenTask?.cancel()
                    self.popoverOpenTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(80))
                        if !Task.isCancelled, self.isAnchorHovered, !self.suppressAutoOpen {
                            self.requestOpen()
                        }
                    }
                }
            } else {
                self.popoverOpenTask?.cancel()
                self.popoverOpenTask = nil
                if !self.isPinned {
                    self.isPopoverRequested = false
                }
            }
            if !hovering {
                self.suppressAutoOpen = false
            }
        }
        .onDisappear {
            self.popoverOpenTask?.cancel()
            self.popoverOpenTask = nil
        }
        .background(
            SideAttachedPopoverHost(
                anchorHovered: self.$isAnchorHovered,
                popoverRequested: self.$isPopoverRequested,
                suppressAutoOpen: self.$suppressAutoOpen,
                isPinned: self.isPinned,
                width: self.width,
                maxWidth: self.maxWidth,
                maxHeight: self.maxHeight,
                onVisibilityChanged: { visible in
                    self.shouldBuildPopoverContent = visible
                },
                content: self.popoverContent))
    }

    var anchorLabel: some View {
        Group {
            if self.expandAnchor {
                self.label(self.isAnchorHovered)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                self.label(self.isAnchorHovered)
            }
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    var popoverContent: some View {
        if self.shouldBuildPopoverContent {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    self.content {
                        self.dismissPopover()
                    }
                }
            }
            .scrollIndicators(.hidden)
            .frame(width: self.width, alignment: .leading)
            .frame(maxWidth: self.maxWidth.map { max(0, $0 - T.space8 * 2) }, alignment: .leading)
            .frame(maxHeight: self.maxHeight)
            .padding(T.space8)
            .background {
                AppMaterialSurface(
                    cornerRadius: T.panelCornerRadius,
                    fallbackStyle: .material(.regularMaterial),
                    stroke: self.nativeSeparator.opacity(0.46),
                    lineWidth: T.stroke)
            }
            .shadow(
                color: self.nativeShadow.opacity(T.Shadow.standard.opacity),
                radius: T.Shadow.standard.radius,
                x: T.Shadow.standard.x,
                y: T.Shadow.standard.y)
        }
    }

    private func requestOpen() {
        self.popoverOpenTask?.cancel()
        self.popoverOpenTask = nil
        self.onWillPresent?()
        self.shouldBuildPopoverContent = true
        self.isPopoverRequested = true
    }

    private func requestPinnedOpen() {
        self.popoverOpenTask?.cancel()
        self.popoverOpenTask = nil
        self.onWillPresent?()
        self.suppressAutoOpen = false
        self.shouldBuildPopoverContent = true
        self.isPopoverRequested = true
    }

    private func activateAnchor() {
        self.popoverOpenTask?.cancel()
        self.popoverOpenTask = nil
        self.requestOpen()
        self.suppressAutoOpen = false
        self.isAnchorHovered = true
    }

    private func dismissPopover() {
        self.popoverOpenTask?.cancel()
        self.popoverOpenTask = nil

        if self.isPinned {
            self.suppressAutoOpen = false
            self.shouldBuildPopoverContent = true
            self.isPopoverRequested = true
            self.isAnchorHovered = true
            return
        }

        self.shouldBuildPopoverContent = false
        self.isPopoverRequested = false
        self.suppressAutoOpen = true
        self.isAnchorHovered = false
    }
}

struct AttachedPopoverMenuItem: View {
    enum SelectionIndicatorPlacement {
        case leading
        case trailing
    }

    let title: String
    var subtitle: String?
    var leadingSymbol: String?
    var leadingTint: Color = .secondary
    var trailingStatusText: String?
    var trailingStatusTextColor: Color?
    var showLeadingDot: Bool = false
    var selected: Bool = false
    var selectionIndicatorPlacement: SelectionIndicatorPlacement = .leading
    var destructive: Bool = false
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button {
            self.action()
        } label: {
            HStack(spacing: T.space6) {
                if self.showLeadingDot {
                    Circle()
                        .fill(self.leadingTint)
                        .frame(width: 8, height: 8)
                        .frame(width: 12, alignment: .center)
                } else if let leadingSymbol {
                    Image(systemName: leadingSymbol)
                        .font(.app(size: T.FontSize.caption, weight: .semibold))
                        .foregroundStyle(self.leadingTint)
                        .frame(width: 12, alignment: .center)
                } else if self.selectionIndicatorPlacement == .leading {
                    Image(systemName: "checkmark")
                        .font(.app(size: T.FontSize.caption, weight: .semibold))
                        .opacity(self.selected ? 1 : 0)
                        .frame(width: 12, alignment: .center)
                } else {
                    Color.clear
                        .frame(width: 12, height: 12)
                }
                VStack(alignment: .leading, spacing: T.space1) {
                    Text(self.title)
                        .font(.app(size: T.FontSize.body, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.app(size: T.FontSize.caption, weight: .regular))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(self.isHovered ? self.nativeSelectedMenuText
                                .opacity(0.9) : self.nativeSecondaryLabel)
                    }
                }
                Spacer(minLength: 0)
                if let trailingStatusText = self.trailingStatusText?.trimmedNonEmpty {
                    Text(trailingStatusText)
                        .font(.app(size: T.FontSize.caption, weight: .regular))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(self.trailingStatusForeground)
                }
                if self.selected, self.selectionIndicatorPlacement == .trailing {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.app(size: T.FontSize.caption, weight: .semibold))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(self.trailingSelectionForeground)
                }
            }
            .foregroundStyle(self.itemForeground)
            .padding(.horizontal, T.space6)
            .padding(.vertical, T.space2)
            .background(
                RoundedRectangle(cornerRadius: T.cornerRadius, style: .continuous)
                    .fill(self.itemBackground))
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .onHover { self.isHovered = $0 }
    }

    private var itemForeground: Color {
        if self.isHovered {
            return self.nativeSelectedMenuText
        }
        return self.destructive ? .red : self.nativePrimaryLabel
    }

    private var itemBackground: Color {
        self.isHovered ? self.nativeHoverFill : .clear
    }

    private var trailingSelectionForeground: Color {
        if self.isHovered {
            return self.nativeSelectedMenuText
        }
        return self.nativeAccent
    }

    private var trailingStatusForeground: Color {
        if self.isHovered {
            return self.nativeSelectedMenuText.opacity(0.96)
        }
        return self.trailingStatusTextColor ?? self.nativeSecondaryLabel
    }
}

struct AttachedPopoverMenuDivider: View {
    var body: some View {
        Divider()
            .padding(.vertical, T.space2)
    }
}

@MainActor
private protocol SideAttachedPopoverManaging: AnyObject {
    var isPinned: Bool { get }
    var isPopoverVisible: Bool { get }

    func deactivateAndClose()
    func suspendForOverride()
    func restoreIfPinned()
}

@MainActor
private enum SideAttachedPopoverRegistry {
    static var activeCoordinator: (any SideAttachedPopoverManaging)?
    static var pinnedCoordinator: (any SideAttachedPopoverManaging)?
    private static var pendingPinnedRestore: DispatchWorkItem?
    private static let pinnedRestoreDelay: TimeInterval = 0.22

    static func schedulePinnedRestoreIfNeeded() {
        self.cancelPendingPinnedRestore()
        let work = DispatchWorkItem {
            self.pendingPinnedRestore = nil
            self.restorePinnedIfNeeded()
        }
        self.pendingPinnedRestore = work
        DispatchQueue.main.asyncAfter(deadline: .now() + self.pinnedRestoreDelay, execute: work)
    }

    static func cancelPendingPinnedRestore() {
        self.pendingPinnedRestore?.cancel()
        self.pendingPinnedRestore = nil
    }

    private static func restorePinnedIfNeeded() {
        // A coordinator can remain registered after its panel was ordered out
        // during a rapid hover transition. Do not let that stale entry block
        // the pinned coordinator from being restored.
        if let activeCoordinator, !activeCoordinator.isPopoverVisible {
            self.activeCoordinator = nil
        }
        guard self.activeCoordinator == nil else { return }
        guard let pinnedCoordinator else { return }
        guard pinnedCoordinator.isPinned else {
            self.pinnedCoordinator = nil
            return
        }
        pinnedCoordinator.restoreIfPinned()
    }
}

@MainActor
private struct SideAttachedPopoverHost<Content: View>: NSViewRepresentable {
    @Binding var anchorHovered: Bool
    @Binding var popoverRequested: Bool
    @Binding var suppressAutoOpen: Bool
    let isPinned: Bool
    let width: CGFloat?
    let maxWidth: CGFloat?
    let maxHeight: CGFloat?
    let onVisibilityChanged: ((Bool) -> Void)?
    let content: Content

    func makeCoordinator() -> Coordinator {
        Coordinator(
            anchorHovered: self.$anchorHovered,
            popoverRequested: self.$popoverRequested,
            suppressAutoOpen: self.$suppressAutoOpen,
            isPinned: self.isPinned,
            onVisibilityChanged: self.onVisibilityChanged)
    }

    func makeNSView(context: Context) -> NSView {
        NSView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.anchorHovered = self.$anchorHovered
        context.coordinator.popoverRequested = self.$popoverRequested
        context.coordinator.suppressAutoOpen = self.$suppressAutoOpen
        context.coordinator.isPinned = self.isPinned
        context.coordinator.width = self.width
        context.coordinator.maxWidth = self.maxWidth
        context.coordinator.maxHeight = self.maxHeight
        context.coordinator.onVisibilityChanged = self.onVisibilityChanged
        context.coordinator.sync(anchorView: nsView, content: self.content)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.closeNow(restorePinned: false)
    }

    @MainActor
    final class Coordinator: NSObject, SideAttachedPopoverManaging {
        var anchorHovered: Binding<Bool>
        var popoverRequested: Binding<Bool>
        var suppressAutoOpen: Binding<Bool>
        var isPinned: Bool
        var width: CGFloat?
        var maxWidth: CGFloat?
        var maxHeight: CGFloat?
        var onVisibilityChanged: ((Bool) -> Void)?

        private var hostingController: NSHostingController<Content>?
        private lazy var panel = SideAttachedMenuPanel(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 160),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true)

        private weak var anchorView: NSView?
        private weak var hostWindow: NSWindow?
        private var panelHovering = false
        private var isSuspendedForOverride = false
        private var lockedPanelWidth: CGFloat?
        private var localMouseMonitor: Any?
        private var closeWorkItem: DispatchWorkItem?
        private var attachmentSide: PanelAttachmentSide = .right
        private let bridgeVerticalPadding: CGFloat = 14
        private let edgeOverlap: CGFloat = 1
        private let closeDebounce: TimeInterval = 0.10
        private var reportedVisible = false

        var isPopoverVisible: Bool {
            self.hostingController != nil && self.panel.isVisible
        }

        init(
            anchorHovered: Binding<Bool>,
            popoverRequested: Binding<Bool>,
            suppressAutoOpen: Binding<Bool>,
            isPinned: Bool,
            onVisibilityChanged: ((Bool) -> Void)?)
        {
            self.anchorHovered = anchorHovered
            self.popoverRequested = popoverRequested
            self.suppressAutoOpen = suppressAutoOpen
            self.isPinned = isPinned
            self.onVisibilityChanged = onVisibilityChanged
        }

        // Keep the anchor attached, but only allocate a panel on its first presentation.
        private func preparePanel(content: Content) {
            let host = NSHostingController(rootView: content)
            self.hostingController = host
            self.panel.isReleasedWhenClosed = false
            self.panel.isOpaque = false
            self.panel.backgroundColor = .clear
            self.panel.hasShadow = true
            self.panel.hidesOnDeactivate = true
            self.panel.level = .statusBar
            self.panel.collectionBehavior = [.transient, .moveToActiveSpace, .ignoresCycle]
            self.panel.contentViewController = host
            self.panel.acceptsMouseMovedEvents = true

            let options: NSTrackingArea.Options = [.activeAlways, .mouseEnteredAndExited, .inVisibleRect]
            host.view.addTrackingArea(NSTrackingArea(rect: .zero, options: options, owner: self, userInfo: nil))
        }

        func sync(anchorView: NSView, content: Content) {
            let shouldShow = self.popoverRequested.wrappedValue && !self.suppressAutoOpen.wrappedValue
            if let hostingController {
                hostingController.rootView = content
            } else {
                guard shouldShow else { return }
                self.preparePanel(content: content)
            }
            self.anchorView = anchorView
            self.hostWindow = anchorView.window

            if !self.isPinned {
                self.isSuspendedForOverride = false
            }

            if shouldShow {
                guard !self.isSuspendedForOverride else { return }
                self.cancelPendingClose()
                self.showOrUpdate()
                return
            }

            if self.suppressAutoOpen.wrappedValue {
                self.closeNow()
            } else {
                self.evaluateAndCloseIfNeeded()
            }
        }

        private func showOrUpdate() {
            guard let anchorView, let hostWindow, let hostingController else { return }
            if self.panel.appearance !== hostWindow.effectiveAppearance {
                self.panel.appearance = hostWindow.effectiveAppearance
                hostingController.view.appearance = hostWindow.effectiveAppearance
            }
            let fitting = hostingController.view.fittingSize
            guard let anchorContext = PanelAnchorContext.resolve(for: anchorView) else { return }
            guard let placement = anchorContext.sideAttachedPlacement(
                contentSize: fitting,
                preferredWidth: self.width,
                lockedWidth: self.lockedPanelWidth,
                maximumWidth: self.maxWidth,
                maximumHeight: self.maxHeight,
                screenPadding: 6,
                edgeOverlap: self.edgeOverlap,
                preferredAttachmentSide: self.attachmentSide)
            else {
                return
            }

            if let attachmentSide = placement.attachmentSide {
                self.attachmentSide = attachmentSide
            }

            let needsLayout = self.panel.frame != placement.frame
            if needsLayout {
                self.panel.setFrame(placement.frame, display: true)
            }
            guard self.ensureExclusiveVisibility() else {
                self.closeNow()
                return
            }

            if needsLayout || !self.panel.isVisible {
                ScrollIndicatorPolicy.suppressRecursively(in: self.panel.contentView)
            }
            if !self.panel.isVisible {
                self.panel.orderFront(nil)
            }
            if self.lockedPanelWidth == nil {
                self.lockedPanelWidth = placement.frame.width
            }
            self.reportVisibility(true)
            self.startLocalMouseMonitorIfNeeded()
        }

        private func evaluateAndCloseIfNeeded() {
            guard self.panel.isVisible else {
                self.cancelPendingClose()
                self.stopLocalMouseMonitor()
                if SideAttachedPopoverRegistry.activeCoordinator === self {
                    SideAttachedPopoverRegistry.activeCoordinator = nil
                    SideAttachedPopoverRegistry.schedulePinnedRestoreIfNeeded()
                }
                return
            }
            if self.isPinned {
                self.cancelPendingClose()
                return
            }
            if self.panelHovering {
                self.cancelPendingClose()
                return
            }
            let mouse = NSEvent.mouseLocation
            if self.isMouseInActiveArea(mouse) {
                self.cancelPendingClose()
                return
            }
            self.scheduleClose()
        }

        func closeNow(restorePinned: Bool = true) {
            guard self.hostingController != nil else { return }
            self.cancelPendingClose()
            self.stopLocalMouseMonitor()
            self.lockedPanelWidth = nil
            if self.panel.isVisible {
                self.panel.orderOut(nil)
            }
            self.panelHovering = false
            self.reportVisibility(false)
            if SideAttachedPopoverRegistry.activeCoordinator === self {
                SideAttachedPopoverRegistry.activeCoordinator = nil
            }
            if SideAttachedPopoverRegistry.pinnedCoordinator === self {
                SideAttachedPopoverRegistry.pinnedCoordinator = nil
            }
            if restorePinned {
                SideAttachedPopoverRegistry.schedulePinnedRestoreIfNeeded()
            }
        }

        private func reportVisibility(_ visible: Bool) {
            guard self.reportedVisible != visible else { return }
            self.reportedVisible = visible
            guard let onVisibilityChanged else { return }
            DispatchQueue.main.async {
                onVisibilityChanged(visible)
            }
        }

        private func ensureExclusiveVisibility() -> Bool {
            SideAttachedPopoverRegistry.cancelPendingPinnedRestore()

            if let active = SideAttachedPopoverRegistry.activeCoordinator, active !== self {
                if active.isPinned && !self.isPinned {
                    active.suspendForOverride()
                } else {
                    active.deactivateAndClose()
                }
            }
            if self.isPinned {
                SideAttachedPopoverRegistry.pinnedCoordinator = self
            }
            SideAttachedPopoverRegistry.activeCoordinator = self
            return true
        }

        func deactivateAndClose() {
            self.anchorHovered.wrappedValue = false
            self.popoverRequested.wrappedValue = false
            self.closeNow(restorePinned: false)
        }

        func suspendForOverride() {
            self.cancelPendingClose()
            self.stopLocalMouseMonitor()
            self.isSuspendedForOverride = true
            if self.panel.isVisible {
                self.panel.orderOut(nil)
            }
            self.panelHovering = false
            if SideAttachedPopoverRegistry.activeCoordinator === self {
                SideAttachedPopoverRegistry.activeCoordinator = nil
            }
        }

        func restoreIfPinned() {
            guard self.isPinned else { return }
            guard self.popoverRequested.wrappedValue else { return }
            guard !self.suppressAutoOpen.wrappedValue else { return }
            self.isSuspendedForOverride = false
            self.showOrUpdate()
        }

        private func scheduleClose() {
            guard self.closeWorkItem == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.closeWorkItem = nil

                guard self.panel.isVisible else { return }
                if self.panelHovering {
                    return
                }

                let mouse = NSEvent.mouseLocation
                if self.isMouseInActiveArea(mouse) {
                    return
                }

                self.closeNow()
            }
            self.closeWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + self.closeDebounce, execute: work)
        }

        private func cancelPendingClose() {
            self.closeWorkItem?.cancel()
            self.closeWorkItem = nil
        }

        private func startLocalMouseMonitorIfNeeded() {
            guard self.localMouseMonitor == nil else { return }
            self.localMouseMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged])
            { [weak self] event in
                self?.evaluateAndCloseIfNeeded()
                return event
            }
        }

        private func stopLocalMouseMonitor() {
            guard let localMouseMonitor else { return }
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }

        private func isMouseInActiveArea(_ point: NSPoint) -> Bool {
            guard let rects = activityRects() else { return false }
            return rects.trigger.contains(point) || rects.panel.contains(point) || rects.bridge.contains(point)
        }

        private func activityRects() -> (trigger: NSRect, panel: NSRect, bridge: NSRect)? {
            guard self.panel.isVisible else { return nil }
            guard let anchorView, let hostWindow else { return nil }

            let triggerRectInWindow = anchorView.convert(anchorView.bounds, to: nil)
            let triggerRect = hostWindow.convertToScreen(triggerRectInWindow)
            let panelRect = self.panel.frame

            let bridgeMinY = min(triggerRect.minY - self.bridgeVerticalPadding, panelRect.minY)
            let bridgeMaxY = max(triggerRect.maxY + self.bridgeVerticalPadding, panelRect.maxY)
            let bridgeHeight = max(0, bridgeMaxY - bridgeMinY)

            let bridgeRect: NSRect
            switch self.attachmentSide {
            case .right:
                let bridgeX = triggerRect.maxX
                let bridgeWidth = max(0, panelRect.minX - triggerRect.maxX)
                bridgeRect = NSRect(x: bridgeX, y: bridgeMinY, width: bridgeWidth, height: bridgeHeight)
            case .left:
                let bridgeX = panelRect.maxX
                let bridgeWidth = max(0, triggerRect.minX - panelRect.maxX)
                bridgeRect = NSRect(x: bridgeX, y: bridgeMinY, width: bridgeWidth, height: bridgeHeight)
            }

            return (triggerRect, panelRect, bridgeRect)
        }

        @objc(mouseEntered:)
        func mouseEntered(_ event: NSEvent) {
            self.panelHovering = true
            self.cancelPendingClose()
        }

        @objc(mouseExited:)
        func mouseExited(_ event: NSEvent) {
            self.panelHovering = false
            self.evaluateAndCloseIfNeeded()
        }
    }
}

@MainActor
private final class SideAttachedMenuPanel: NSPanel {
    override var canBecomeKey: Bool {
        false
    }

    override var canBecomeMain: Bool {
        false
    }
}
