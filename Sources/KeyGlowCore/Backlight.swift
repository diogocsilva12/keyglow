import Foundation

/// The keyboard light operations the controller needs. Brightness is 0...1.
@MainActor
public protocol Backlight: AnyObject {
    var brightness: Double { get }
    var isAutoBrightnessEnabled: Bool { get }
    /// Pass `persist: false` for animation frames so macOS does not save each one as the user's setting.
    func setBrightness(_ value: Double, persist: Bool)
    func setAutoBrightness(_ enabled: Bool)
    func setIdleDimmingSuspended(_ suspended: Bool)
}

/// The built-in keyboard light, driven through Apple's private CoreBrightness framework.
/// There is no public API for this, so a macOS update can break it.
@MainActor
public final class SystemBacklight: Backlight {
    private let client: any KeyboardBrightnessClient
    private let keyboardID: UInt64

    /// Returns nil if this Mac has no built-in keyboard light, or if the private API has changed.
    public init?() {
        let path = "/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness"
        let copyIDs = NSSelectorFromString("copyKeyboardBacklightIDs")
        guard dlopen(path, RTLD_NOW) != nil,
              let clientClass = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type
        else { return nil }

        let object = clientClass.init()
        let required = [
            copyIDs,
            #selector(KeyboardBrightnessClient.isBuiltIn(_:)),
            #selector(KeyboardBrightnessClient.brightness(_:)),
            #selector(KeyboardBrightnessClient.setBrightness(_:fadeSpeed:commit:keyboard:)),
            #selector(KeyboardBrightnessClient.isAutoBrightnessEnabled(_:)),
            #selector(KeyboardBrightnessClient.enableAutoBrightness(_:keyboard:)),
            #selector(KeyboardBrightnessClient.suspendIdleDimming(_:keyboard:)),
        ]
        guard required.allSatisfy(object.responds(to:)) else { return nil }

        // Safe because every selector the protocol declares was checked above.
        let client = unsafeBitCast(object, to: (any KeyboardBrightnessClient).self)
        let ids = object.perform(copyIDs)?.takeRetainedValue() as? [NSNumber] ?? []
        for id in ids.map(\.uint64Value) where client.isBuiltIn(id) {
            self.client = client
            self.keyboardID = id
            return
        }
        return nil
    }

    public var brightness: Double { Double(client.brightness(keyboardID)) }

    public var isAutoBrightnessEnabled: Bool { client.isAutoBrightnessEnabled(keyboardID) }

    public func setBrightness(_ value: Double, persist: Bool) {
        _ = client.setBrightness(Float(value), fadeSpeed: 0, commit: persist, keyboard: keyboardID)
    }

    public func setAutoBrightness(_ enabled: Bool) {
        _ = client.enableAutoBrightness(enabled, keyboard: keyboardID)
    }

    public func setIdleDimmingSuspended(_ suspended: Bool) {
        _ = client.suspendIdleDimming(suspended, keyboard: keyboardID)
    }
}

/// The parts of CoreBrightness's `KeyboardBrightnessClient` class used here.
@objc private protocol KeyboardBrightnessClient {
    @objc(isKeyboardBuiltIn:) func isBuiltIn(_ id: UInt64) -> Bool
    @objc(brightnessForKeyboard:) func brightness(_ id: UInt64) -> Float
    @objc(setBrightness:fadeSpeed:commit:forKeyboard:)
    func setBrightness(_ value: Float, fadeSpeed: Int32, commit: Bool, keyboard: UInt64) -> Bool
    @objc(isAutoBrightnessEnabledForKeyboard:) func isAutoBrightnessEnabled(_ id: UInt64) -> Bool
    @objc(enableAutoBrightness:forKeyboard:) func enableAutoBrightness(_ enabled: Bool, keyboard: UInt64) -> Bool
    @objc(suspendIdleDimming:forKeyboard:) func suspendIdleDimming(_ suspended: Bool, keyboard: UInt64) -> Bool
}
