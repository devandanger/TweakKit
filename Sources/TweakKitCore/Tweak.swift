import Foundation

public protocol TweakValue: CustomStringConvertible {
    static func parse(_ value: String) -> Self?
    static func validate(_ value: Self, constraints: TweakConstraints<Self>) -> TweakError?
}

public extension TweakValue {
    static func validate(_ value: Self, constraints: TweakConstraints<Self>) -> TweakError? {
        nil
    }
}

extension TweakValue where Self: LosslessStringConvertible {
    public static func parse(_ value: String) -> Self? {
        Self(value)
    }
}

extension String: TweakValue {
    public static func parse(_ value: String) -> String? {
        value
    }
}

extension Bool: TweakValue {
    public static func parse(_ value: String) -> Bool? {
        switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "true", "1", "yes", "y", "on":
            return true
        case "false", "0", "no", "n", "off":
            return false
        default:
            return nil
        }
    }
}

extension Int: TweakValue {
    public static func validate(_ value: Int, constraints: TweakConstraints<Int>) -> TweakError? {
        validateNumeric(value, constraints: constraints)
    }
}

extension Double: TweakValue {
    public static func validate(_ value: Double, constraints: TweakConstraints<Double>) -> TweakError? {
        validateNumeric(value, constraints: constraints)
    }
}

public protocol TweakNumeric: Comparable, CustomStringConvertible {
    var asDouble: Double { get }
    static func fromDouble(_ value: Double) -> Self?
}

extension Double: TweakNumeric {
    public var asDouble: Double { self }

    public static func fromDouble(_ value: Double) -> Double? {
        value
    }
}

extension Int: TweakNumeric {
    public var asDouble: Double { Double(self) }

    public static func fromDouble(_ value: Double) -> Int? {
        let rounded = value.rounded()
        guard abs(value - rounded) < 0.000_000_1 else {
            return nil
        }
        return Int(rounded)
    }
}

public struct TweakConstraints<T> {
    public let min: T?
    public let max: T?
    public let step: T?

    public init(min: T? = nil, max: T? = nil, step: T? = nil) {
        self.min = min
        self.max = max
        self.step = step
    }
}

public enum TweakError: Error, CustomStringConvertible {
    case invalidValue(String)
    case outOfRange(min: String?, max: String?)
    case stepMismatch(step: String)

    public var description: String {
        switch self {
        case .invalidValue(let value):
            return "Invalid value: \(value)"
        case .outOfRange(let min, let max):
            return "Value out of range (min: \(min ?? "-") max: \(max ?? "-") )"
        case .stepMismatch(let step):
            return "Value must align to step \(step)"
        }
    }
}

public final class Tweak<T: TweakValue>: AnyTweakable, @unchecked Sendable {
    public let key: TweakKey
    public let defaultValue: T
    public let constraints: TweakConstraints<T>?
    public let typeName: String

    private let registry: TweakRegistry
    private let lock = NSLock()
    private var overrideValue: T?

    public var currentValue: T {
        lock.lock()
        defer { lock.unlock() }
        return overrideValue ?? defaultValue
    }

    public var defaultValueString: String {
        defaultValue.description
    }

    public var currentValueString: String {
        currentValue.description
    }

    public var constraintsInfo: TweakConstraintInfo? {
        guard let constraints else {
            return nil
        }
        return TweakConstraintInfo(
            min: constraints.min?.description,
            max: constraints.max?.description,
            step: constraints.step?.description
        )
    }

    public init(
        _ key: TweakKey,
        defaultValue: T,
        constraints: TweakConstraints<T>? = nil,
        registry: TweakRegistry = .shared
    ) {
        self.key = key
        self.defaultValue = defaultValue
        self.constraints = constraints
        self.registry = registry
        self.typeName = String(describing: T.self)

        registry.register(self)
    }

    @discardableResult
    public func set(_ value: T, source: TweakEventSource = .code) -> Result<Void, Error> {
        if let error = validate(value) {
            return .failure(error)
        }
        let (oldValue, newValue) = replaceOverride(with: value)

        if oldValue.description != newValue.description {
            let event = TweakEvent(
                key: key,
                oldValueString: oldValue.description,
                newValueString: newValue.description,
                source: source
            )
            registry.record(event)
        }
        return .success(())
    }

    public func reset(source: TweakEventSource = .code) -> Bool {
        guard let (oldValue, newValue) = clearOverride() else {
            return false
        }
        let event = TweakEvent(
            key: key,
            oldValueString: oldValue.description,
            newValueString: newValue.description,
            source: source
        )
        registry.record(event)
        return true
    }

    public func setFromString(_ valueString: String) -> Result<Void, Error> {
        guard let parsed = T.parse(valueString) else {
            return .failure(TweakError.invalidValue(valueString))
        }
        if let error = validate(parsed) {
            return .failure(error)
        }
        _ = replaceOverride(with: parsed)
        return .success(())
    }

    public func reset() -> Bool {
        clearOverride() != nil
    }

    private func validate(_ value: T) -> TweakError? {
        guard let constraints else {
            return nil
        }
        return T.validate(value, constraints: constraints)
    }

    private func replaceOverride(with value: T?) -> (T, T) {
        lock.lock()
        defer { lock.unlock() }
        let oldValue = overrideValue ?? defaultValue
        overrideValue = value
        let newValue = overrideValue ?? defaultValue
        return (oldValue, newValue)
    }

    private func clearOverride() -> (T, T)? {
        lock.lock()
        defer { lock.unlock() }
        guard let oldValue = overrideValue else {
            return nil
        }
        overrideValue = nil
        return (oldValue, defaultValue)
    }
}

private func validateNumeric<T: TweakNumeric>(
    _ value: T,
    constraints: TweakConstraints<T>
) -> TweakError? {
    if let min = constraints.min, value < min {
        return .outOfRange(min: min.description, max: constraints.max?.description)
    }
    if let max = constraints.max, value > max {
        return .outOfRange(min: constraints.min?.description, max: max.description)
    }
    guard let step = constraints.step else {
        return nil
    }
    let base = constraints.min?.asDouble ?? 0
    let delta = value.asDouble - base
    let remainder = delta.truncatingRemainder(dividingBy: step.asDouble)
    let epsilon = 0.000_000_1
    let isAligned = abs(remainder) < epsilon || abs(remainder - step.asDouble) < epsilon
    if isAligned {
        return nil
    }
    return .stepMismatch(step: step.description)
}
