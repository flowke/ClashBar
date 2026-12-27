import Foundation

struct ConfigFileSignature: Equatable, Sendable {
    let modifiedAt: Date?
    let size: Int
    let fileNumber: UInt64?

    init(url: URL) {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)
        self.modifiedAt = attributes?[.modificationDate] as? Date
        self.size = attributes?[.size] as? Int ?? -1
        self.fileNumber = attributes?[.systemFileNumber] as? UInt64
    }
}

@MainActor
extension AppViewModel {
    func startConfigDirectoryMonitoringIfNeeded() {
        guard self.configDirectoryMonitor == nil else { return }
        guard let directoryURL = self.ensureConfigDirectoryAvailable() else { return }

        _ = self.configService.reloadConfigs()
        self.configFileSignatureSnapshot = Self.configFileSignatureSnapshot(for: self.configService.availableConfigs)
        self.configDirectoryMonitor = ConfigDirectoryMonitor(
            directoryURL: directoryURL,
            selectedFileURL: self.configService.selectedConfig)
        { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleConfigDirectoryRefresh()
            }
        }
    }

    func syncConfigSignatureSnapshotToMonitorBaseline() {
        guard self.configDirectoryMonitor != nil else { return }
        self.configFileSignatureSnapshot = Self.configFileSignatureSnapshot(for: self.configService.availableConfigs)
    }

    func stopConfigDirectoryMonitoring() {
        self.configDirectoryMonitor?.cancel()
        self.configDirectoryMonitor = nil
        self.configDirectoryDebounceTask?.cancel()
        self.configDirectoryDebounceTask = nil
        self.configFileSignatureSnapshot = [:]
        self.pendingConfigChangeRestart = false
    }

    private func scheduleConfigDirectoryRefresh(delayNanoseconds: UInt64 = 1_000_000_000) {
        guard self.configDirectoryMonitor != nil else { return }
        self.configDirectoryDebounceTask?.cancel()
        self.configDirectoryDebounceTask = Task { [weak self] in
            guard await (try? Task.sleep(nanoseconds: delayNanoseconds)) != nil else { return }
            await self?.handleConfigDirectoryChangesIfNeeded()
        }
    }

    private func handleConfigDirectoryChangesIfNeeded() async {
        guard let directoryURL = self.ensureConfigDirectoryAvailable() else { return }

        let previousSelectedPath = self.configService.selectedConfig?.path
        let scan = await Task.detached(priority: .utility) {
            let files = ConfigDirectoryManager.scanConfigFiles(in: directoryURL)
            let signatures = Self.configFileSignatureSnapshot(for: files)
            return (files, signatures)
        }.value
        guard !Task.isCancelled else { return }

        let changedFileNames = self.changedConfigFileNames(
            previous: self.configFileSignatureSnapshot,
            current: scan.1)
        var selectedConfigChanged = false
        if !changedFileNames.isEmpty {
            self.configService.applyScannedConfigs(scan.0)
            self.configFileSignatureSnapshot = scan.1
            let nextSelectedPath = self.syncSelectedConfigStateForMonitoring()
            self.syncConfigDisplayState()

            let involvedSelectedFileNames = Set([
                self.configFileName(fromPath: previousSelectedPath),
                self.configFileName(fromPath: nextSelectedPath),
            ].compactMap(\.self))
            selectedConfigChanged = !involvedSelectedFileNames.isDisjoint(with: changedFileNames)
        }

        guard !self.isRemoteTarget else {
            self.pendingConfigChangeRestart = false
            return
        }
        guard self.pendingConfigChangeRestart || selectedConfigChanged else { return }
        if self.dashboardConfigBusy || self.isCoreActionProcessing {
            if self.dashboardConfigBusy || !self.isTunSyncing {
                self.pendingConfigChangeRestart = true
            }
            self.scheduleConfigDirectoryRefresh(delayNanoseconds: 500_000_000)
            return
        }

        if let selected = self.configService.selectedConfig {
            self.pendingConfigChangeRestart = true
            guard let signature = scan.1[selected.lastPathComponent] else {
                self.scheduleConfigDirectoryRefresh()
                return
            }
            // The first scan may have caught an in-place write between chunks.
            guard await (try? Task.sleep(for: .milliseconds(500))) != nil, !Task.isCancelled else { return }
            guard self.configService.selectedConfig == selected, !self.isRemoteTarget else {
                self.pendingConfigChangeRestart = false
                return
            }
            let current = ConfigFileSignature(url: selected)
            guard current == signature, !self.dashboardConfigBusy, !self.isCoreActionProcessing else {
                self.scheduleConfigDirectoryRefresh()
                return
            }
            // The next file event will retry a write that left the file empty.
            guard current.size > 0 else {
                self.pendingConfigChangeRestart = false
                return
            }
        }

        self.configDirectoryDebounceTask = nil
        self.pendingConfigChangeRestart = false
        if let record = try? self.effectiveConfigTransaction.currentRecord(),
           record.baseName == self.selectedConfigName {
            _ = await self.applyDashboardConfiguration(baseName: record.baseName, changes: record.changes)
            return
        }
        guard self.isRuntimeRunning else { return }

        self.appendLog(level: "info", message: self.tr("log.config.changed_restart"))
        await self.restartCore(trigger: .configSwitch)
    }

    private nonisolated static func configFileSignatureSnapshot(for files: [URL]) -> [String: ConfigFileSignature] {
        Dictionary(uniqueKeysWithValues: files.map { ($0.lastPathComponent, ConfigFileSignature(url: $0)) })
    }

    private func changedConfigFileNames(
        previous: [String: ConfigFileSignature],
        current: [String: ConfigFileSignature]) -> Set<String>
    {
        let allNames = Set(previous.keys).union(current.keys)
        return Set(allNames.filter { previous[$0] != current[$0] })
    }

    private func configFileName(fromPath path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path).lastPathComponent
    }

    @discardableResult
    private func syncSelectedConfigStateForMonitoring() -> String? {
        guard let path = self.syncSelectedConfigSelection(self.configService.selectedConfig) else {
            self.selectedConfigName = "-"
            self.defaults.removeObject(forKey: self.selectedConfigKey)
            return nil
        }
        return path
    }
}
