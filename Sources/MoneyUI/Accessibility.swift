import SwiftUI

// The system's accessibility settings, each with a switch that turns it on for pictures.
// SwiftUI's own values cannot be set.

private struct ForceReduceMotionKey: EnvironmentKey { static let defaultValue = false }
private struct ForceReduceTransparencyKey: EnvironmentKey { static let defaultValue = false }
private struct ForceIncreaseContrastKey: EnvironmentKey { static let defaultValue = false }

public extension EnvironmentValues {
    var forceReduceMotion: Bool {
        get { self[ForceReduceMotionKey.self] }
        set { self[ForceReduceMotionKey.self] = newValue }
    }
    var forceReduceTransparency: Bool {
        get { self[ForceReduceTransparencyKey.self] }
        set { self[ForceReduceTransparencyKey.self] = newValue }
    }
    var forceIncreaseContrast: Bool {
        get { self[ForceIncreaseContrastKey.self] }
        set { self[ForceIncreaseContrastKey.self] = newValue }
    }
}

/// May this view move? No with Reduce Motion, and no while pictures are drawn.
/// `@MayMove private var mayMove`
@propertyWrapper public struct MayMove: DynamicProperty {
    @Environment(\.accessibilityReduceMotion) private var system
    @Environment(\.forceReduceMotion) private var forced
    public init() {}
    public var wrappedValue: Bool { !system && !forced }
}

/// May what is behind show through? No with Reduce Transparency.
@propertyWrapper public struct SeesThrough: DynamicProperty {
    @Environment(\.accessibilityReduceTransparency) private var system
    @Environment(\.forceReduceTransparency) private var forced
    public init() {}
    public var wrappedValue: Bool { !system && !forced }
}

/// Yes with Increase Contrast.
@propertyWrapper public struct WantsContrast: DynamicProperty {
    @Environment(\.colorSchemeContrast) private var system
    @Environment(\.forceIncreaseContrast) private var forced
    public init() {}
    public var wrappedValue: Bool { system == .increased || forced }
}
