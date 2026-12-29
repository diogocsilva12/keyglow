import CoreGraphics
import Foundation
import IOKit

/// Reports that a key was pressed or the pointer was used, never which key or where.
@MainActor
public protocol KeyPressDetector: AnyObject {
    /// True if a key has gone down since the last call.
    func wasKeyPressed() -> Bool
    /// True if a trackpad or mouse has moved, clicked or scrolled since the last call.
    func wasPointerUsed() -> Bool
}

/// Detects presses on the built-in keyboard, and use of any trackpad or mouse, from totals macOS
/// already keeps. It receives no events, so it cannot see what is typed and needs no Input
/// Monitoring permission.
@MainActor
public final class BuiltInKeyPressDetector: KeyPressDetector {
    private let keyboard: io_service_t
    private var lastCount: UInt32
    private var lastPointerCounts: [UInt32]

    public init() {
        let matching: [String: Any] = [
            kIOProviderClassKey: "IOHIDEventService",
            kIOPropertyMatchKey: ["Built-In": true, "PrimaryUsagePage": 1, "PrimaryUsage": 6],
        ]
        keyboard = IOServiceGetMatchingService(kIOMainPortDefault, matching as CFDictionary)
        lastCount = Self.keyDownCount
        lastPointerCounts = Self.pointerCounts
    }

    public func wasKeyPressed() -> Bool {
        let count = Self.keyDownCount
        guard count != lastCount else { return false }
        lastCount = count
        // The count covers every keyboard. It was this one if its own last event is just as recent.
        guard let age = secondsSinceLastEvent() else { return false }
        return age < 0.15
    }

    public func wasPointerUsed() -> Bool {
        let counts = Self.pointerCounts
        defer { lastPointerCounts = counts }
        return counts != lastPointerCounts
    }

    private static var keyDownCount: UInt32 {
        CGEventSource.counterForEventType(.hidSystemState, eventType: .keyDown)
    }

    private static var pointerCounts: [UInt32] {
        let types: [CGEventType] = [
            .mouseMoved, .scrollWheel, .leftMouseDown, .rightMouseDown, .otherMouseDown,
            .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
        ]
        return types.map { CGEventSource.counterForEventType(.hidSystemState, eventType: $0) }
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
