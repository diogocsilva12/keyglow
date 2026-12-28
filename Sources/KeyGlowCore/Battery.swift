import Foundation
import IOKit.ps

@MainActor
public protocol Battery: AnyObject {
    /// True while the Mac runs on a nearly empty battery.
    var isLow: Bool { get }
    var onChange: (() -> Void)? { get set }
}

@MainActor
public final class SystemBattery: Battery {
    /// The level at which macOS warns about a low battery too.
    private static let lowLevel = 0.2

    /// Kept here because the light asks on every frame, and asking macOS that often would cost power.
    public private(set) var isLow = readIsLow()
    public var onChange: (() -> Void)?

    public init() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let battery = Unmanaged<SystemBattery>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { battery.update() }
        }, context)
        // The app keeps its battery for as long as it runs, so the source is never removed.
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source.takeRetainedValue(), .commonModes) }
    }

    private func update() {
        let isLow = Self.readIsLow()
        guard isLow != self.isLow else { return }
        self.isLow = isLow
        onChange?()
    }

    private static func readIsLow() -> Bool {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let sources = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
        return sources.contains { source in
            let details = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]
            return isLow(details ?? [:])
        }
    }

    static func isLow(_ details: [String: Any]) -> Bool {
        guard details[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
              details[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue,
              let charge = details[kIOPSCurrentCapacityKey] as? Int,
              let capacity = details[kIOPSMaxCapacityKey] as? Int, capacity > 0 else { return false }
        return Double(charge) / Double(capacity) <= lowLevel
    }
}
