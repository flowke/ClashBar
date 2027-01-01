import Foundation

@MainActor
extension AppViewModel {
    func startPolling(refreshImmediately: Bool = true) {
        self.teardownStreams()
        self.updateDataAcquisitionPolicy()
        if refreshImmediately, self.isPanelPresented || self.isDashboardPresented {
            self.scheduleRefreshForActivatedTab(self.activeMenuTab, opening: true)
        }
    }

    func cancelPolling() {
        self.runtimeRefreshGeneration += 1
        self.groupLatencyBatchID = nil
        self.groupLatencyLoading = []
        self.teardownStreams()
    }

    private func teardownStreams() {
        self.activatedTabRefreshTask?.cancel()
        self.activatedTabRefreshTask = nil
        mediumFrequencyTask?.cancel()
        lowFrequencyTask?.cancel()
        for kind in StreamKind.allCases {
            cancelStream(kind)
        }
        mediumFrequencyTask = nil
        lowFrequencyTask = nil
        currentConnectionsStreamIntervalMilliseconds = nil
    }

    private func startPeriodicTask(
        intervalProvider: @escaping (AppViewModel) -> UInt64,
        operation: @escaping (AppViewModel) async -> Void) -> Task<Void, Never>
    {
        Task { [weak self] in
            // Opening a surface already requests its first snapshot.
            while !Task.isCancelled, let interval = self.map(intervalProvider) {
                do { try await Task.sleep(nanoseconds: max(1_000_000_000, interval)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                if self.activatedTabRefreshTask == nil { await operation(self) }
            }
        }
    }

    private func ensurePeriodicTasksForCurrentVisibility() {
        guard isPanelPresented || isDashboardPresented else {
            mediumFrequencyTask?.cancel()
            mediumFrequencyTask = nil
            lowFrequencyTask?.cancel()
            lowFrequencyTask = nil
            return
        }
        if mediumFrequencyTask == nil {
            mediumFrequencyTask = self.startPeriodicTask(
                intervalProvider: { $0.mediumFrequencyIntervalNanoseconds },
                operation: { await $0.refreshMediumFrequency() })
        }
        if lowFrequencyTask == nil {
            lowFrequencyTask = self.startPeriodicTask(
                intervalProvider: { $0.lowFrequencyIntervalNanoseconds },
                operation: { await $0.refreshLowFrequency() })
        }
    }

    func refreshFromAPI(includeSlowCalls: Bool) async {
        guard !self.isSwitchingCoreBinary else { return }
        await self.refreshHighFrequency()
        await self.refreshMediumFrequency()
        if includeSlowCalls {
            await self.refreshLowFrequency()
        }
    }

    private func refreshHighFrequency() async {
        self.updateDataAcquisitionPolicy()
    }

    func setPanelVisibility(_ presented: Bool) {
        guard isPanelPresented != presented else { return }
        isPanelPresented = presented
        if !presented {
            self.activatedTabRefreshTask?.cancel()
            self.activatedTabRefreshTask = nil
            cancelProxyPortsAutoSave()
            if !self.isDashboardPresented {
                self.resetTrafficTotalsForHiddenPanel()
                self.releasePanelCachedData()
            }
        }
        trimInMemoryLogsForCurrentVisibility()
        self.updateDataAcquisitionPolicy()

        guard presented else { return }
        self.scheduleSystemProxyStatusRefresh()
        self.refreshManagedCoreMetadata()
        self.checkForCoreUpdateIfNeeded()
        self.flushPendingTrafficSnapshotIfNeeded(immediately: true)
        self.scheduleRefreshForActivatedTab(activeMenuTab, opening: true)

        guard Date() >= self.nextPanelUpdateCheck else { return }
        self.nextPanelUpdateCheck = Date().addingTimeInterval(300)
        Task { [weak self] in
            guard let self else { return }
            await self.refreshLatestAppRelease()
            for kind in WebUIKind.allCases {
                await self.checkForWebUIUpdates(kind)
            }
        }
    }

    func setDashboardVisibility(_ presented: Bool) {
        guard self.isDashboardPresented != presented else { return }
        self.isDashboardPresented = presented
        if !presented && !self.isPanelPresented {
            self.resetTrafficTotalsForHiddenPanel()
            self.releasePanelCachedData()
        }
        self.updateDataAcquisitionPolicy()
        if presented {
            Task { [weak self] in await self?.refreshFromAPI(includeSlowCalls: false) }
        }
    }

    func setActiveMenuTab(_ tab: RootTab) {
        let changed = activeMenuTab != tab
        if changed { activeMenuTab = tab }
        self.updateDataAcquisitionPolicy()

        guard changed else { return }
        if self.isPanelPresented { self.scheduleRefreshForActivatedTab(tab) }
    }

    private func scheduleRefreshForActivatedTab(_ tab: RootTab, opening: Bool = false) {
        self.activatedTabRefreshTask?.cancel()
        self.activatedTabRefreshTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            defer {
                if !Task.isCancelled { self.activatedTabRefreshTask = nil }
            }
            guard !self.isSwitchingCoreBinary, self.isRemoteTarget || self.processManager.isRunning else { return }

            if tab == .rules {
                async let rules: Void = self.refreshProvidersAndRules()
                if opening { await self.refreshMediumFrequency() }
                await rules
                return
            }
            if opening || tab == .proxy || tab == .system {
                await self.refreshMediumFrequency()
            }
            guard !Task.isCancelled else { return }
            if tab == .system, !self.isRemoteTarget, self.hasSystemProxyOpenIntent {
                await self.refreshSystemProxyStatus()
            }
        }
    }

    private func desiredDataAcquisitionPolicy(
        panelPresented: Bool,
        activeTab: RootTab) -> DataAcquisitionPolicy
    {
        let trafficEnabled = panelPresented || self.isDashboardPresented || self.statusBarDisplayMode != .iconOnly

        if !panelPresented && !self.isDashboardPresented {
            return DataAcquisitionPolicy(
                enableTrafficStream: trafficEnabled,
                enableMemoryStream: false,
                enableConnectionsStream: false,
                connectionsIntervalMilliseconds: nil,
                enableLogsStream: false,
                mediumFrequencyIntervalNanoseconds: self.backgroundMediumFrequencyIntervalNanoseconds,
                lowFrequencyIntervalNanoseconds: self.backgroundLowFrequencyIntervalNanoseconds)
        }

        let lowFrequencyInterval: UInt64 = switch activeTab {
        case .proxy, .rules:
            self.foregroundLowFrequencyPrimaryTabsIntervalNanoseconds
        default:
            self.foregroundLowFrequencyOtherTabsIntervalNanoseconds
        }

        let memoryEnabled = self.isDashboardPresented || activeTab == .proxy
        let connectionsEnabled = self.isDashboardPresented || activeTab == .proxy || activeTab == .connections
        let logsEnabled = panelPresented && activeTab == .logs

        return DataAcquisitionPolicy(
            enableTrafficStream: trafficEnabled,
            enableMemoryStream: memoryEnabled,
            enableConnectionsStream: connectionsEnabled,
            connectionsIntervalMilliseconds: connectionsEnabled ? 1000 : nil,
            enableLogsStream: logsEnabled,
            mediumFrequencyIntervalNanoseconds: self.foregroundMediumFrequencyIntervalNanoseconds,
            lowFrequencyIntervalNanoseconds: lowFrequencyInterval)
    }

    func updateDataAcquisitionPolicy() {
        guard !self.isSwitchingCoreBinary else { return }
        guard self.isRemoteTarget || self.processManager.isRunning else {
            self.ensurePeriodicTasksForCurrentVisibility()
            mediumFrequencyIntervalNanoseconds = foregroundMediumFrequencyIntervalNanoseconds
            lowFrequencyIntervalNanoseconds = foregroundLowFrequencyPrimaryTabsIntervalNanoseconds
            return
        }

        let policy = self.desiredDataAcquisitionPolicy(
            panelPresented: isPanelPresented,
            activeTab: activeMenuTab)

        mediumFrequencyIntervalNanoseconds = policy.mediumFrequencyIntervalNanoseconds
        lowFrequencyIntervalNanoseconds = policy.lowFrequencyIntervalNanoseconds
        self.ensurePeriodicTasksForCurrentVisibility()
        self.applyStreamPolicy(policy)
    }

    private func fetchProxyProvidersSummarySafely(client: any MihomoAPITransporting) async
    -> (providers: [String: ProviderDetail], error: Error?) {
        do {
            let providers: ProviderSummary = try await client.request(.proxyProviders)
            return (providers.providers, nil)
        } catch {
            return ([:], error)
        }
    }

    private func refreshMediumFrequency() async {
        await runRefresh {
            let context = self.runtimeRefreshContext
            let client = try self.clientOrThrow()
            async let versionTask: VersionInfo = client.request(.version)
            async let configTask: ConfigSnapshot = client.request(.getConfigs)

            if self.activeMenuTab == .proxy {
                async let proxyGroupsTask: ProxyGroupsResponse = client.request(.proxies)
                let providersResult = await self.fetchProxyProvidersSummarySafely(client: client)
                try Task.checkCancellation()
                guard context == self.runtimeRefreshContext else { throw CancellationError() }
                self.noteProxyProvidersAPIAvailability(error: providersResult.error)
                if providersResult.error == nil {
                    self.applyProxyProviders(providersResult.providers)
                }

                let (versionInfo, configSnapshot, resolvedGroups) = try await (versionTask, configTask, proxyGroupsTask)
                let ports = try await self.resolvePresentationPorts(for: context)
                if self.version != versionInfo.version { self.version = versionInfo.version }
                self.applyRuntimeConfigSnapshot(configSnapshot, configuredPorts: ports)
                self.applyProxyGroupsResponse(
                    resolvedGroups,
                    proxyProviders: providersResult.providers)
            } else {
                let (versionInfo, configSnapshot) = try await (versionTask, configTask)
                let ports = try await self.resolvePresentationPorts(for: context)
                if self.version != versionInfo.version { self.version = versionInfo.version }
                self.applyRuntimeConfigSnapshot(configSnapshot, configuredPorts: ports)
            }
        }
    }

    func fetchRuntimeConfigSnapshot() async throws -> ConfigSnapshot {
        try await self.fetchRuntimeConfigAndPorts().config
    }

    func fetchRuntimeConfigAndPorts() async throws -> (config: ConfigSnapshot, configuredPorts: ProxyPortValues?) {
        let context = self.runtimeRefreshContext
        let client = try clientOrThrow()
        let config: ConfigSnapshot = try await client.request(.getConfigs)
        let ports = try await self.resolvePresentationPorts(for: context)
        self.applyRuntimeConfigSnapshot(config, configuredPorts: ports)
        return (config, ports)
    }

    private struct RuntimeRefreshContext: Equatable {
        let generation: Int
        let controller: String
        let secret: String?
        let localPortSource: ConfigProxyPortCache.Source?
    }

    private var runtimeRefreshContext: RuntimeRefreshContext {
        RuntimeRefreshContext(
            generation: self.runtimeRefreshGeneration,
            controller: self.controller,
            secret: self.controllerSecret,
            localPortSource: self.isRemoteTarget ? nil : self.proxyPortPresentationSource)
    }

    private func resolvePresentationPorts(for context: RuntimeRefreshContext) async throws -> ProxyPortValues? {
        try Task.checkCancellation()
        guard context == self.runtimeRefreshContext else { throw CancellationError() }
        guard let source = context.localPortSource else { return nil }
        if let manualProxyPorts { return manualProxyPorts }

        let ports = await self.configProxyPortCache.ports(for: source)
        try Task.checkCancellation()
        guard context == self.runtimeRefreshContext else { throw CancellationError() }
        return self.manualProxyPorts ?? ports
    }

    private func applyRuntimeConfigSnapshot(_ config: ConfigSnapshot, configuredPorts: ProxyPortValues?) {
        let presentationPorts = configuredPorts ?? ProxyPortValues(config: config)
        if let remoteMode = normalizeMode(config.mode), self.currentMode != remoteMode {
            currentMode = remoteMode
        }
        if let level = config.logLevel, self.logLevel != level { self.logLevel = level }

        if self.port != presentationPorts.port { self.port = presentationPorts.port }
        if self.socksPort != presentationPorts.socksPort { self.socksPort = presentationPorts.socksPort }
        if self.redirPort != presentationPorts.redirPort { self.redirPort = presentationPorts.redirPort }
        if self.tproxyPort != presentationPorts.tproxyPort { self.tproxyPort = presentationPorts.tproxyPort }
        if self.mixedPort != presentationPorts.mixedPort { self.mixedPort = presentationPorts.mixedPort }

        if let stack = config.tun?.stack?.trimmedNonEmpty, self.tunStack != stack { self.tunStack = stack }

        if !self.isRemoteTarget, let externalController = config.externalController {
            applyExternalControllerFromConfig(externalController)
        }
        if self.isRemoteTarget || config.externalUIURL != nil || config.externalUIName != nil {
            self.applyExternalUIConfiguration(
                hasURL: config.externalUIURL.trimmedNonEmpty != nil,
                name: config.externalUIName)
        }
        let settings = EditableSettingsSnapshot(config: config)
        self.syncEditableSettings(configuredPorts.map { settings.withProxyPorts($0) } ?? settings)
        refreshLogsStreamLevelIfNeeded()
    }

    func resetTrafficPresentation() {
        traffic = TrafficSnapshot(up: 0, down: 0)
        self.clearTrafficPresentationHistory()
    }

    func clearProxyPresentation() {
        self.runtimeRefreshGeneration += 1
        proxyGroups = []
        proxyDelaySamples = [:]
        proxyNodeTypes = [:]
        groupLatencyBatchID = nil
        groupLatencyLoading = []
        proxyLatencyTesting = []
        providerProxyCount = 0
        proxyProvidersDetail = [:]
        providerUpdating = []
    }

    func clearTrafficPresentationHistory() {
        displayUpTotal = 0
        displayDownTotal = 0
        trafficHistoryUp = []
        trafficHistoryDown = []
        trafficHistoryUp.reserveCapacity(historyMaxPoints)
        trafficHistoryDown.reserveCapacity(historyMaxPoints)
        lastTrafficSampleAt = nil
    }

    func resetTrafficTotalsForHiddenPanel() {
        displayUpTotal = 0
        displayDownTotal = 0
        lastTrafficSampleAt = nil
    }

    private func releasePanelCachedData() {
        connectionsStore.connectionsCount = 0
        connectionsStore.connections.removeAll(keepingCapacity: false)

        memory = MemorySnapshot(inuse: 0)

        proxyLatencyTesting.removeAll(keepingCapacity: false)

        providerRuleCount = 0
        rulesCount = 0
        ruleProviders.removeAll(keepingCapacity: false)
        ruleItems.removeAll(keepingCapacity: false)
    }

    func appendTrafficHistory(up: Int64, down: Int64) {
        trafficHistoryUp.append(max(0, up))
        trafficHistoryDown.append(max(0, down))

        if trafficHistoryUp.count > historyMaxPoints {
            trafficHistoryUp.removeFirst(trafficHistoryUp.count - historyMaxPoints)
        }
        if trafficHistoryDown.count > historyMaxPoints {
            trafficHistoryDown.removeFirst(trafficHistoryDown.count - historyMaxPoints)
        }
    }

    func updateTrafficTotals(from snapshot: TrafficSnapshot) {
        if let upTotal = snapshot.upTotal, let downTotal = snapshot.downTotal {
            displayUpTotal = max(0, upTotal)
            displayDownTotal = max(0, downTotal)
            lastTrafficSampleAt = Date()
            return
        }

        let now = Date()
        if let last = lastTrafficSampleAt {
            let delta = max(0, now.timeIntervalSince(last))
            displayUpTotal += Int64(Double(max(0, snapshot.up)) * delta)
            displayDownTotal += Int64(Double(max(0, snapshot.down)) * delta)
        }
        lastTrafficSampleAt = now
    }

    private func refreshLowFrequency() async {
        switch activeMenuTab {
        case .rules:
            await refreshProvidersAndRules()
        case .proxy, .system:
            if !self.isRemoteTarget {
                await self.refreshSystemProxyStatus()
            }
        case .serviceCheck, .connections, .logs:
            break
        }
    }

    func refreshProxyGroups() async {
        await runRefresh {
            let client = try self.clientOrThrow()
            let generation = self.runtimeRefreshGeneration
            async let groupsTask: ProxyGroupsResponse = client.request(.proxies)
            async let providersTask = self.fetchProxyProvidersSummarySafely(client: client)

            let (resolvedGroups, providersResult) = try await (groupsTask, providersTask)
            try Task.checkCancellation()
            guard client === self.apiClient, generation == self.runtimeRefreshGeneration else {
                throw CancellationError()
            }
            self.noteProxyProvidersAPIAvailability(error: providersResult.error)
            self.applyProxyGroupsResponse(resolvedGroups, proxyProviders: providersResult.providers)
        }
    }

    private func noteProxyProvidersAPIAvailability(error: Error?) {
        if let error {
            guard !self.proxyProvidersAPIUnavailableLogged else { return }
            self.proxyProvidersAPIUnavailableLogged = true
            self.appendLog(
                level: "info",
                message: tr("log.providers.api_unavailable", error.localizedDescription))
        } else if self.proxyProvidersAPIUnavailableLogged {
            self.proxyProvidersAPIUnavailableLogged = false
        }
    }

    private func applyProxyGroupsResponse(
        _ response: ProxyGroupsResponse,
        proxyProviders: [String: ProviderDetail] = [:])
    {
        let providerLookup = proxyProviders.isEmpty ? self.proxyProvidersDetail : proxyProviders
        let proxiesWithHealthcheckConfig = response.proxies.values.map { proxy in
            let provider = providerLookup[proxy.name]
            let resolvedTestURL = proxy.testUrl?.trimmedNonEmpty ?? provider?.testUrl?.trimmedNonEmpty
            let resolvedTimeout = proxy.timeout.flatMap { $0 > 0 ? $0 : nil }
                ?? provider?.timeout.flatMap { $0 > 0 ? $0 : nil }

            return ProxyGroup(
                name: proxy.name,
                type: proxy.type,
                now: proxy.now,
                all: proxy.all,
                testUrl: resolvedTestURL,
                timeout: resolvedTimeout,
                icon: proxy.icon,
                hidden: proxy.hidden,
                delayHistory: proxy.delayHistory)
        }

        let sortIndex = (response.proxies["GLOBAL"]?.all ?? []) + ["GLOBAL"]
        var sortIndexMap: [String: Int] = [:]
        for (index, name) in sortIndex.enumerated() where sortIndexMap[name] == nil {
            sortIndexMap[name] = index
        }

        let groups = proxiesWithHealthcheckConfig
            .enumerated()
            .filter { !$0.element.all.isEmpty }
            .sorted { lhs, rhs in
                let lhsOrder = sortIndexMap[lhs.element.name] ?? .max
                let rhsOrder = sortIndexMap[rhs.element.name] ?? .max

                if lhsOrder != rhsOrder {
                    return lhsOrder < rhsOrder
                }

                return lhs.element.name.localizedCaseInsensitiveCompare(rhs.element.name) == .orderedAscending
            }
            .map(\.element)

        var delaySamples: [String: [ProxyDelaySample]] = [:]
        var nodeTypes: [String: String] = [:]
        for proxy in response.proxies.values {
            if proxy.all.isEmpty, let type = proxy.type.trimmedNonEmpty {
                nodeTypes[proxy.name] = type
            }
            if !proxy.delayHistory.isEmpty {
                delaySamples[proxy.name] = proxy.delayHistory
            }
        }

        for provider in providerLookup.values {
            for node in provider.proxies ?? [] {
                if !node.delayHistory.isEmpty, delaySamples[node.name] == nil {
                    delaySamples[node.name] = node.delayHistory
                }
                if let type = node.type.trimmedNonEmpty, nodeTypes[node.name] == nil {
                    nodeTypes[node.name] = type
                }
            }
        }

        self.proxyGroups = groups
        self.validatePinnedProxyGroup(in: groups)
        self.proxyDelaySamples = Self.mergeProxyDelaySamples(
            api: delaySamples,
            previous: self.proxyDelaySamples)
        self.proxyNodeTypes = nodeTypes
    }

    private static func mergeProxyDelaySamples(
        api: [String: [ProxyDelaySample]],
        previous: [String: [ProxyDelaySample]]) -> [String: [ProxyDelaySample]]
    {
        var merged = api
        for (name, existing) in previous {
            merged[name] = ProxyDelayHistory.merge(api: api[name] ?? [], previous: existing)
        }
        return merged
    }

    func refreshConnections() async {
        let policy = self.desiredDataAcquisitionPolicy(panelPresented: isPanelPresented, activeTab: activeMenuTab)
        guard policy.enableConnectionsStream else {
            cancelStream(.connections)
            return
        }
        startConnectionsStream(intervalMilliseconds: policy.connectionsIntervalMilliseconds)
    }

    func refreshSystemProxyStatus() async {
        guard self.hasSystemProxyOpenIntent else {
            self.resetSystemProxyObservedState()
            return
        }

        guard !self.isProxySyncing else { return }
        self.checkSystemProxyConfiguration()
    }

    private func applyStreamPolicy(_ policy: DataAcquisitionPolicy) {
        self.syncStream(.traffic, enabled: policy.enableTrafficStream) { startTrafficStream() }
        self.syncStream(.memory, enabled: policy.enableMemoryStream) { startMemoryStream() }
        self.syncConnectionsStream(
            enabled: policy.enableConnectionsStream,
            intervalMilliseconds: policy.connectionsIntervalMilliseconds)
        self.syncStream(
            .logs,
            enabled: policy.enableLogsStream,
            forceRestart: currentLogsStreamLevel != logsStreamLevelFilter())
        {
            startLogsStream()
        }
    }

    private func syncConnectionsStream(enabled: Bool, intervalMilliseconds: Int?) {
        self.syncStream(
            .connections,
            enabled: enabled,
            forceRestart: currentConnectionsStreamIntervalMilliseconds != intervalMilliseconds)
        {
            startConnectionsStream(intervalMilliseconds: intervalMilliseconds)
        }
    }

    private func syncStream(
        _ kind: StreamKind,
        enabled: Bool,
        forceRestart: Bool = false,
        start: () -> Void)
    {
        guard enabled else {
            cancelStream(kind)
            return
        }
        guard forceRestart || webSocketTask(for: kind) == nil else { return }
        start()
    }
}

extension AppViewModel {
    func runRefresh(_ block: () async throws -> Void) async {
        do {
            self.ensureAPIClient()
            try await block()
            guard !Task.isCancelled else { return }
            if self.apiStatus != .healthy {
                self.apiStatus = .healthy
            }
            self.lastAPIRefreshErrorFingerprint = nil
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            if self.apiStatus != .degraded {
                self.apiStatus = .degraded
            }
            let fingerprint = "\(String(reflecting: type(of: error))):\(error.localizedDescription)"
            guard self.lastAPIRefreshErrorFingerprint != fingerprint else { return }
            self.lastAPIRefreshErrorFingerprint = fingerprint
            self.appendLog(level: "error", message: error.localizedDescription)
        }
    }

    func runNoResponseAction(_ name: String, operation: () async throws -> Void) async {
        do {
            ensureAPIClient()
            try await operation()
            appendLog(level: "info", message: tr("log.action.success", name))
        } catch {
            appendLog(level: "error", message: tr("log.action.failed", name, error.localizedDescription))
        }
    }
}
