#if canImport(SwiftUI) && canImport(Combine)
import SwiftUI
import Combine

/// Observes a KeyValueStore key for the property wrapper.
public final class KeyValueStoreObserver<Value: Codable>: ObservableObject {
    private let store: KeyValueStore
    private let key: String
    private var observer: AnyCancellable?

    @Published public private(set) var value: Value?

    public init(store: KeyValueStore, key: String) {
        self.store = store
        self.key = key
        load()
        observer = NotificationCenter.default.publisher(for: KeyValueStore.didChangeNotification, object: store)
            .compactMap { $0.userInfo?["key"] as? String }
            .filter { [key] k in k == key }
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.load() }
    }

    public func load() {
        value = try? store.load(forKey: key, as: Value.self)
    }
}

/// SwiftUI property wrapper for a Codable value in KeyValueStore; updates when the value changes.
@propertyWrapper
public struct KeyValueStorage<Value: Codable>: DynamicProperty {
    private let store: KeyValueStore
    private let key: String
    @ObservedObject private var observer: KeyValueStoreObserver<Value>

    public init(key: String, store: KeyValueStore = .defaultStore) {
        self.key = key
        self.store = store
        _observer = ObservedObject(wrappedValue: KeyValueStoreObserver(store: store, key: key))
    }

    public var wrappedValue: Value? {
        get { observer.value }
        nonmutating set {
            if let v = newValue {
                try? store.save(v, forKey: key)
            } else {
                try? store.delete(forKey: key)
            }
            observer.load()
        }
    }
}
#endif
