import AppKit
import XCTest
@testable import ClashBar

@MainActor
final class BrandIconRenderingTests: XCTestCase {
    func testIconStateFollowsCoreAndProxySwitches() {
        let cases: [(Bool, Bool, Bool, MenuBarIconState)] = [
            (false, false, false, .sleep),
            (false, true, false, .sleep),
            (false, false, true, .sleep),
            (false, true, true, .sleep),
            (true, false, false, .sleep),
            (true, true, false, .run),
            (true, false, true, .tun),
            (true, true, true, .tun),
        ]
        for (running, proxy, tun, expected) in cases {
            let display = self.display(running: running, proxy: proxy, tun: tun)
            XCTAssertEqual(display.iconState, expected)
            let warning = self.display(running: running, proxy: proxy, tun: tun, hasWarning: true)
            XCTAssertEqual(warning.iconState, .warning)
            XCTAssertNotEqual(display, warning)
        }
    }

    func testBrandImagesLoadWithPerStateRenderingAndTransparency() throws {
        let images: [(NSImage?, Bool)] = [
            (BrandIcon.appImage, false),
            (BrandIcon.headerImage(for: .sleep), true),
            (BrandIcon.headerImage(for: .run), false),
            (BrandIcon.headerImage(for: .tun), false),
            (BrandIcon.headerImage(for: .warning), false),
            (BrandIcon.runImage, true),
            (BrandIcon.sleepImage, true),
            (BrandIcon.tunImage, true),
            (BrandIcon.warningImage, true),
        ]
        for (image, isTemplate) in images {
            let source = try XCTUnwrap(image)
            XCTAssertEqual(source.isTemplate, isTemplate)
            let data = try XCTUnwrap(source.tiffRepresentation)
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
            XCTAssertTrue(bitmap.hasAlpha)
            XCTAssertLessThan(try XCTUnwrap(bitmap.colorAt(x: 0, y: 0)).alphaComponent, 0.01)
        }
    }

    func testAllStatesRenderAsNeutralTemplatesInBothAppearances() throws {
        _ = NSApplication.shared
        let renderer = StatusItemContentView()
        for appearanceName in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: appearanceName))
            for mode in [StatusBarDisplayMode.iconOnly, .iconAndSpeed] {
                for display in [
                    self.display(mode: mode, proxy: false),
                    self.display(mode: mode),
                    self.display(mode: mode, proxy: false, tun: true),
                    self.display(mode: mode, hasWarning: true),
                ] {
                    renderer.apply(display: display, appearance: appearance)
                    let image = try XCTUnwrap(renderer.image)
                    XCTAssertTrue(image.isTemplate)
                    let iconWidth: CGFloat = display.iconState == .tun ? 28 : 24
                    XCTAssertEqual(image.size.width, iconWidth + (mode == .iconAndSpeed ? 43 : 0))
                    XCTAssertEqual(try self.coloredPixelCount(image), 0)
                    let bitmap = try self.bitmap(image)
                    let topEdgeAlpha = try (0..<min(72, bitmap.pixelsWide)).map { column in
                        try XCTUnwrap(bitmap.colorAt(x: column, y: 0)).alphaComponent
                    }.max() ?? 0
                    XCTAssertLessThan(topEdgeAlpha, 0.99, "The icon should fit without clipping its ears")
                    try self.savePreview(image, name: "\(appearanceName.rawValue)-\(mode.rawValue)-\(display.iconState)")
                }
            }
        }
    }

    func testSwitchingStatesKeepsTemplateRendering() throws {
        _ = NSApplication.shared
        let renderer = StatusItemContentView()
        let displays = [
            self.display(proxy: false),
            self.display(),
            self.display(hasWarning: true),
            self.display(proxy: false, tun: true),
            self.display(proxy: false),
        ]
        for display in displays {
            renderer.apply(display: display)
            let image = try XCTUnwrap(renderer.image)
            XCTAssertTrue(image.isTemplate)
        }
    }

    func testMenuBarEyesCheeksAndBadgeCutouts() throws {
        // Points are relative to the exported PNG at a width of 36 units.
        let cases: [(image: NSImage?, clear: [(Int, Int)], solid: [(Int, Int)])] = [
            (BrandIcon.runImage, [(14, 19), (23, 18)], [(18, 19), (26, 23)]),
            (BrandIcon.sleepImage, [(13, 22), (23, 22)], [(18, 22), (26, 25)]),
            (BrandIcon.tunImage, [(9, 19), (17, 18), (21, 21)], [(13, 18), (27, 24)]),
            (BrandIcon.warningImage, [(9, 18), (17, 17), (19, 21), (26, 21), (26, 27)], [(13, 18), (30, 27)]),
        ]
        for artwork in cases {
            let source = try XCTUnwrap(artwork.image)
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(source.tiffRepresentation)))
            func alpha(at point: (Int, Int)) throws -> CGFloat {
                let x = point.0 * bitmap.pixelsWide / 36
                let y = point.1 * bitmap.pixelsWide / 36
                return try XCTUnwrap(bitmap.colorAt(x: x, y: y)).alphaComponent
            }
            for point in artwork.clear {
                XCTAssertLessThan(try alpha(at: point), 0.05)
            }
            for point in artwork.solid {
                XCTAssertGreaterThan(try alpha(at: point), 0.95)
            }
        }
    }

    func testPanelSleepUsesLatestMenuBarTemplateArtwork() throws {
        let panel = try XCTUnwrap(BrandIcon.headerImage(for: .sleep))
        let menuBar = try XCTUnwrap(BrandIcon.sleepImage)
        XCTAssertFalse(panel === menuBar)
        XCTAssertEqual(panel.tiffRepresentation, menuBar.tiffRepresentation)
        XCTAssertTrue(panel.isTemplate)
    }

    func testPanelWarningSharesMenuBarWarningSilhouette() throws {
        let panel = try XCTUnwrap(BrandIcon.headerImage(for: .warning))
        let menuBar = try XCTUnwrap(BrandIcon.warningImage)
        let panelBitmap = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(panel.tiffRepresentation)))
        let menuBarBitmap = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(menuBar.tiffRepresentation)))

        XCTAssertEqual(panelBitmap.pixelsWide, menuBarBitmap.pixelsWide)
        XCTAssertEqual(panelBitmap.pixelsHigh, menuBarBitmap.pixelsHigh)
        for row in 0..<panelBitmap.pixelsHigh {
            for column in 0..<panelBitmap.pixelsWide {
                let panelAlpha = try XCTUnwrap(panelBitmap.colorAt(x: column, y: row)).alphaComponent
                let menuBarAlpha = try XCTUnwrap(menuBarBitmap.colorAt(x: column, y: row)).alphaComponent
                XCTAssertEqual(panelAlpha, menuBarAlpha, accuracy: 1 / 255)
            }
        }
    }

    func testIconInkFitsEighteenPointsAndStaysVerticallyCentered() throws {
        _ = NSApplication.shared
        let renderer = StatusItemContentView()
        for display in [self.display(proxy: false), self.display(), self.display(tun: true), self.display(hasWarning: true)] {
            renderer.apply(display: display)
            let image = try XCTUnwrap(renderer.image)
            for bitmap in image.representations.compactMap({ $0 as? NSBitmapImageRep }) {
                let scale = CGFloat(bitmap.pixelsHigh) / image.size.height
                var occupiedRows: [Int] = []
                for row in 0..<bitmap.pixelsHigh {
                    for column in 0..<bitmap.pixelsWide {
                        if try XCTUnwrap(bitmap.colorAt(x: column, y: row)).alphaComponent > 0.1 {
                            occupiedRows.append(row)
                            break
                        }
                    }
                }
                let firstRow = try XCTUnwrap(occupiedRows.first)
                let lastRow = try XCTUnwrap(occupiedRows.last)
                let height = CGFloat(lastRow - firstRow + 1) / scale
                XCTAssertGreaterThan(height, 15)
                XCTAssertLessThanOrEqual(height, 18 + 1 / scale)
                let center = CGFloat(firstRow + lastRow + 1) / (2 * scale)
                XCTAssertEqual(center, image.size.height / 2, accuracy: 1)
            }
        }
    }

    func testSpeedTextAdaptsToMenuBarAppearance() throws {
        _ = NSApplication.shared
        let renderer = StatusItemContentView()
        var brightness: [CGFloat] = []
        for appearanceName in [NSAppearance.Name.aqua, .darkAqua] {
            renderer.apply(display: self.display(mode: .speedOnly), appearance: try XCTUnwrap(NSAppearance(named: appearanceName)))
            let bitmap = try self.bitmap(try XCTUnwrap(renderer.image))
            var values: [CGFloat] = []
            for row in 0..<bitmap.pixelsHigh {
                for column in 0..<bitmap.pixelsWide {
                    let color = try XCTUnwrap(bitmap.colorAt(x: column, y: row)?.usingColorSpace(.deviceRGB))
                    if color.alphaComponent > 0.8 {
                        values.append((color.redComponent + color.greenComponent + color.blueComponent) / 3)
                    }
                }
            }
            XCTAssertFalse(values.isEmpty)
            brightness.append(values.reduce(0, +) / CGFloat(max(values.count, 1)))
        }
        XCTAssertGreaterThan(brightness[1] - brightness[0], 0.5)
    }

    func testStatusItemIgnoresSnapshotAppearanceAndRendersLatestTraffic() async throws {
        let application = NSApplication.shared
        let originalAppearance = application.appearance
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let session = URLSession(configuration: .ephemeral)
        let displayModeKey = "clashbar.statusbar.display.mode"
        let originalMode = UserDefaults.standard.object(forKey: displayModeKey)
        defer {
            application.appearance = originalAppearance
            UserDefaults.standard.set(originalMode, forKey: displayModeKey)
            session.invalidateAndCancel()
            try? FileManager.default.removeItem(at: root)
        }

        let directory = WorkingDirectoryManager(homeDirectory: root)
        let model = AppViewModel(dependencies: AppDependencies(
            processManager: MihomoProcessManager(workingDirectoryManager: directory),
            configService: ConfigService(
                configManager: ConfigDirectoryManager(workingDirectoryManager: directory),
                configImportService: ConfigImportService()),
            systemProxyService: SystemProxyService(),
            tunPermissionService: TunPermissionService(),
            launchAtLoginService: AppLaunchService(),
            workingDirectoryManager: directory,
            networkReachabilityMonitor: NetworkReachabilityMonitor(),
            ssidMonitorService: SSIDMonitorService(),
            remoteMachineStore: RemoteMachineStore(session: session, defaults: defaults),
            proxyGroupIconCache: ProxyGroupIconCache(iconDirectory: directory.iconDirectoryURL, session: session),
            webUIAssetService: WebUIAssetService(workingDirectoryManager: directory, session: session),
            clashbarLogStore: AppLogStore(logFileURL: directory.logsDirectoryURL.appendingPathComponent("clashbar.log")),
            mihomoLogStore: AppLogStore(logFileURL: directory.logsDirectoryURL.appendingPathComponent("mihomo.log"))))
        model.statusText = "Running"
        model.statusBarDisplayMode = .speedOnly

        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let button = try XCTUnwrap(statusItem.button)
        let light = try XCTUnwrap(NSAppearance(named: .aqua))
        let dark = try XCTUnwrap(NSAppearance(named: .darkAqua))
        button.appearance = light

        let controller = StatusItemController(appViewModel: model, statusItem: statusItem, openDashboard: {})
        defer { controller.shutdown() }
        let lightImage = try XCTUnwrap(button.image)
        for _ in 0..<10 {
            button.appearance = dark
            button.appearance = light
        }
        try await Task.sleep(for: .milliseconds(1100))
        XCTAssertTrue(button.image === lightImage)

        button.appearance = dark
        try await Task.sleep(for: .milliseconds(1100))
        let darkImage = try XCTUnwrap(button.image)
        XCTAssertFalse(darkImage === lightImage)
        XCTAssertNotEqual(darkImage.tiffRepresentation, lightImage.tiffRepresentation)

        model.trafficStore.traffic = .init(up: 12 * 1024, down: 34 * 1024)
        try await Task.sleep(for: .milliseconds(1100))
        let trafficImage = try XCTUnwrap(button.image)
        XCTAssertFalse(trafficImage === darkImage)
        XCTAssertNotEqual(trafficImage.tiffRepresentation, darkImage.tiffRepresentation)

        model.trafficStore.traffic = .init(up: 0, down: 0)
        model.trafficStore.traffic = .init(up: 12 * 1024, down: 34 * 1024)
        try await Task.sleep(for: .milliseconds(1100))
        XCTAssertTrue(button.image === trafficImage)
    }

    private func display(
        mode: StatusBarDisplayMode = .iconOnly,
        running: Bool = true,
        proxy: Bool = true,
        tun: Bool = false,
        hasWarning: Bool = false) -> MenuBarDisplay
    {
        MenuBarDisplay(
            mode: mode,
            symbolName: "bolt.horizontal.circle.fill",
            speedLines: mode == .iconOnly ? nil : MenuBarSpeedLines(up: "12K↑", down: "34K↓"),
            isRunning: running,
            isSystemProxyEnabled: proxy,
            isTunEnabled: tun,
            hasWarning: hasWarning)
    }

    private func bitmap(_ image: NSImage) throws -> NSBitmapImageRep {
        try XCTUnwrap(image.representations.compactMap { $0 as? NSBitmapImageRep }.last)
    }

    private func coloredPixelCount(_ image: NSImage) throws -> Int {
        let bitmap = try self.bitmap(image)
        var count = 0
        for row in 0..<bitmap.pixelsHigh {
            for column in 0..<bitmap.pixelsWide {
                let color = try XCTUnwrap(bitmap.colorAt(x: column, y: row)?.usingColorSpace(.deviceRGB))
                let components = [color.redComponent, color.greenComponent, color.blueComponent]
                if color.alphaComponent > 0.5,
                   (components.max() ?? 0) - (components.min() ?? 0) > 0.02
                {
                    count += 1
                }
            }
        }
        return count
    }

    private func savePreview(_ image: NSImage, name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["CLASHBAR_ICON_PREVIEW_DIR"] else { return }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try XCTUnwrap(try self.bitmap(image).representation(using: .png, properties: [:]))
        try data.write(to: directory.appendingPathComponent("\(name).png"))
    }
}
