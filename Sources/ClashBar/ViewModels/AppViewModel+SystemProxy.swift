import Foundation
import ProxyHelperShared

@MainActor
extension AppViewModel {
    var systemProxyToggleTarget: Bool {
        self.systemProxyStatus.needsAttention || !self.isSystemProxyEnabled
    }

    var systemProxyWarningText: String? {
        switch self.systemProxyStatus {
        case .overridden: self.tr("ui.system_proxy.overridden")
        case .unknown: self.tr("ui.system_proxy.unknown")
        case .disabled, .active: nil
        }
    }

    var systemProxyStatusHelp: String {
        guard self.systemProxyStatus.needsAttention else { return self.tr("ui.quick.system_proxy") }
        let expected = self.systemProxyExpectedTarget.flatMap {
            self.buildSystemProxyDisplayString(host: $0.host, ports: $0.ports)
        } ?? "—"
        return self.tr("ui.system_proxy.conflict_help", expected,
                       self.systemProxyActualDisplay ?? self.tr("ui.system_proxy.unavailable"))
    }

    func rememberSystemProxyTarget(host: String, ports: SystemProxyPorts) {
        let target = SystemProxyTarget(host: host, ports: ports)
        self.systemProxyExpectedTarget = target
        self.encodeToDefaults(target, key: self.systemProxyTargetKey)
    }

    func startSystemProxyMonitoring() {
        guard self.systemProxyMonitorTask == nil else { return }
        self.systemProxyMonitor.start { [weak self] in self?.scheduleSystemProxyStatusRefresh() }
        self.systemProxyMonitorTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.checkSystemProxyConfigurationIfNeeded()
                do { try await Task.sleep(nanoseconds: 3_000_000_000) } catch { return }
            }
        }
    }

    func stopSystemProxyMonitoring() {
        self.systemProxyMonitor.stop()
        self.systemProxyMonitorTask?.cancel()
        self.systemProxyMonitorTask = nil
        self.systemProxyDebounceTask?.cancel()
        self.systemProxyDebounceTask = nil
    }

    func scheduleSystemProxyStatusRefresh() {
        self.systemProxyDebounceTask?.cancel()
        self.systemProxyDebounceTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 300_000_000) } catch { return }
            self?.checkSystemProxyConfigurationIfNeeded()
        }
    }

    private func checkSystemProxyConfigurationIfNeeded() {
        guard self.isSystemProxyEnabled, !self.isProxySyncing else { return }
        self.checkSystemProxyConfiguration()
    }

    func checkSystemProxyConfiguration() {
        guard self.isSystemProxyEnabled else { return }
        let previous = self.systemProxyStatus
        do {
            let snapshot = try self.systemProxyService.readSnapshot()
            var displays = snapshot.activeDisplays
            if snapshot.hasAutomaticProxy { displays.append(self.tr("ui.system_proxy.automatic")) }
            let actual = displays.isEmpty ? self.tr("ui.system_proxy.system_disabled") : displays.joined(separator: ", ")
            if self.systemProxyActualDisplay != actual { self.systemProxyActualDisplay = actual }
            if self.systemProxyActiveDisplay != snapshot.activeDisplays.first {
                self.systemProxyActiveDisplay = snapshot.activeDisplays.first
            }
            let status: SystemProxyStatus
            if let target = self.systemProxyExpectedTarget {
                status = snapshot.matches(target) ? .active : .overridden
            } else {
                status = .unknown
            }
            if self.systemProxyStatus != status { self.systemProxyStatus = status }
        } catch {
            if self.systemProxyActualDisplay != nil { self.systemProxyActualDisplay = nil }
            if self.systemProxyStatus != .unknown { self.systemProxyStatus = .unknown }
        }
        if previous != self.systemProxyStatus, self.systemProxyStatus.needsAttention {
            self.appendLog(level: "warning", message: self.systemProxyStatusHelp)
        }
    }

    /// Re-check immediately before any automatic write, even when the UI still looks healthy.
    func systemProxyStillMatchesExpectedTarget() -> Bool {
        guard let target = self.systemProxyExpectedTarget,
              let snapshot = try? self.systemProxyService.readSnapshot() else { return false }
        return snapshot.matches(target)
    }

    static let defaultSystemProxyExceptions: [String] = [
        "::1",
        "*.local",
        "<local>",
        "localhost",
        "127.0.0.1",
        "192.168.0.0/16",
        "10.0.0.0/8",
        "172.16.0.0/12",
    ]

    var hasPendingSystemProxyExceptionsChanges: Bool {
        self.currentSystemProxyExceptionValues() != self.lastSavedSystemProxyExceptions
    }

    var canAddSystemProxyException: Bool {
        self.systemProxyNewException.trimmedNonEmpty != nil
    }

    func addSystemProxyExceptionDraft() {
        guard let value = self.systemProxyNewException.trimmedNonEmpty else { return }
        let existing = Set(self.currentSystemProxyExceptionValues().map { $0.lowercased() })
        guard !existing.contains(value.lowercased()) else {
            self.systemProxyNewException = ""
            return
        }

        self.systemProxyExceptions.append(EditableSystemProxyException(value: value))
        self.systemProxyNewException = ""
    }

    func removeSystemProxyExceptionDraft(id: EditableSystemProxyException.ID) {
        self.systemProxyExceptions.removeAll { $0.id == id }
    }

    func replaceSystemProxyExceptionsDraft(with values: [String]) {
        self.systemProxyExceptions = self.systemProxyExceptionRows(from: values)
        self.systemProxyNewException = ""
    }

    func restoreDefaultSystemProxyExceptionsDraft() {
        self.replaceSystemProxyExceptionsDraft(with: Self.defaultSystemProxyExceptions)
    }

    func saveSystemProxyExceptions() async {
        let normalized = self.currentSystemProxyExceptionValues()
        self.replaceSystemProxyExceptionsDraft(with: normalized)

        let success = await self.runSystemProxySettingsOperation(
            syncingKey: "system-proxy-exceptions",
            successMessage: tr("app.settings.saved.system_proxy_exceptions"))
        {
            try await self.systemProxyService.setExceptionsList(normalized)
        }

        guard success else { return }
        self.lastSavedSystemProxyExceptions = normalized
        self.persistSystemProxyExceptions()
    }

    func refreshSystemProxyExceptionsFromSystemIfPossible(overwriteEmpty: Bool = false) async {
        guard !self.hasPendingSystemProxyExceptionsChanges else { return }

        do {
            let values = try await self.systemProxyService.readExceptionsList()
            let normalized = self.normalizedSystemProxyExceptionValues(values)
            guard overwriteEmpty || !normalized.isEmpty else { return }
            self.replaceSystemProxyExceptionsDraft(with: normalized)
            self.lastSavedSystemProxyExceptions = normalized
            self.persistSystemProxyExceptions()
        } catch {
            return
        }
    }

    func applyCurrentSystemProxyExceptionsIfNeeded() async throws {
        try await self.systemProxyService.setExceptionsList(self.currentSystemProxyExceptionValues())
    }

    var isSystemProxyUsingRemoteCore: Bool {
        guard self.isSystemProxyEnabled,
              let activeDisplay = self.systemProxyActiveDisplay?.trimmedNonEmpty,
              let activeHost = self.controllerHost(from: activeDisplay)?.trimmedNonEmpty
        else {
            return false
        }

        let localHost = self.controllerHost(from: self.localExternalControllerDisplay)?.trimmedNonEmpty ?? "127.0.0.1"
        return self.normalizedSystemProxyComparisonHost(activeHost) != self
            .normalizedSystemProxyComparisonHost(localHost)
    }

    func clearSystemProxyOpenFailureHint() {
        self.systemProxyOpenFailureHint = nil
    }

    func updateSystemProxyOpenFailureHint(for error: Error) {
        self.systemProxyOpenFailureHint = self.systemProxyFailureHintMessage(for: error)
    }

    func updateSystemProxyOpenFailureHint(for reason: SystemProxyHelperFailureReason) {
        self.systemProxyOpenFailureHint = self.systemProxyFailureReasonMessage(for: reason)
    }

    var hasSystemProxyOpenIntent: Bool {
        self.isSystemProxyEnabled
            || self.autoStartSystemProxyEnabled
            || self.systemProxyEnableIntentInFlight
            || (self.pendingCoreFeatureRecoveryState?.systemProxyEnabled ?? false)
            || self.defaults.bool(forKey: self.systemProxyEnabledOnQuitKey)
    }

    func resetSystemProxyObservedState() {
        if !self.isSystemProxyEnabled {
            self.systemProxyStatus = .disabled
            self.systemProxyActualDisplay = nil
            self.systemProxyActiveDisplay = nil
        }
    }

    private func applyHelperHealthSnapshot(_ snapshot: SystemProxyHelperHealthSnapshot) {
        let previousReason = self.systemProxyHelperFailureReason
        let previousMessage = self.systemProxyHelperFailureMessage

        if self.systemProxyHelperInstalled != snapshot.helperInstalled {
            self.systemProxyHelperInstalled = snapshot.helperInstalled
        }
        if self.systemProxyHelperProcessRunning != snapshot.processRunning {
            self.systemProxyHelperProcessRunning = snapshot.processRunning
        }
        if self.systemProxyHelperInstalledVersion != snapshot.installedVersion {
            self.systemProxyHelperInstalledVersion = snapshot.installedVersion
        }
        if self.systemProxyHelperExpectedVersion != snapshot.expectedVersion {
            self.systemProxyHelperExpectedVersion = snapshot.expectedVersion
        }
        if previousReason != snapshot.failureReason { self.systemProxyHelperFailureReason = snapshot.failureReason }
        if previousMessage != snapshot.rawMessage { self.systemProxyHelperFailureMessage = snapshot.rawMessage }

        guard let failureReason = snapshot.failureReason else { return }

        if snapshot.rawMessage != previousMessage || failureReason != previousReason {
            let message = snapshot.rawMessage ?? self.systemProxyFailureReasonMessage(for: failureReason)
            appendLog(level: "error", message: tr("log.system_proxy.helper_failed", message))
        }

        if self.hasSystemProxyOpenIntent || self.systemProxyEnableIntentInFlight {
            self.updateSystemProxyOpenFailureHint(for: failureReason)
        }
    }

    func applySystemProxy(enabled: Bool, host: String, ports: SystemProxyPorts) async throws {
        try await self.systemProxyService.apply(enabled: enabled, host: host, ports: ports)
    }

    func readSystemProxyEnabledState() async throws -> Bool {
        try await self.systemProxyService.isEnabled()
    }

    func readSystemProxyActiveDisplay() async throws -> String? {
        try await self.systemProxyService.readActiveDisplay()
    }

    func isSystemProxyConfigured(host: String, ports: SystemProxyPorts) async throws -> Bool {
        try await self.systemProxyService.isConfigured(host: host, ports: ports)
    }

    func refreshSystemProxyHelperStatus(always: Bool = false) async {
        guard always || self.hasSystemProxyOpenIntent else {
            self.resetSystemProxyObservedState()
            return
        }
        let snapshot = await self.systemProxyService.readHelperHealthSnapshot()
        self.applyHelperHealthSnapshot(snapshot)
    }

    func installOrUpdateSystemProxyHelper() async {
        guard !self.systemProxyHelperInstallInFlight else { return }

        self.systemProxyHelperInstallInFlight = true
        self.systemProxyHelperInstallMessage = nil
        self.systemProxyHelperInstallMessageIsError = false
        defer { self.systemProxyHelperInstallInFlight = false }

        do {
            try await self.systemProxyService.installOrUpdateHelper()
            await self.refreshSystemProxyHelperStatus(always: true)
            self.systemProxyHelperInstallMessage = self.tr(
                "ui.settings.helper_install_success",
                self.systemProxyHelperExpectedVersion)
        } catch {
            self.systemProxyHelperInstallMessage = self.tr(
                "ui.settings.helper_install_failed",
                self.systemProxyErrorMessage(error))
            self.systemProxyHelperInstallMessageIsError = true
            await self.refreshSystemProxyHelperStatus(always: true)
        }
    }

    func refreshSystemProxyHelperRuntimeSnapshot() async {
        await self.refreshSystemProxyHelperStatus()
    }

    func handleApplicationDidBecomeActive() {
        self.scheduleSystemProxyStatusRefresh()
        self.refreshLaunchAtLoginStatus()
        self.handleSSIDStrategyAppDidBecomeActive()
        guard !self.isRemoteTarget, self.hasSystemProxyOpenIntent else { return }

        Task { [weak self] in
            guard let self else { return }
            await self.refreshSystemProxyHelperStatus()
            if self.isSystemProxyEnabled {
                await self.refreshSystemProxyStatus()
            }
        }
    }

    func systemProxyPorts(from config: ConfigSnapshot) -> SystemProxyPorts {
        if !self.isRemoteTarget, let configured = try? self.resolvedProxyPorts() {
            return Self.resolveSystemProxyPorts(
                mixedPort: configured.mixedPort,
                httpPort: configured.port,
                socksPort: configured.socksPort)
        }
        return Self.resolveSystemProxyPorts(
            mixedPort: config.mixedPort,
            httpPort: config.port,
            socksPort: config.socksPort)
    }

    func currentSystemProxyPortsFromState() -> SystemProxyPorts {
        Self.resolveSystemProxyPorts(
            mixedPort: mixedPort,
            httpPort: port,
            socksPort: socksPort)
    }

    static func resolveSystemProxyPorts(mixedPort: Int?, httpPort: Int?, socksPort: Int?) -> SystemProxyPorts {
        func normalizedPort(_ value: Int?) -> Int? {
            guard let value, (1...65535).contains(value) else { return nil }
            return value
        }
        if let mixed = normalizedPort(mixedPort) {
            return SystemProxyPorts(httpPort: mixed, httpsPort: mixed, socksPort: mixed)
        }
        let resolvedHTTPPort = normalizedPort(httpPort)
        return SystemProxyPorts(
            httpPort: resolvedHTTPPort,
            httpsPort: resolvedHTTPPort,
            socksPort: normalizedPort(socksPort))
    }

    func resolveSystemProxyTargetFromRuntimeConfig() async throws -> (host: String, ports: SystemProxyPorts) {
        let config = try await fetchRuntimeConfigSnapshot()
        let ports = self.systemProxyPorts(from: config)
        guard ports.hasEnabledPort else {
            throw SystemProxyServiceError.invalidPort
        }
        return (host: controllerHost(), ports: ports)
    }

    func ensureSystemProxyConsistencyOnFirstLaunchIfNeeded() async {
        guard !didCheckSystemProxyConsistencyOnLaunch else { return }
        guard isRuntimeRunning else { return }
        guard self.hasSystemProxyOpenIntent else {
            self.resetSystemProxyObservedState()
            didCheckSystemProxyConsistencyOnLaunch = true
            return
        }
        guard isSystemProxyEnabled else {
            didCheckSystemProxyConsistencyOnLaunch = true
            return
        }

        // Observe startup discrepancies. Only an explicit user action repairs a conflict.
        self.checkSystemProxyConfiguration()
        self.didCheckSystemProxyConsistencyOnLaunch = true
    }

    func scheduleSystemProxyStartupPostflight(
        refreshStatusBeforeOverlay: Bool,
        refreshStatusAfterBootstrap: Bool)
    {
        guard self.hasSystemProxyOpenIntent else {
            self.resetSystemProxyObservedState()
            return
        }
        let shouldRefreshStatus = refreshStatusBeforeOverlay || refreshStatusAfterBootstrap
        let shouldCheckConsistency = !didCheckSystemProxyConsistencyOnLaunch
        guard shouldRefreshStatus || shouldCheckConsistency else { return }

        Task { [weak self] in
            guard let self else { return }

            if shouldRefreshStatus {
                await self.refreshSystemProxyStatus()
            }

            if shouldCheckConsistency {
                await self.ensureSystemProxyConsistencyOnFirstLaunchIfNeeded()
                if shouldRefreshStatus {
                    await self.refreshSystemProxyStatus()
                }
            }
        }
    }

    func systemProxyErrorMessage(_ error: Error) -> String {
        guard let serviceError = error as? SystemProxyServiceError else { return error.localizedDescription }
        switch serviceError {
        case .configurationUnavailable: return tr("ui.system_proxy.unavailable")
        case .invalidHost: return tr("app.system_proxy.error.invalid_host")
        case .invalidPort: return tr("app.system_proxy.error.invalid_port")
        case .helperNotBundled: return tr("app.system_proxy.error.helper_not_bundled")
        case .helperRequiresInstallToApplications: return tr("app.system_proxy.error.helper_install_location")
        case .helperStartTimedOut: return tr("app.system_proxy.error.helper_start_timed_out")
        case .helperAuthorizationCancelled: return tr("app.system_proxy.error.helper_authorization_cancelled")
        case .helperNotRegistered: return tr("app.system_proxy.error.helper_not_registered")
        case let .helperNeedsUpdate(installed, expected):
            return tr("app.system_proxy.error.helper_needs_update", installed, expected)
        case let .helperInstallFailed(message): return tr("app.system_proxy.error.helper_install_failed", message)
        case let .helperConnectionFailed(message): return tr("app.system_proxy.error.helper_connection_failed", message)
        case let .helperOperationFailed(message): return tr("app.system_proxy.error.helper_operation_failed", message)
        }
    }

    func systemProxyFailureHintMessage(for error: Error) -> String {
        guard let serviceError = error as? SystemProxyServiceError else { return tr("app.system_proxy.alert.unknown") }
        switch serviceError {
        case .configurationUnavailable: return tr("ui.system_proxy.unavailable")
        case .invalidHost: return tr("app.system_proxy.alert.invalid_host")
        case .invalidPort: return tr("app.system_proxy.alert.invalid_port")
        case .helperNotBundled: return tr("app.system_proxy.alert.helper_not_bundled")
        case .helperRequiresInstallToApplications: return tr("app.system_proxy.alert.helper_install_location")
        case .helperNotRegistered: return tr("app.system_proxy.alert.helper_not_registered")
        case .helperNeedsUpdate: return tr("app.system_proxy.alert.helper_needs_update")
        case .helperStartTimedOut: return tr("app.system_proxy.alert.helper_start_timed_out")
        case .helperAuthorizationCancelled: return tr("app.system_proxy.alert.helper_authorization_cancelled")
        case .helperInstallFailed: return tr("app.system_proxy.alert.helper_install_failed")
        case .helperConnectionFailed: return tr("app.system_proxy.alert.helper_connection_failed")
        case .helperOperationFailed: return tr("app.system_proxy.alert.helper_operation_failed")
        }
    }

    private func systemProxyFailureReasonMessage(for reason: SystemProxyHelperFailureReason) -> String {
        switch reason {
        case .helperNotRegistered: tr("app.system_proxy.alert.helper_not_registered")
        case .helperNeedsUpdate: tr("app.system_proxy.alert.helper_needs_update")
        case .helperStartTimedOut: tr("app.system_proxy.alert.helper_start_timed_out")
        case .helperConnectionFailed: tr("app.system_proxy.alert.helper_connection_failed")
        case .helperOperationFailed: tr("app.system_proxy.alert.helper_operation_failed")
        case .appNotInApplications: tr("app.system_proxy.alert.helper_install_location")
        case .helperNotBundled: tr("app.system_proxy.alert.helper_not_bundled")
        case .helperAuthorizationCancelled: tr("app.system_proxy.alert.helper_authorization_cancelled")
        case .helperInstallFailed: tr("app.system_proxy.alert.helper_install_failed")
        case .unknown: tr("app.system_proxy.alert.unknown")
        }
    }

    private func normalizedSystemProxyComparisonHost(_ host: String) -> String {
        switch host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "localhost", "127.0.0.1", "0.0.0.0", "::1", "::", "0:0:0:0:0:0:0:0":
            "loopback"
        default:
            host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
    }

    func normalizedSystemProxyExceptionValues(_ values: [String]) -> [String] {
        var result: [String] = []
        var seen: Set<String> = []

        for value in values {
            let trimmed = value.trimmed
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            guard seen.insert(key).inserted else { continue }
            result.append(trimmed)
        }

        return result
    }

    func currentSystemProxyExceptionValues() -> [String] {
        self.normalizedSystemProxyExceptionValues(self.systemProxyExceptions.map(\.value))
    }

    private func systemProxyExceptionRows(from values: [String]) -> [EditableSystemProxyException] {
        self.normalizedSystemProxyExceptionValues(values).map { EditableSystemProxyException(value: $0) }
    }

    @discardableResult
    private func runSystemProxySettingsOperation(
        syncingKey: String,
        successMessage: String,
        operation: () async throws -> Void) async -> Bool
    {
        self.settingsFeedbackClearTask?.cancel()
        self.settingsFeedbackClearTask = nil
        self.settingsSyncingKey = syncingKey
        self.settingsErrorMessage = nil
        self.settingsSavedMessage = nil
        defer { self.settingsSyncingKey = nil }

        do {
            try await operation()
            self.settingsSavedMessage = successMessage
            self.scheduleSettingsFeedbackAutoClearIfNeeded(message: successMessage)
            await self.refreshSystemProxyHelperStatus()
            if self.hasSystemProxyOpenIntent {
                await self.refreshSystemProxyStatus()
            }
            return true
        } catch {
            self.settingsErrorMessage = tr(
                "app.settings.error.save_failed",
                tr("ui.section.system_proxy_exceptions"),
                self.systemProxyErrorMessage(error))
            self.settingsSavedMessage = nil
            await self.refreshSystemProxyHelperStatus()
            return false
        }
    }
}
