import CoreFoundation
import Foundation
import IOKit.ps

/// Calls back as soon as macOS reports a power change: plugged in,
/// unplugged, charging started or stopped, or a new battery level
/// (`IOPSNotificationCreateRunLoopSource`). The Battery widget would
/// otherwise wait for the next 30-second sample.
public final class PowerSourceWatcher: @unchecked Sendable {
    private let onChange: @Sendable () -> Void
    private var source: CFRunLoopSource?
    private var lowPowerObserver: NSObjectProtocol?

    /// Watches on the main run loop until released.
    public init(onChange: @escaping @Sendable () -> Void) {
        self.onChange = onChange
        // Low Power Mode turned on or off (the Battery card's banner).
        lowPowerObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: nil
        ) { [onChange] _ in
            Log.monitoring.info("Low Power Mode changed")
            onChange()
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let created = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<PowerSourceWatcher>.fromOpaque(context).takeUnretainedValue().onChange()
        }, context)?.takeRetainedValue() else {
            Log.monitoring.error("Power source changes can't be watched; the Battery widget updates every sample")
            return
        }
        source = created
        CFRunLoopAddSource(CFRunLoopGetMain(), created, .defaultMode)
        Log.monitoring.info("Watching power source and Low Power Mode changes")
    }

    deinit {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode) }
        if let lowPowerObserver { NotificationCenter.default.removeObserver(lowPowerObserver) }
    }
}
