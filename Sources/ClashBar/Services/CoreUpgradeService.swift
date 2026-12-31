import Darwin
import Foundation

enum CoreUpgradeError: Error {
    case configurationChanged
    case unhealthy
    case rolledBack(Error)
    case recoveryFailed(original: Error, recovery: Error, backup: URL?)
}

struct CoreUpgradeService: Sendable {
    let binary: URL
    let process: any MihomoControlling
    let client: any MihomoAPITransporting
    let controller: String
    let webUI: URL
    let permissions: TunPermissionService

    func upgrade(
        to package: CoreInstallationService.Package,
        progress: @escaping @Sendable (Int) -> Void,
        source: @MainActor @Sendable () throws -> URL,
        stage: @MainActor @Sendable (CoreUpgradeState) -> Void
    ) async throws {
        let directory = self.binary.deletingLastPathComponent()
            .appendingPathComponent(".upgrade-\(UUID().uuidString)", isDirectory: true)
        let candidate = directory.appendingPathComponent("mihomo")
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var keepBackup = false
        defer { if !keepBackup { try? manager.removeItem(at: directory) } }

        let binarySignature = ConfigFileSignature(url: self.binary)
        let session = URLSessionFactory.makeEphemeralSession(options: .init(
            timeoutIntervalForRequest: 30, timeoutIntervalForResource: 180))
        defer { session.invalidateAndCancel() }
        try await CoreInstallationService.install(package, in: directory, session: session, progress: progress) {
            await stage(.verifying)
        }
        try Task.checkCancellation()
        let previous: VersionInfo = try await self.client.request(.version)
        guard package.isNewer(than: previous.version) else { throw CoreInstallationError.invalidRelease }
        let runtime: ConfigSnapshot = try await self.client.request(.getConfigs)
        let input = try await source()
        let original = try Data(contentsOf: input)
        let prepared = try ConfigRuleMerger().upgradeConfiguration(original, runtime: runtime, webUI: self.webUI)
        let config = input.deletingLastPathComponent().appendingPathComponent(".clashbar-runtime.yaml")
        let draft = input.deletingLastPathComponent().appendingPathComponent(".clashbar-upgrade-\(UUID().uuidString).yaml")
        try prepared.write(to: draft, options: .withoutOverwriting)
        defer { try? manager.removeItem(at: draft) }
        let validator = MihomoProcessManager()
        try await validator.validateConfigAsync(configPath: draft.path, candidate: candidate)
        try await self.process.validateConfigAsync(configPath: draft.path)
        if runtime.tunEnabled == true {
            try await self.permissions.grantPermissions(binaryPath: candidate.path)
        }
        let groups: ProxyGroupsResponse = try await self.client.request(.proxies)
        try Task.checkCancellation()
        guard try await source() == input, try Data(contentsOf: input) == original,
              try Data(contentsOf: draft) == prepared, self.process.isRunning,
              ConfigFileSignature(url: self.binary) == binarySignature,
              manager.isExecutableFile(atPath: self.binary.path) else {
            throw CoreUpgradeError.configurationChanged
        }
        try prepared.write(to: config, options: .atomic)
        let launch = Launch(config: config, data: prepared, runtime: runtime, groups: groups)
        await stage(.switching)
        await self.process.stopAsync()
        do {
            // An atomic exchange preserves the original inode, owner and TUN permissions for rollback.
            try self.exchange(with: candidate)
            keepBackup = true
            await stage(.restoring)
            try await self.start(launch, expecting: package.version)
            keepBackup = false
        } catch let failure {
            await stage(.rollingBack)
            do {
                await self.process.stopAsync()
                if keepBackup {
                    try self.exchange(with: candidate)
                    keepBackup = false
                }
                try await self.start(launch, expecting: previous.version)
            } catch {
                throw CoreUpgradeError.recoveryFailed(original: failure, recovery: error, backup: keepBackup ? candidate : nil)
            }
            throw CoreUpgradeError.rolledBack(failure)
        }
    }

    private func exchange(with candidate: URL) throws {
        guard renamex_np(self.binary.path, candidate.path, UInt32(RENAME_SWAP)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    private struct Launch {
        let config: URL
        let data: Data
        let runtime: ConfigSnapshot
        let groups: ProxyGroupsResponse
    }

    private func start(_ launch: Launch, expecting version: String) async throws {
        guard try Data(contentsOf: launch.config) == launch.data else {
            throw CoreUpgradeError.configurationChanged
        }
        try await self.process.startAsync(configPath: launch.config.path, controller: self.controller)
        let deadline = ContinuousClock.now + .seconds(10)
        while self.process.isRunning {
            do {
                let info: VersionInfo = try await self.client.request(.version)
                guard AppSemanticVersion(info.version) == AppSemanticVersion(version) else {
                    throw CoreUpgradeError.unhealthy
                }
                let config: ConfigSnapshot = try await self.client.request(.getConfigs)
                guard ProxyPortValues(config: config) == ProxyPortValues(config: launch.runtime),
                      config.tunEnabled == launch.runtime.tunEnabled,
                      config.mode?.lowercased() == launch.runtime.mode?.lowercased() else {
                    throw CoreUpgradeError.unhealthy
                }
                let current: ProxyGroupsResponse = try await self.client.request(.proxies)
                for (name, group) in launch.groups.proxies where group.type?.lowercased() == "selector" {
                    guard let target = group.now, !target.isEmpty else { continue }
                    guard let restored = current.proxies[name], restored.all.contains(target) else {
                        throw CoreUpgradeError.unhealthy
                    }
                    if restored.now != target {
                        try await self.client.requestNoResponse(.switchProxy(name: name, target: target))
                    }
                }
                guard self.process.isRunning else { throw CoreUpgradeError.unhealthy }
                return
            } catch {
                guard ContinuousClock.now < deadline else { throw error }
                try await Task.sleep(for: .milliseconds(250))
            }
        }
        throw CoreUpgradeError.unhealthy
    }
}
