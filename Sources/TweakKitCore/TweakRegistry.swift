import Foundation

public typealias TweakEventHandler = @Sendable (TweakEvent) -> Void

public final class TweakRegistry: @unchecked Sendable {
    public static let shared = TweakRegistry()

    private struct Observer {
        let queue: DispatchQueue
        let handler: TweakEventHandler
    }

    private let queue = DispatchQueue(label: "TweakKit.Registry")
    private var tweaks: [TweakKey: AnyTweakable] = [:]
    private var observers: [UUID: Observer] = [:]
    private let historyCapacity = 100
    private var storedLastTweak: TweakEvent?
    private var storedHistory: [TweakEvent] = []

    public var lastTweak: TweakEvent? {
        queue.sync { storedLastTweak }
    }

    public var history: [TweakEvent] {
        queue.sync { storedHistory }
    }

    private init() {}

    public func register(_ tweak: AnyTweakable) {
        queue.sync {
            tweaks[tweak.key] = tweak
        }
    }

    public func get(_ key: TweakKey) -> AnyTweakable? {
        queue.sync {
            tweaks[key]
        }
    }

    @discardableResult
    public func set(_ key: TweakKey, valueString: String, source: TweakEventSource) -> Result<Void, Error> {
        guard let tweak = get(key) else {
            return .failure(TweakError.invalidValue("Unknown key: \(key)"))
        }
        let oldValueString = tweak.currentValueString
        let result = tweak.setFromString(valueString)
        switch result {
        case .success:
            let newValueString = tweak.currentValueString
            if oldValueString != newValueString {
                let event = TweakEvent(
                    key: key,
                    oldValueString: oldValueString,
                    newValueString: newValueString,
                    source: source
                )
                record(event)
            }
            return .success(())
        case .failure:
            return result
        }
    }

    @discardableResult
    public func reset(_ key: TweakKey, source: TweakEventSource) -> Result<Void, Error> {
        guard let tweak = get(key) else {
            return .failure(TweakError.invalidValue("Unknown key: \(key)"))
        }
        let oldValueString = tweak.currentValueString
        let didReset = tweak.reset()
        guard didReset else {
            return .success(())
        }
        let newValueString = tweak.currentValueString
        if oldValueString != newValueString {
            let event = TweakEvent(
                key: key,
                oldValueString: oldValueString,
                newValueString: newValueString,
                source: source
            )
            record(event)
        }
        return .success(())
    }

    public func list(filter: String? = nil) -> [AnyTweakable] {
        let allTweaks = queue.sync {
            Array(tweaks.values)
        }
        let filtered = allTweaks.filter { tweak in
            guard let filter, !filter.isEmpty else {
                return true
            }
            return tweak.key.localizedCaseInsensitiveContains(filter)
        }
        return filtered.sorted { $0.key < $1.key }
    }

    public func addObserver(_ handler: @escaping @MainActor @Sendable (TweakEvent) -> Void) -> UUID {
        let id = UUID()
        queue.sync {
            observers[id] = Observer(queue: .main, handler: { event in
                Task { @MainActor in
                    handler(event)
                }
            })
        }
        return id
    }

    public func addObserver(queue observerQueue: DispatchQueue, _ handler: @escaping TweakEventHandler) -> UUID {
        let id = UUID()
        queue.sync {
            observers[id] = Observer(queue: observerQueue, handler: handler)
        }
        return id
    }

    public func removeObserver(_ id: UUID) {
        _ = queue.sync {
            observers.removeValue(forKey: id)
        }
    }

    func record(_ event: TweakEvent) {
        let registeredObservers: [Observer] = queue.sync {
            storedLastTweak = event
            storedHistory.append(event)
            if storedHistory.count > historyCapacity {
                storedHistory.removeFirst(storedHistory.count - historyCapacity)
            }
            return Array(observers.values)
        }
        registeredObservers.forEach { observer in
            observer.queue.async {
                observer.handler(event)
            }
        }
    }
}
