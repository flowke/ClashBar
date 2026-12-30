import SwiftUI

struct MenuBarServiceStatusTabView: TranslatingView {
    @ObservedObject var appViewModel: AppViewModel
    @ObservedObject var model: ServiceStatusViewModel
    @State private var isAddingService = false
    @State private var lastCopy: (service: ServiceEndpoint, time: Date)?

    private var chinese: Bool { self.appViewModel.uiLanguage == .zhHans }
    private var isRemote: Bool { self.appViewModel.isRemoteTarget }

    private func text(_ zh: String, _ en: String) -> String {
        self.chinese ? zh : en
    }

    private var monitorID: String {
        [
            self.appViewModel.controller,
            self.appViewModel.controllerSecret ?? "",
            String(self.appViewModel.isRemoteTarget),
            String(self.appViewModel.isRuntimeRunning),
            String(self.appViewModel.isDashboardPresented),
        ].joined(separator: "|")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: T.space4) {
            self.header

            if self.isAddingService {
                MenuBarServiceAddressEditor(
                    chinese: self.chinese,
                    isChecking: self.model.isRunning,
                    save: { try self.model.add(url: $0) },
                    dismiss: { self.isAddingService = false })
            }

            if self.model.hasStaleResults {
                Label(
                    self.model.routingVerificationFailed
                        ? self.text(
                            "无法核对线路配置，旧结果需要重新检测。",
                            "Unable to verify routing. Check again to refresh results.")
                        : self.text(
                            "线路或网络已变更，旧结果需要重新检测。",
                            "Routing or network changed. Check again to refresh results."),
                    systemImage: "exclamationmark.circle")
                    .font(.app(size: T.FontSize.caption))
                    .foregroundStyle(self.nativeWarning)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if self.isRemote {
                Label(
                    self.text(
                        "远程核心无法从本机测量实际线路和直连结果。",
                        "The remote core's actual route and DIRECT path cannot be measured from this Mac."),
                    systemImage: "info.circle")
                    .font(.app(size: T.FontSize.caption))
                    .foregroundStyle(self.nativeSecondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, T.space2)
            }

            self.columnHeadings
            VStack(spacing: 0) {
                ForEach(self.model.services) { service in
                    self.serviceRow(service)
                    Rectangle()
                        .fill(self.nativeSeparator.opacity(0.55))
                        .frame(height: T.stroke)
                }
            }
            .accessibilityElement(children: .contain)

            Text(self.model.isRunning
                 ? self.text(
                     "有响应不一定代表服务可正常使用；取消后可再次检测。",
                     "A response does not guarantee full service availability. You can check again after canceling.")
                 : self.text(
                     "HTTP 403 / 429 会显示为访问受限。",
                     "HTTP 403 / 429 responses are shown as restricted."))
                .font(.app(size: T.FontSize.caption))
                .foregroundStyle(self.nativeTertiaryLabel)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, T.space2)
        }
        .padding(.horizontal, T.space8)
        .padding(.bottom, T.space4)
        .onAppear { self.model.observe(app: self.appViewModel) }
        .task(id: self.lastCopy?.time) {
            guard self.lastCopy != nil else { return }
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            self.lastCopy = nil
        }
        .task(id: self.monitorID) {
            guard !self.appViewModel.isRemoteTarget, self.appViewModel.isRuntimeRunning else { return }
            let client = MihomoAPIService(
                controller: self.appViewModel.controller,
                secret: self.appViewModel.controllerSecret)
            await self.model.monitor(client: client)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: T.space4) {
            VStack(alignment: .leading, spacing: T.space2) {
                Text(self.summaryTitle)
                    .font(.app(size: T.FontSize.callout, weight: .semibold))
                    .foregroundStyle(self.nativePrimaryLabel)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(self.summaryDetail)
                    .font(.app(size: T.FontSize.caption))
                    .foregroundStyle(self.nativeSecondaryLabel)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                self.isAddingService = true
            } label: {
                Label(self.text("新增", "Add"), systemImage: "plus")
                    .font(.app(size: T.FontSize.caption, weight: .semibold))
                    .lineLimit(1)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(self.isAddingService || self.model.isRunning)
            .help(self.text("新增检测服务", "Add a service to check"))
            .accessibilityLabel(self.text("新增检测服务", "Add a service to check"))

            Button {
                if self.model.isRunning {
                    self.model.cancel()
                } else {
                    self.startCheck()
                }
            } label: {
                Label(
                    self.model.isRunning ? self.text("取消", "Cancel") : self.text("检测全部", "Check All"),
                    systemImage: self.model.isRunning ? "xmark" : "arrow.clockwise")
                    .font(.app(size: T.FontSize.caption, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(self.model.isCancelling || self.isRemote)
            .help(self.model.isRunning
                  ? self.text("取消检测", "Cancel check")
                  : self.text("检测全部服务", "Check all services"))
            .accessibilityLabel(self.model.isRunning
                                ? self.text("取消检测", "Cancel check")
                                : self.text("检测全部服务", "Check all services"))
        }
    }

    private var summaryTitle: String {
        if self.model.isRunning {
            return self.text(
                "\(self.model.services.count) 项 · 检测中",
                "\(self.model.services.count) services · Checking")
        }
        if self.model.hasStaleResults {
            return self.model.routingVerificationFailed
                ? self.text("线路待核对", "Route Unverified")
                : self.text("线路已变更", "Route Changed")
        }
        return self.model.lastRunCompleted
            ? self.text(
                "\(self.model.services.count) 项 · 已完成",
                "\(self.model.services.count) services · Checked")
            : self.text(
                "\(self.model.services.count) 项 · 待检测",
                "\(self.model.services.count) services · Ready")
    }

    private var summaryDetail: String {
        if self.model.isRunning {
            return self.text(
                "已完成 \(self.model.completedCount) / \(self.model.services.count)",
                "\(self.model.completedCount) / \(self.model.services.count) complete")
        }
        guard let lastCheckedAt = self.model.lastCheckedAt else {
            return self.isRemote ? self.text("远程核心", "Remote core") : self.modeDescription
        }
        return self.text(
            "上次 \(lastCheckedAt.formatted(date: .omitted, time: .shortened))",
            "Last \(lastCheckedAt.formatted(date: .omitted, time: .shortened))")
    }

    private var modeDescription: String {
        let mode: String
        switch self.appViewModel.currentMode {
        case .rule: mode = self.text("规则", "Rule")
        case .global: mode = self.text("全局", "Global")
        case .direct: mode = self.text("直连", "Direct")
        }
        return self.text("当前模式：\(mode)", "Mode: \(mode)")
    }

    private var columnHeadings: some View {
        HStack(spacing: T.space4) {
            Text(self.text("服务", "Service"))
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(self.text("当前线路", "Current"))
                .frame(width: 92, alignment: .leading)
            Text(self.text("直连", "Direct"))
                .frame(width: 78, alignment: .leading)
        }
        .font(.app(size: T.FontSize.caption, weight: .medium))
        .foregroundStyle(self.nativeTertiaryLabel)
        .padding(.top, T.space2)
        .padding(.bottom, T.space2)
        .overlay(alignment: .bottom) {
            Rectangle().fill(self.nativeSeparator.opacity(0.65)).frame(height: T.stroke)
        }
    }

    private func serviceRow(_ service: ServiceEndpoint) -> some View {
        let row = self.model.results[service.id] ?? ServiceStatusRow()
        let symbol: String
        switch service.id {
        case "builtin.youtube": symbol = "play.rectangle"
        case "builtin.github": symbol = "chevron.left.forwardslash.chevron.right"
        default: symbol = "globe"
        }

        return HStack(spacing: T.space4) {
            HStack(spacing: T.space2) {
                Image(systemName: symbol)
                    .font(.app(size: T.FontSize.caption))
                    .foregroundStyle(self.nativeTertiaryLabel)
                    .frame(width: 14)
                    .accessibilityHidden(true)
                Text(service.name)
                    .font(.app(size: T.FontSize.caption, weight: .medium))
                    .foregroundStyle(self.nativePrimaryLabel)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(service.name)
                    .accessibilityLabel(self.accessibilityText(service: service, row: row))
                Spacer(minLength: 0)
                self.copyURLButton(for: service)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            self.measurementCell(row.current, kind: .current)
                .frame(width: 92, alignment: .leading)
                .accessibilityHidden(true)
            self.measurementCell(row.direct, kind: .direct)
                .frame(width: 78, alignment: .leading)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 42)
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
    }

    private func copyURLButton(for service: ServiceEndpoint) -> some View {
        let copied = self.lastCopy?.service == service
        let title = copied ? self.text("已复制", "Copied") : self.text("复制测试网址", "Copy test URL")
        return self.compactAsyncIconButton(
            symbol: copied ? "checkmark.circle.fill" : "doc.on.doc",
            label: "\(title)  \(service.url)",
            tint: copied ? self.nativePositive : self.nativePrimaryLabel,
            baseTint: copied ? self.nativePositive : self.nativeSecondaryLabel,
            fontSize: T.FontSize.subheadline)
        {
            if self.appViewModel.copyTextToPasteboard(service.url) {
                self.lastCopy = (service, Date())
            }
        }
        .fixedSize()
    }

    private func measurementCell(_ result: ServiceProbeResult, kind: ServiceProbeKind) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: T.space2) {
                if result.state == .checking {
                    ProgressView().controlSize(.mini).scaleEffect(0.7).frame(width: 8, height: 8)
                } else {
                    Circle().fill(self.statusColor(result)).frame(width: 6, height: 6)
                }
                Text(result.isStale ? self.text("重测", "Retry") : self.statusTitle(result.state))
                    .font(.app(size: T.FontSize.caption, weight: .medium))
                    .foregroundStyle(self.statusColor(result))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Text(self.elapsedText(result))
                    .font(.app(size: T.FontSize.caption))
                    .monospacedDigit()
                    .foregroundStyle(self.nativeTertiaryLabel)
                    .fixedSize()
            }
            Text(self.routeText(result, kind: kind))
                .font(.app(size: T.FontSize.caption))
                .foregroundStyle(self.nativeSecondaryLabel)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .help(self.routeText(result, kind: kind))
        }
        .accessibilityElement(children: .combine)
    }

    private func routeText(_ result: ServiceProbeResult, kind: ServiceProbeKind) -> String {
        if result.isStale, let route = result.routeDescription {
            return self.text("上次：\(route)", "Prev: \(route)")
        }
        if kind == .direct { return "DIRECT" }
        if let route = result.routeDescription { return route }
        switch result.state {
        case .pending, .checking, .cancelled: return self.text("当前实际线路", "Actual route")
        default: return self.text("线路未确认", "Route unknown")
        }
    }

    private func elapsedText(_ result: ServiceProbeResult) -> String {
        guard let duration = result.elapsed, !result.isStale || result.checkedAt != nil else { return "—" }
        return duration >= 1 ? String(format: "%.1f s", duration) : "\(Int((duration * 1000).rounded())) ms"
    }

    private func statusTitle(_ state: ServiceProbeState) -> String {
        switch state {
        case .pending: self.text("待测", "Ready")
        case .checking: self.text("检测中", "Checking")
        case .reachable: self.text("可达", "Reachable")
        case .restricted: self.text("受限", "Restricted")
        case .httpError: "HTTP"
        case .timedOut: self.text("超时", "Timeout")
        case .connectionFailed: self.text("失败", "Failed")
        case .tlsFailed: "TLS"
        case .cancelled: self.text("已取消", "Canceled")
        case .unavailable: self.text("不可用", "Unavailable")
        }
    }

    private func statusColor(_ result: ServiceProbeResult) -> Color {
        if result.isStale { return self.nativeWarning }
        return switch result.state {
        case .reachable: self.nativePositive
        case .restricted, .httpError: self.nativeWarning
        case .timedOut, .connectionFailed, .tlsFailed: self.nativeCritical
        default: self.nativeTertiaryLabel
        }
    }

    private func accessibilityText(service: ServiceEndpoint, row: ServiceStatusRow) -> String {
        let current = "\(self.statusTitle(row.current.state)), \(self.elapsedText(row.current)), " +
            self.routeText(row.current, kind: .current)
        let direct = "\(self.statusTitle(row.direct.state)), \(self.elapsedText(row.direct))"
        return self.text(
            "\(service.name)，当前线路：\(current)；直连：\(direct)",
            "\(service.name), current route: \(current); direct: \(direct)")
    }

    private func startCheck() {
        let client = MihomoAPIService(
            controller: self.appViewModel.controller,
            secret: self.appViewModel.controllerSecret)
        let checker = ServiceStatusChecker(
            client: client,
            binary: self.appViewModel.resolvedMihomoBinaryPath().map { URL(fileURLWithPath: $0) }
                ?? self.appViewModel.workingDirectoryManager.managedMihomoBinaryURL,
            local: !self.appViewModel.isRemoteTarget,
            running: self.appViewModel.isRuntimeRunning)
        self.model.start(
            checker: checker,
            routingClient: !self.appViewModel.isRemoteTarget && self.appViewModel.isRuntimeRunning ? client : nil,
            continuesAfterDashboardCloses: true)
    }
}

private struct MenuBarServiceAddressEditor: View {
    let chinese: Bool
    let isChecking: Bool
    let save: (String) throws -> Void
    let dismiss: () -> Void

    @State private var address = ""
    @State private var errorMessage: String?
    @FocusState private var addressFocused: Bool

    private func text(_ zh: String, _ en: String) -> String { self.chinese ? zh : en }

    var body: some View {
        VStack(alignment: .leading, spacing: T.space4) {
            HStack(spacing: T.space4) {
                TextField(self.text("检测地址", "Service address"), text: self.$address,
                          prompt: Text(verbatim: "example.com"))
                    .textFieldStyle(.roundedBorder)
                    .focused(self.$addressFocused)
                    .onSubmit(self.submit)
                    .onChange(of: self.address) { _ in self.errorMessage = nil }

                Button(self.text("取消", "Cancel"), action: self.dismiss)

                Button(self.text("添加", "Add"), action: self.submit)
                    .buttonStyle(.borderedProminent)
                    .disabled(self.address.trimmed.isEmpty || self.isChecking)
            }
            .controlSize(.small)

            if let errorMessage = self.errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.app(size: T.FontSize.caption))
        .onAppear { self.addressFocused = true }
        .onExitCommand(perform: self.dismiss)
    }

    private func submit() {
        guard !self.isChecking, !self.address.trimmed.isEmpty else { return }
        guard ServiceEndpoint.manualURL(self.address) != nil else {
            self.errorMessage = self.text("请输入有效的域名或 HTTP / HTTPS 网址。", "Enter a valid domain or HTTP/HTTPS URL.")
            return
        }
        do {
            try self.save(self.address)
            self.dismiss()
        } catch {
            self.errorMessage = self.text("无法保存检测服务，请检查本地文件。", "Could not save the service. Check your local files.")
        }
    }
}

private typealias T = MenuBarLayoutTokens
