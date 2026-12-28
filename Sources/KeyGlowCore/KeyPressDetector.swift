import CoreGraphics
import Foundation
import IOKit

/// Reports that a key was pressed, never which one.
@MainActor
public protocol KeyPressDetector: AnyObject {
    /// True if a key has gone down since the last call.
    func wasKeyPressed() -> Bool
}

/// Detects presses on the built-in keyboard from totals macOS already keeps.
/// It receives no key events, so it cannot see what is typed and needs no Input Monitoring permission.
@MainActor
public final class BuiltInKeyPressDetector: KeyPressDetector {
    private let keyboard: io_service_t
    private var lastCount: UInt32

    public init() {
        let matching: [String: Any] = [
            kIOProviderClassKey: "IOHIDEventService",
            kIOPropertyMatchKey: ["Built-In": true, "PrimaryUsagePage": 1, "PrimaryUsage": 6],
        ]
        keyboard = IOServiceGetMatchingService(kIOMainPortDefault, matching as CFDictionary)
        lastCount = Self.keyDownCount
    }

    public func wasKeyPressed() -> Bool {
        let count = Self.keyDownCount
        guard count != lastCount else { return false }
        lastCount = count
        // The count covers every keyboard. It was this one if its own last event is just as recent.
        guard let age = secondsSinceLastEvent() else { return false }
        return age < 0.15
    }

    private static var keyDownCount: UInt32 {
        CGEventSource.counterForEventType(.hidSystemState, eventType: .keyDown)
    }

    private func secondsSinceLastEvent() -> Double? {
        var clients: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(keyboard, kIOServicePlane, &clients) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(clients) }

        var ages: [Double] = []
        while case let client = IOIteratorNext(clients), client != 0 {
            defer { IOObjectRelease(client) }
            let state = IORegistryEntryCreateCFProperty(client, "DebugState" as CFString, nil, 0)?
                .takeRetainedValue() as? [String: Any]
            // Despite its name, this is the time in nanoseconds since the last event.
            if let nanoseconds = state?["LastEventTime"] as? NSNumber {
                ages.append(nanoseconds.doubleValue / 1_000_000_000)
            }
        }
        return ages.min()
    }
}
