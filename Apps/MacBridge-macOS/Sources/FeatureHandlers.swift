import AgentAutomation
import AgentCapabilities
import AgentCatalog
import AgentHost
import AgentMonitoring
import AgentRuntime
import AgentStore
import AppKit
import BridgeProtocol

/// Registers the feature packages' handlers with the router (docs 3.4).
/// Each phase adds its handlers here.
enum FeatureHandlers {
    /// Kept for the app's lifetime.
    @MainActor private static var powerWatcher: PowerSourceWatcher?
    /// The Claude widget's state; Settings › Claude tells it when the link changes.
    @MainActor static let claudeUsage = ClaudeUsageState()
    /// The Antigravity widget's state; Settings › Antigravity checks through it.
    @MainActor static let antigravityUsage = AntigravityUsageState()
    /// The Bluetooth widget's devices (IOBluetooth runs on the main thread).
    @MainActor private static let bluetoothDevices = BluetoothDevices()

    @MainActor
    static func register(with controller: AgentController, controls settings: ControlSettingsStore, developer: DeveloperSettingsStore,
                         webhooks: WebhookStore, webhookRunner: WebhookRunner) -> AutomationEngine {
        let metrics = MetricsHub()
        controller.register(metrics)
        // Plugging in or unplugging shows on the iPhone at once, not at the next sample.
        powerWatcher = PowerSourceWatcher { Task { await metrics.sampleNow(.power) } }
        let state = StateHub()
        let controls = ControlsHandler(controls: MacSystemControls(), settings: { await MainActor.run { settings.settings } })
        settings.onChange = { Task { await controls.settingsChanged() } }
        controller.register(controls)
        let developerHandler = DeveloperHandler(settings: { await MainActor.run { developer.settings } })
        developer.onChange = { Task { await developerHandler.settingsChanged() } }
        controller.register(developerHandler)
        let servers = ServersHandler()
        controller.register(servers)
        let bluetooth = BluetoothHandler(sources: .system(bluetoothDevices))
        bluetoothDevices.onChange = { bluetooth.deviceChanged() }
        controller.register(bluetooth)
        let macLock = MacLockHandler()
        controller.register(macLock)
        Task {
            await state.add(controls)
            await state.add(developerHandler)
            await state.add(DiskVolumeState())
            await state.add(claudeUsage)
            await state.add(antigravityUsage)
            await state.add(servers)
            await state.add(bluetooth)
            await state.add(macLock)
        }
        controller.register(state)
        // Automations (FR-10, docs 6.8).
        let audit = controller.dependencies.audit
        let engine = AutomationEngine(storage: AutomationFiles(), hooks: AutomationEngine.Hooks(
            grants: { owner in
                owner == Automation.localOwner ? LocalOwner.grants : await controller.grants(ofOwner: owner)
            },
            metric: { await metrics.current($0) },
            appRunning: { id in !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty },
            alert: { MacAlerts.show($0) },
            audit: audit))
        controller.register(engine)
        let macros = MacroState(engine: engine)
        Task {
            await state.add(macros)
            await engine.start()
        }
        controller.onServerStarted.append { server in await engine.attach(server.router) }
        controller.onDeviceRemoved.append { id in
            await engine.ownerRemoved(id)
            macros.changed()
        }
        controller.onEvent.append { name in await engine.event(name) }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: nil) { note in
            guard let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier else { return }
            Task { await engine.appLaunched(id) }
        }
        webhookRunner.configure(engine: engine, store: webhooks)

        do {
            let catalog = try CatalogHandler(widgets: MonitoringWidgets.all + ControlWidgets.all + DeveloperWidgets.all
                                             + ClaudeWidgets.all + AntigravityWidgets.all + ServersWidgets.all
                                             + BluetoothWidgets.all + MacLockWidgets.all + [AutomationWidgets.macros])
            controller.register(catalog)
        } catch {
            Log.app.fault("The widget catalog couldn't be encoded; ui.catalog is not registered: \(String(describing: error), privacy: .public)")
        }
        controller.register(DashboardsHandler(folder: AgentPaths.applicationSupport, signer: KeychainStoreKey()) {
            [WidgetCatalog.firstDashboard(monitoring: MonitoringWidgets.all, controls: ControlWidgets.all)]
        })
        Log.app.info("Feature handlers registered (metrics, state, controls, developer, automations, catalog, dashboards)")
        return engine
    }
}

/// Starts and stops the webhook listener as the settings change (docs 6.9).
@MainActor
final class WebhookRunner {
    private var listener: WebhookListener?

    func configure(engine: AutomationEngine, store: WebhookStore) {
        store.onChange = { [weak self, weak store] in
            guard let self, let store else { return }
            self.apply(engine: engine, store: store)
        }
        apply(engine: engine, store: store)
    }

    private func apply(engine: AutomationEngine, store: WebhookStore) {
        listener?.stop()
        listener = nil
        guard store.settings.enabled else {
            Log.app.info("Webhooks are off; no listener")
            return
        }
        let entries = store.settings.hooks
        let listener = WebhookListener(hooks: { WebhookStore.hooks(entries) }, fire: { id in
            // A hook only starts the automation it was made for.
            guard entries.contains(where: { $0.id == id }) else { return false }
            return await engine.webhook(id)
        })
        self.listener = listener
        let port = store.settings.port
        Log.app.info("Starting the webhook listener with \(entries.count, privacy: .public) hooks")
        Task {
            do {
                _ = try await listener.start(port: port)
            } catch {
                Log.app.error("Webhook listener didn't start on port \(port, privacy: .public): \(String(describing: error), privacy: .public)")
            }
        }
    }
}
