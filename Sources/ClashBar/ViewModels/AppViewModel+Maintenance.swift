import Combine
import Foundation

@MainActor
final class CoreDownloadProgress: ObservableObject {
    @Published var percent: Int?
}

@MainActor
extension AppViewModel {
    var availableCoreUpdate: CoreInstallationService.Package? {
        guard !self.isRemoteTarget, self.isMihomoCoreAvailable,
              let package = self.latestCorePackage, package.isNewer(than: self.version) else { return nil }
        return package
    }

    func checkForCoreUpdateIfNeeded() {
        guard !self.isRemoteTarget, self.isMihomoCoreAvailable, !self.isCoreUpgradeInFlight,
              self.coreReleaseCheckTask == nil, Date() >= self.nextCoreReleaseCheck else { return }
        self.coreReleaseCheckTask = Task { [weak self] in
            let session = URLSessionFactory.makeEphemeralSession(options: .init(
                timeoutIntervalForRequest: 8, timeoutIntervalForResource: 15))
            defer { session.invalidateAndCancel() }
            let package = try? await CoreInstallationService.latestPackage(session: session)
            guard let self, !Task.isCancelled else { return }
            self.coreReleaseCheckTask = nil
            self.latestCorePackage = package
            self.nextCoreReleaseCheck = Date().addingTimeInterval(package == nil ? 300 : 3600)
        }
    }

    var isCoreUpgradeInFlight: Bool {
        switch self.coreUpgradeState {
        case .installing, .downloading, .verifying, .switching, .restoring, .rollingBack: true
        case .idle, .succeeded, .rolledBack, .failed: false
        }
    }

    var isSwitchingCoreBinary: Bool {
        switch self.coreUpgradeState {
        case .switching, .restoring, .rollingBack: true
        default: false
        }
    }

    var canUpgradeCore: Bool {
        !self.isRemoteTarget && self.processManager.isRunning && self.isPrimaryCoreActionEnabled
            && !self.dashboardConfigBusy && !self.isTunSyncing && !self.isProxySyncing && !self.modeSwitchInFlight
            && self.settingsSyncingKey == nil && !self.isRetryingProxyPorts
    }

    func installOrUpgradeCore() async {
        guard !self.isRemoteTarget, self.isPrimaryCoreActionEnabled, self.coreUpgradeTask == nil else { return }
        if self.needsMihomoCoreInstallation {
            self.coreUpgradeFeedbackClearTask?.cancel()
            self.coreUpgradeState = .installing
            do {
                try await CoreInstallationService.install(in: self.workingDirectoryManager.coreDirectoryURL)
                self.refreshManagedCoreMetadata()
                self.coreUpgradeState = .succeeded
                self.appendLog(level: "info", message: self.tr("log.core_install.success"))
                self.scheduleCoreUpgradeFeedbackAutoClear()
            } catch {
                let detail = self.coreInstallationMessage(error)
                self.coreUpgradeState = .failed(message: detail)
                self.appendLog(level: "error", message: self.tr("log.core_install.failed", detail))
            }
            return
        }
        guard self.canUpgradeCore, let package = self.availableCoreUpdate else { return }
        self.coreUpgradeFeedbackClearTask?.cancel()
        let progress = CoreDownloadProgress()
        self.coreDownloadProgress = progress
        self.coreUpgradeState = .downloading(version: package.version)
        let task = Task { await self.upgradeCore(to: package, progress: progress) }
        self.coreUpgradeTask = task
        await task.value
        self.coreUpgradeTask = nil
    }

    func cancelCoreDownload() {
        guard case .downloading = self.coreUpgradeState else { return }
        self.coreUpgradeTask?.cancel()
    }

    private func upgradeCore(to package: CoreInstallationService.Package, progress: CoreDownloadProgress) async {
        let report: @Sendable (Int) -> Void = { percent in
            Task { @MainActor in
                if percent > (progress.percent ?? -1) { progress.percent = percent }
            }
        }
        var didStopPolling = false
        do {
            let service = try CoreUpgradeService(
                binary: self.workingDirectoryManager.managedMihomoBinaryURL,
                process: self.processManager, client: self.clientOrThrow(), controller: self.localExternalControllerDisplay,
                webUI: self.webUIAssetService.prepareMihomoDirectory(), permissions: self.tunPermissionService)
            try await service.upgrade(to: package, progress: report, source: {
                try self.upgradeConfigSource()
            }, stage: { state in
                self.coreUpgradeState = state
                if state == .switching {
                    didStopPolling = true
                    self.cancelProviderRefresh(reason: "core upgrade")
                    self.cancelDeferredEditableSettingsOverlaySync()
                    self.cancelPolling()
                    self.apiStatus = .unknown
                }
            })
            self.version = package.version
            self.coreUpgradeState = .succeeded
            self.appendLog(level: "info", message: self.tr("log.core_upgrade.updated", package.version))
        } catch {
            if Task.isCancelled && !didStopPolling {
                self.coreUpgradeState = .idle
                return
            }
            let detail = self.coreInstallationMessage(error)
            if case CoreUpgradeError.rolledBack = error {
                self.coreUpgradeState = .rolledBack(message: detail)
            } else {
                self.coreUpgradeState = .failed(message: detail)
            }
            self.appendLog(level: "error", message: self.tr("log.core_upgrade.failed", detail))
        }
        if didStopPolling {
            self.resetTrafficPresentation()
            if self.processManager.isRunning {
                self.statusText = "Running"
                self.startPolling()
                self.enqueueProviderRefresh(trigger: .restart)
                self.scheduleSystemProxyStatusRefresh()
            } else {
                self.statusText = "Failed"
                self.apiStatus = .failed
                self.clearProxyPresentation()
            }
            self.enforceNetworkManagedCorePolicyIfNeeded()
        }
        self.scheduleCoreUpgradeFeedbackAutoClear()
    }

    private func upgradeConfigSource() throws -> URL {
        guard !self.isRemoteTarget, !self.dashboardConfigBusy,
              let selected = self.configService.selectedConfig, selected.lastPathComponent == self.selectedConfigName,
              self.remoteConfigSubscriptions[self.selectedConfigName]?.isEnabled != false,
              FileManager.default.fileExists(atPath: selected.path) else { throw CoreUpgradeError.configurationChanged }
        guard let record = try self.effectiveConfigTransaction.currentRecord() else { return selected }
        guard record.baseName == self.selectedConfigName, let file = self.effectiveConfigTransaction.currentFile(record) else {
            throw CoreUpgradeError.configurationChanged
        }
        return file
    }

    private func coreInstallationMessage(_ error: Error) -> String {
        switch error {
        case CoreInstallationError.invalidRelease: self.tr("ui.core.install.error.release")
        case CoreInstallationError.unsupportedArchitecture: self.tr("ui.core.install.error.architecture")
        case CoreInstallationError.checksumMismatch: self.tr("ui.core.install.error.checksum")
        case CoreInstallationError.invalidBinary: self.tr("ui.core.install.error.binary")
        case let CoreInstallationError.downloadFailed(status): self.tr("ui.core.install.error.http", status)
        case CoreUpgradeError.configurationChanged: self.tr("ui.footer.core_upgrade.config_changed")
        case CoreUpgradeError.unhealthy: self.tr("ui.footer.core_upgrade.unhealthy")
        case let CoreUpgradeError.rolledBack(reason):
            self.tr("ui.footer.core_upgrade.rollback_detail", self.coreInstallationMessage(reason))
        case let CoreUpgradeError.recoveryFailed(original, recovery, backup):
            self.tr("ui.footer.core_upgrade.recovery_failed", self.coreInstallationMessage(original),
                    self.coreInstallationMessage(recovery)) + (backup.map { " (\($0.path))" } ?? "")
        case is TunPermissionServiceError: self.tunErrorMessage(error)
        default: self.coreErrorMessage(error)
        }
    }

    func upgradeGeo() async {
        guard !self.isGeoUpdateInFlight else { return }

        self.geoUpdateFeedbackClearTask?.cancel()
        self.geoUpdateFeedbackClearTask = nil
        self.geoUpdateState = .updating

        do {
            try await self.clientOrThrow().requestNoResponse(.upgradeGeo)
            self.applyGeoUpdateState(.succeeded)
        } catch {
            self.applyGeoUpdateState(.failed(message: self.geoUpdateFailureMessage(from: error)))
        }
    }

    func flushFakeIPCache() async {
        await runNoResponseAction(tr("log.action_name.flush_fakeip_cache")) {
            try await self.clientOrThrow().requestNoResponse(.flushFakeIPCache)
        }
    }

    func flushDNSCache() async {
        await runNoResponseAction(tr("log.action_name.flush_dns_cache")) {
            try await self.clientOrThrow().requestNoResponse(.flushDNSCache)
        }
    }

    var isGeoUpdateInFlight: Bool {
        if case .updating = self.geoUpdateState {
            return true
        }
        return false
    }

    private func applyGeoUpdateState(_ state: GeoUpdateState) {
        self.geoUpdateState = state

        switch state {
        case .idle, .updating:
            return
        case .succeeded:
            self.appendLog(level: "info", message: tr("log.geo_update.updated"))
        case let .failed(message):
            self.appendLog(level: "error", message: tr("log.geo_update.failed", message))
        }

        self.scheduleGeoUpdateFeedbackAutoClear()
    }

    private func scheduleCoreUpgradeFeedbackAutoClear() {
        self.coreUpgradeFeedbackClearTask?.cancel()
        self.coreUpgradeFeedbackClearTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: 4_000_000_000)
            } catch {
                return
            }

            guard let self else { return }
            guard !self.isCoreUpgradeInFlight else { return }
            self.coreUpgradeState = .idle
        }
    }

    private func scheduleGeoUpdateFeedbackAutoClear() {
        self.geoUpdateFeedbackClearTask?.cancel()
        self.geoUpdateFeedbackClearTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: 4_000_000_000)
            } catch {
                return
            }

            guard let self else { return }
            guard !self.isGeoUpdateInFlight else { return }
            self.geoUpdateState = .idle
        }
    }

    private func geoUpdateFailureMessage(from error: Error) -> String {
        let raw: String = if let apiError = error as? APIError,
                             case let .statusCode(_, responseBody) = apiError
        {
            responseBody
        } else {
            error.localizedDescription
        }

        let trimmed = raw.trimmed
        return trimmed.isEmpty ? tr("ui.common.unknown") : trimmed
    }

}

extension AppViewModel {
    var currentAppVersionText: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        if let short, !short.isEmpty {
            return short
        }
        if let build, !build.isEmpty {
            return build
        }
        return "0.0.1"
    }

    var availableAppUpdate: AppReleaseInfo? {
        guard let latestAppReleaseInfo else { return nil }
        guard !latestAppReleaseInfo.isDraft, !latestAppReleaseInfo.isPrerelease else { return nil }
        guard AppSemanticVersion.isNewerRelease(
            tagName: latestAppReleaseInfo.tagName,
            than: self.currentAppVersionText)
        else {
            return nil
        }
        return latestAppReleaseInfo
    }

    var appReleaseIndexURL: URL? {
        AppRepository.releasesURL
    }

    func refreshLatestAppRelease() async {
        guard !self.isLatestAppReleaseCheckInFlight else { return }

        self.isLatestAppReleaseCheckInFlight = true
        defer {
            self.isLatestAppReleaseCheckInFlight = false
        }

        do {
            let release = try await AppReleaseService.fetchLatestRelease(currentVersion: self.currentAppVersionText)
            guard !Task.isCancelled else { return }
            guard self.latestAppReleaseInfo != release else { return }
            self.latestAppReleaseInfo = release
        } catch {
            guard !Task.isCancelled else { return }
        }
    }
}
