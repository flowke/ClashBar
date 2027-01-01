import AppKit
import Foundation

@MainActor
extension AppViewModel {
    private struct CoreBootstrapOptions {
        let overlaySyncingKey: String
        let providerTrigger: ProviderRefreshTrigger
        let refreshProxyGroupsAfterBootstrap: Bool
        let refreshSystemProxyBeforeOverlay: Bool
        let refreshSystemProxyAfterBootstrap: Bool
        let autoTestGroupLatencies: Bool
    }

    private enum CoreTransitionKind {
        case stop
        case restart
    }

    func startCore(trigger: StartTrigger = .manual) async {
        guard !self.isRemoteTarget else { return }
        guard !dashboardConfigBusy else { return }
        guard !isCoreActionProcessing, !self.isCoreBootstrapInFlight else { return }
        self.refreshManagedCoreMetadata()
        guard self.isMihomoCoreAvailable else {
            self.statusText = "Stopped"
            self.apiStatus = .unknown
            self.reportCoreStartFailure(
                message: self.tr(
                    "app.core.error.binary_not_found",
                    self.workingDirectoryManager.coreDirectoryURL.path),
                trigger: trigger,
                markFailedOnManual: false)
            return
        }
        if trigger == .manual {
            shouldResumeCoreAfterNetworkRecovery = false
        }
        coreActionState = .starting
        defer { coreActionState = .idle }
        var settingsOverlay = currentEditableSettingsSnapshot()
        settingsOverlay = self.overlayApplyingPendingCoreFeatureRecovery(settingsOverlay)
        preserveLocalSettingsOnNextSync = true
        do {
            guard let configPath = await resolveSelectedConfigPath() else {
                let message = tr("log.start.no_config")
                self.reportCoreStartFailure(message: message, trigger: trigger, markFailedOnManual: false)
                return
            }

            settingsOverlay = try await prepareTunOverlayForCoreStartup(settingsOverlay)

            self.prepareManagedWebUIConfiguration(at: configPath)

            guard await self.validateConfigBeforeCoreLaunch(
                configPath: configPath,
                presentAlert: false) else {
                preserveLocalSettingsOnNextSync = false
                let fileName = URL(fileURLWithPath: configPath).lastPathComponent
                let message = tr("app.config.validation_failed.startup", fileName)
                self.statusItemBanner = StatusItemBanner(
                    symbolName: "exclamationmark.triangle.fill",
                    title: self.tr("app.core.alert.start_failed.title"),
                    primaryDetail: message,
                    secondaryDetail: nil)
                if trigger == .auto {
                    startupErrorMessage = message
                    statusText = "Stopped"
                    apiStatus = .unknown
                } else {
                    statusText = "Failed"
                    apiStatus = .failed
                }
                return
            }

            if trigger == .networkRecovery, !self.canResumeAfterNetworkLoss {
                preserveLocalSettingsOnNextSync = false
                return
            }

            let launchController = applyExternalControllerFromSelectedConfigFile(configPath: configPath)
            statusText = "Starting"
            _ = try await self.processManager.startAsync(configPath: configPath, controller: launchController)
            self.refreshManagedCoreMetadata()

            self.scheduleCoreBootstrap(
                configPath: configPath,
                settingsOverlay: settingsOverlay,
                options: CoreBootstrapOptions(
                    overlaySyncingKey: "start-overlay",
                    providerTrigger: .start,
                    refreshProxyGroupsAfterBootstrap: false,
                    refreshSystemProxyBeforeOverlay: true,
                    refreshSystemProxyAfterBootstrap: false,
                    autoTestGroupLatencies: true))
        } catch {
            preserveLocalSettingsOnNextSync = false
            self.refreshManagedCoreMetadata()
            let message = tr("log.start.failed", self.coreErrorMessage(error))
            self.reportCoreStartFailure(message: message, trigger: trigger, markFailedOnManual: true)
        }
    }

    private func reportCoreStartFailure(message: String, trigger: StartTrigger, markFailedOnManual: Bool) {
        self.appendLog(level: "error", message: message)
        self.statusItemBanner = StatusItemBanner(
            symbolName: "exclamationmark.triangle.fill",
            title: self.tr("app.core.alert.start_failed.title"),
            primaryDetail: message,
            secondaryDetail: nil)
        if trigger == .auto {
            self.startupErrorMessage = message
            self.statusText = "Stopped"
            self.apiStatus = .unknown
        } else if markFailedOnManual {
            self.statusText = "Failed"
            self.apiStatus = .failed
        }
    }

    func stopCore(trigger: StopTrigger = .manual) async {
        guard !self.isRemoteTarget else { return }
        if trigger == .manual, dashboardConfigBusy { return }
        if trigger == .manual {
            shouldResumeCoreAfterNetworkRecovery = false
        }
        guard !isCoreActionProcessing else { return }
        self.cancelCoreBootstrap()
        await self.waitForProxyPortRetryToStop()
        let recoverySnapshotBeforeStop = self.currentCoreFeatureRecoverySnapshot()
        coreActionState = .stopping
        defer { coreActionState = .idle }
        await self.prepareCoreFeatureRecoveryBeforeCoreTransition(
            fallbackRecovery: recoverySnapshotBeforeStop,
            transitionKind: .stop,
            disableRuntimeTunBeforeStop: trigger == .networkLoss)
        self.cancelDeferredEditableSettingsOverlaySync()
        cancelProviderRefresh(reason: "stop requested")
        await self.processManager.stopAsync()
        cancelPolling()
        statusText = "Stopped"
        apiStatus = .unknown
        clearProxyPresentation()
        resetTrafficPresentation()
    }

    func restartCore(trigger: ProviderRefreshTrigger = .restart) async {
        guard !self.isRemoteTarget else { return }
        guard !dashboardConfigBusy else { return }
        guard !isCoreActionProcessing else { return }
        coreActionState = .restarting
        defer { coreActionState = .idle }
        preserveLocalSettingsOnNextSync = true
        cancelProviderRefresh(reason: "restart requested")
        do {
            guard let configPath = await resolveSelectedConfigPath() else {
                self.reportCoreRestartFailure(message: tr("log.start.no_config"))
                return
            }

            self.prepareManagedWebUIConfiguration(at: configPath)

            guard await self.validateConfigBeforeCoreLaunch(configPath: configPath) else {
                preserveLocalSettingsOnNextSync = false
                return
            }

            self.cancelCoreBootstrap()
            await self.waitForProxyPortRetryToStop()
            let launchController = applyExternalControllerFromSelectedConfigFile(configPath: configPath)
            let recoverySnapshotBeforeRestart = self.currentCoreFeatureRecoverySnapshot()
            await self.prepareCoreFeatureRecoveryBeforeCoreTransition(
                fallbackRecovery: recoverySnapshotBeforeRestart,
                transitionKind: .restart,
                disableRuntimeTunBeforeStop: false)
            let settingsOverlay = self.overlayApplyingPendingCoreFeatureRecovery(currentEditableSettingsSnapshot())
            _ = try await self.processManager.restartAsync(configPath: configPath, controller: launchController)
            self.scheduleCoreBootstrap(
                configPath: configPath,
                settingsOverlay: settingsOverlay,
                options: CoreBootstrapOptions(
                    overlaySyncingKey: "restart-overlay",
                    providerTrigger: trigger,
                    refreshProxyGroupsAfterBootstrap: true,
                    refreshSystemProxyBeforeOverlay: false,
                    refreshSystemProxyAfterBootstrap: true,
                    autoTestGroupLatencies: false))
        } catch {
            preserveLocalSettingsOnNextSync = false
            self.reportCoreRestartFailure(message: tr("log.restart.failed", self.coreErrorMessage(error)))
        }
    }

    private func reportCoreRestartFailure(message: String) {
        self.appendLog(level: "error", message: message)
        self.presentCoreFailureAlert(
            title: self.tr("app.core.alert.restart_failed.title"),
            message: message,
            dedupeKey: "core-restart-failed")
    }

    func performPrimaryCoreAction() async {
        guard !isCoreActionProcessing else { return }
        if isRuntimeRunning {
            await self.restartCore()
        } else {
            await self.startCore(trigger: .manual)
        }
    }

    func setUILanguage(_ language: AppLanguage) {
        guard uiLanguage != language else { return }
        uiLanguage = language
        defaults.set(language.rawValue, forKey: uiLanguageKey)
    }

    func setAppearanceMode(_ mode: AppAppearanceMode) {
        guard appearanceMode != mode else { return }
        appearanceMode = mode
        defaults.set(mode.rawValue, forKey: appearanceModeKey)
        self.applyAppAppearance()
    }

    func setAppTheme(_ theme: AppTheme) {
        guard appTheme != theme else { return }
        appTheme = theme
        defaults.set(theme.rawValue, forKey: appThemeKey)
    }

    func quitApp() async {
        self.cancelCoreDownload()
        await self.coreUpgradeTask?.value
        self.prepareForTermination()
        self.isPanelPresented = false
        for window in NSApplication.shared.windows {
            window.orderOut(nil)
        }
        NSApplication.shared.terminate(nil)
    }

    func shutdownForTermination() {
        let ownsProxy = self.isSystemProxyEnabled && self.systemProxyStillMatchesExpectedTarget()
        self.defaults.set(ownsProxy, forKey: self.systemProxyResumeOnLaunchKey)
        self.prepareForTermination()
        if ownsProxy { self.systemProxyService.clearBlocking(timeout: 2.0) }
        if processManager.isRunning {
            self.processManager.stopImmediately()
        }
    }

    func cancelOwnedTasks() {
        self.stopSystemProxyMonitoring()
        self.agentRuleSocket?.stop()
        self.agentRuleSocket = nil
        self.shouldResumeCoreAfterNetworkRecovery = false
        self.stopNetworkReachabilityMonitoring()
        self.stopConfigDirectoryMonitoring()
        self.coreDirectoryMonitor?.cancel()
        self.coreDirectoryMonitor = nil
        self.cancelDeferredEditableSettingsOverlaySync()
        self.cancelProviderRefresh(reason: "quit requested")
        self.cancelPolling()
        self.stopRemoteConfigAutoUpdateTask()
        self.stopRemoteConfigMenuRefreshTimer()
        self.streamCoordinator.cancelAll()
        self.remoteMachineStore.stopPeriodicConnectivityChecks()
        self.ssidStrategyApplyTask?.cancel()
        self.ssidStrategyApplyTask = nil
        self.ssidMonitorService.stop()
        self.trafficDecodeTask?.cancel()
        self.trafficDecodeTask = nil
        self.mihomoLogFlushTask?.cancel()
        self.mihomoLogFlushTask = nil
        self.cancelCoreBootstrap()
        self.startupRefreshTask?.cancel()
        self.startupRefreshTask = nil
        self.autoStartTask?.cancel()
        self.autoStartTask = nil
        self.proxyPortsAutoSaveTask?.cancel()
        self.proxyPortsAutoSaveTask = nil
        self.settingsFeedbackClearTask?.cancel()
        self.settingsFeedbackClearTask = nil
        self.coreReleaseCheckTask?.cancel()
        self.coreReleaseCheckTask = nil
        self.cancelCoreDownload()
        self.coreUpgradeFeedbackClearTask?.cancel()
        self.coreUpgradeFeedbackClearTask = nil
        self.geoUpdateFeedbackClearTask?.cancel()
        self.geoUpdateFeedbackClearTask = nil
    }

    private func prepareForTermination() {
        self.defaults.set(self.isSystemProxyEnabled, forKey: self.systemProxyEnabledOnQuitKey)
        self.cancelOwnedTasks()
        self.flushPendingMihomoLogsIfNeeded()
        self.clashbarLogStore?.flush()
        self.mihomoLogStore?.flush()
    }

    func applyAppAppearance() {
        let app = NSApplication.shared
        switch appearanceMode {
        case .system:
            app.appearance = nil
        case .light:
            app.appearance = NSAppearance(named: .aqua)
        case .dark:
            app.appearance = NSAppearance(named: .darkAqua)
        }
    }

    func normalizeMode(_ raw: String?) -> CoreMode? {
        guard let raw else { return nil }
        return CoreMode(rawValue: raw.lowercased())
    }

    @discardableResult
    func validateConfigBeforeCoreLaunch(configPath: String, presentAlert: Bool = true) async -> Bool {
        guard let details = await self.configValidationFailureDetails(configPath: configPath) else {
            return true
        }

        self.handleConfigValidationFailure(configPath: configPath, details: details, presentAlert: presentAlert)
        return false
    }

    func configValidationFailureDetails(configPath: String) async -> String? {
        do {
            try await self.processManager.validateConfigAsync(configPath: configPath)
            return nil
        } catch {
            let detailsRaw = self.coreErrorMessage(error).trimmingCharacters(in: .whitespacesAndNewlines)
            return detailsRaw.isEmpty ? tr("ui.common.unknown") : detailsRaw
        }
    }

    func handleConfigValidationFailure(configPath: String, details: String, presentAlert: Bool = true) {
        let fileName = URL(fileURLWithPath: configPath).lastPathComponent
        appendLog(level: "error", message: tr("log.config.validate_failed", fileName, details))
        if presentAlert {
            self.presentConfigValidationFailedAlert(fileName: fileName, details: details)
        }
    }

    func restartCoreIfNeededForConfigSwitch(previousPath: String?, nextPath: String?) async {
        guard let nextPath else { return }
        guard previousPath != nextPath else { return }
        guard processManager.isRunning else { return }

        pendingConfigSwitchOverlaySettings = currentEditableSettingsSnapshot()
        preserveLocalSettingsOnNextSync = true
        clearProxyPresentation()
        appendLog(level: "info", message: tr("log.config.changed_restart"))
        cancelProviderRefresh(reason: "config switch requested")
        await self.restartCore(trigger: .configSwitch)
        await applyPendingConfigSwitchSettingsOverlayIfNeeded()
    }

    func refreshProxyGroupsAfterRestart() async {
        for _ in 0..<8 {
            await refreshProxyGroups()
            if apiStatus == .healthy {
                return
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
    }

    func attemptAutoStartIfNeeded() async {
        if didAttemptAutoStart {
            return
        }
        didAttemptAutoStart = true
        await self.startCore(trigger: .auto)
    }

    private func scheduleCoreBootstrap(
        configPath: String,
        settingsOverlay: EditableSettingsSnapshot,
        options: CoreBootstrapOptions)
    {
        self.cancelCoreBootstrap()
        let bootstrapID = UUID()
        self.coreBootstrapID = bootstrapID
        self.isCoreBootstrapInFlight = true
        self.statusText = "Running"
        self.apiStatus = .unknown
        self.coreBootstrapTask = Task { [weak self] in
            guard let self else { return }
            await self.completeCoreBootstrap(
                configPath: configPath,
                settingsOverlay: settingsOverlay,
                options: options,
                bootstrapID: bootstrapID)
            guard self.coreBootstrapID == bootstrapID else { return }
            self.coreBootstrapID = nil
            self.coreBootstrapTask = nil
            self.isCoreBootstrapInFlight = false
        }
    }

    func cancelCoreBootstrap() {
        self.cancelProxyPortRetry()
        self.coreBootstrapTask?.cancel()
        self.coreBootstrapTask = nil
        self.coreBootstrapID = nil
        self.isCoreBootstrapInFlight = false
        self.cancelDeferredEditableSettingsOverlaySync()
    }

    private func isCurrentCoreBootstrap(_ bootstrapID: UUID) -> Bool {
        !Task.isCancelled && self.coreBootstrapID == bootstrapID && self.processManager.isRunning
    }

    private func completeCoreBootstrap(
        configPath: String,
        settingsOverlay: EditableSettingsSnapshot,
        options: CoreBootstrapOptions,
        bootstrapID: UUID) async
    {
        guard self.isCurrentCoreBootstrap(bootstrapID), self.processManager.isRunning else { return }
        statusText = "Running"
        apiStatus = .unknown
        resetTrafficPresentation()
        ensureAPIClient()
        startPolling(refreshImmediately: false)
        await refreshFromAPI(includeSlowCalls: self.isPanelPresented && self.activeMenuTab == .rules)
        guard self.isCurrentCoreBootstrap(bootstrapID) else { return }

        await self.syncEditableSettingsOverlayForCoreBootstrap(
            settingsOverlay,
            syncingKey: options.overlaySyncingKey)
        guard self.isCurrentCoreBootstrap(bootstrapID) else { return }
        await validateTunPermissionsOnStartup()
        guard self.isCurrentCoreBootstrap(bootstrapID) else { return }
        await ensureTunStackOnStartupIfNeeded()
        guard self.isCurrentCoreBootstrap(bootstrapID) else { return }
        await self.verifyTunAfterOverlayIfNeeded(overlay: settingsOverlay)
        guard self.isCurrentCoreBootstrap(bootstrapID) else { return }
        enqueueProviderRefresh(trigger: options.providerTrigger)

        if options.refreshProxyGroupsAfterBootstrap {
            await self.refreshProxyGroupsAfterRestart()
            guard self.isCurrentCoreBootstrap(bootstrapID) else { return }
        }

        scheduleSystemProxyStartupPostflight(
            refreshStatusBeforeOverlay: options.refreshSystemProxyBeforeOverlay,
            refreshStatusAfterBootstrap: options.refreshSystemProxyAfterBootstrap)

        defaults.set(configPath, forKey: lastSuccessfulConfigPathKey)
        startupErrorMessage = nil
        await self.restoreCoreFeaturesAfterStartupIfNeeded()
        guard self.isCurrentCoreBootstrap(bootstrapID) else { return }
        enforceNetworkManagedCorePolicyIfNeeded()

        if options.autoTestGroupLatencies {
            Task { [weak self] in
                await self?.refreshAllGroupLatencies()
            }
        }
    }

    private func overlayApplyingPendingCoreFeatureRecovery(_ overlay: EditableSettingsSnapshot)
        -> EditableSettingsSnapshot
    {
        guard let recovery = self.pendingCoreFeatureRecoveryState else { return overlay }
        guard recovery.tunEnabled else { return overlay }
        return overlay.withTunEnabled(true)
    }

    private func currentCoreFeatureRecoverySnapshot() -> CoreFeatureRecoveryState {
        self.mergeCoreFeatureRecoveryStates(
            CoreFeatureRecoveryState(
                systemProxyEnabled: self.isSystemProxyEnabled,
                tunEnabled: self.isTunEnabled),
            self.pendingCoreFeatureRecoveryState)
    }

    private func mergeCoreFeatureRecoveryStates(
        _ first: CoreFeatureRecoveryState?,
        _ second: CoreFeatureRecoveryState?) -> CoreFeatureRecoveryState
    {
        CoreFeatureRecoveryState(
            systemProxyEnabled: (first?.systemProxyEnabled ?? false) || (second?.systemProxyEnabled ?? false),
            tunEnabled: (first?.tunEnabled ?? false) || (second?.tunEnabled ?? false))
    }

    private func prepareCoreFeatureRecoveryBeforeCoreTransition(
        fallbackRecovery: CoreFeatureRecoveryState,
        transitionKind: CoreTransitionKind,
        disableRuntimeTunBeforeStop: Bool) async
    {
        let runtimeRunningBeforeTransition = self.isRuntimeRunning
        let capturedRecovery = CoreFeatureRecoveryState(
            systemProxyEnabled: runtimeRunningBeforeTransition && self.isSystemProxyEnabled,
            tunEnabled: runtimeRunningBeforeTransition && self.isTunEnabled)

        let baseRecovery: CoreFeatureRecoveryState = if capturedRecovery.shouldRecoverAnyFeature {
            capturedRecovery
        } else {
            fallbackRecovery
        }

        let recovery = self.mergeCoreFeatureRecoveryStates(baseRecovery, self.pendingCoreFeatureRecoveryState)
        self.pendingCoreFeatureRecoveryState = recovery.shouldRecoverAnyFeature ? recovery : nil

        if runtimeRunningBeforeTransition, recovery.tunEnabled {
            if transitionKind == .stop, disableRuntimeTunBeforeStop {
                do {
                    try await self.applyTunRuntimeChange(enabled: false)
                } catch {
                    self.appendLog(
                        level: "error",
                        message: self.tr("log.tun.toggle_failed", self.tunErrorMessage(error)))
                }
            }
            self.isTunEnabled = false
            self.appendLog(level: "info", message: self.tr("log.tun.toggled", self.tr("log.tun.disabled")))
        }

        guard self.isSystemProxyEnabled else { return }
        guard self.systemProxyStillMatchesExpectedTarget() else {
            self.checkSystemProxyConfiguration()
            return
        }
        self.isProxySyncing = true
        defer { self.isProxySyncing = false }

        do {
            try await self.applySystemProxy(enabled: false, host: self.controllerHost(), ports: .disabled)
            self.isSystemProxyEnabled = false
            self.systemProxyMayResumeAfterOwnedClear = true
            self.systemProxyStatus = .disabled
            self.systemProxyActiveDisplay = nil
            self.clearSystemProxyOpenFailureHint()
            self.appendLog(
                level: "info",
                message: self.tr("log.system_proxy.toggled", self.tr("log.system_proxy.disabled")))
        } catch {
            self.appendLog(
                level: "error",
                message: self.tr("log.system_proxy.toggle_failed", self.systemProxyErrorMessage(error)))
            await self.refreshSystemProxyHelperStatus()
            await self.refreshSystemProxyStatus()
        }
    }

    func seedCoreFeatureRecoveryFromPersistedQuitState() {
        let wasSystemProxyEnabled = defaults.bool(forKey: systemProxyEnabledOnQuitKey)
        defaults.removeObject(forKey: systemProxyEnabledOnQuitKey)
        let mayResumeAfterOwnedClear = self.defaults.bool(forKey: self.systemProxyResumeOnLaunchKey)
        self.defaults.removeObject(forKey: self.systemProxyResumeOnLaunchKey)
        guard self.autoStartSystemProxyEnabled else {
            self.systemProxyMayResumeAfterOwnedClear = false
            self.isSystemProxyEnabled = false
            return
        }

        self.systemProxyMayResumeAfterOwnedClear = wasSystemProxyEnabled && mayResumeAfterOwnedClear
        self.isSystemProxyEnabled = true
        guard pendingCoreFeatureRecoveryState == nil else { return }
        pendingCoreFeatureRecoveryState = CoreFeatureRecoveryState(
            systemProxyEnabled: true,
            tunEnabled: false)
    }

    func restoreCoreFeaturesAfterStartupIfNeeded() async {
        guard let recovery = self.pendingCoreFeatureRecoveryState else { return }
        guard recovery.shouldRecoverAnyFeature else {
            self.pendingCoreFeatureRecoveryState = nil
            return
        }
        guard self.isRuntimeRunning else { return }

        if self.networkReachabilityStatus == .offline {
            return
        }

        var remainingSystemProxyRecovery = recovery.systemProxyEnabled
        var remainingTunRecovery = recovery.tunEnabled

        if recovery.tunEnabled {
            var tunRestored = false
            do {
                let runtimeConfig = try await self.fetchRuntimeConfigSnapshot()
                if runtimeConfig.tunEnabled != true {
                    try await self.patchTunConfig(enable: true)
                    try await self.verifyTunRuntimeState(expectedEnabled: true)
                    tunRestored = true
                } else if self.isTunEnabled {
                    tunRestored = true
                }
            } catch {
                self.appendLog(
                    level: "error",
                    message: self.tr("log.tun.toggle_failed", self.tunErrorMessage(error)))
            }

            if tunRestored {
                self.isTunEnabled = true
                self.persistEditableSettingsSnapshot()
                remainingTunRecovery = false
                self.appendLog(level: "info", message: self.tr("log.tun.toggled", self.tr("log.tun.enabled")))
            }
        }

        if recovery.systemProxyEnabled {
            self.isSystemProxyEnabled = true
            self.isProxySyncing = true
            defer { self.isProxySyncing = false }

            do {
                let resolved = try await self.resolveSystemProxyTargetFromRuntimeConfig()
                let target = SystemProxyTarget(host: resolved.host, ports: resolved.ports)
                self.rememberSystemProxyTarget(host: target.host, ports: target.ports)
                let snapshot = try self.systemProxyService.readSnapshot()
                if !snapshot.isEnabled {
                    try await self.applySystemProxy(enabled: true, host: target.host, ports: target.ports)
                }
                self.systemProxyMayResumeAfterOwnedClear = false
                self.clearSystemProxyOpenFailureHint()
                self.checkSystemProxyConfiguration()
                remainingSystemProxyRecovery = false
                if self.systemProxyStatus == .active {
                    self.appendLog(level: "info", message: self.tr("log.system_proxy.toggled", self.tr("log.system_proxy.enabled")))
                }
            } catch {
                self.appendLog(
                    level: "error",
                    message: self.tr("log.system_proxy.toggle_failed", self.systemProxyErrorMessage(error)))
                self.updateSystemProxyOpenFailureHint(for: error)
                await self.refreshSystemProxyHelperStatus()
                self.checkSystemProxyConfiguration()
            }
        }

        let remaining = CoreFeatureRecoveryState(
            systemProxyEnabled: remainingSystemProxyRecovery,
            tunEnabled: remainingTunRecovery)
        self.pendingCoreFeatureRecoveryState = remaining.shouldRecoverAnyFeature ? remaining : nil
    }
}
