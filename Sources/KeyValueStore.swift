import Foundation
#if canImport(Combine)
import Combine
#endif

/// Encoding format for Codable values in KeyValueStore.
public enum KeyValueStoreEncoding {
    case json
    case propertyList
}

/// Key–value store over UserDefaults or file directory. Codable, type-safe keys.
public final class KeyValueStore {
    /// Posted when a value is saved or deleted. userInfo["key"] is the key.
    public static let didChangeNotification = Notification.Name("KeyValueStoreDidChange")

    public static var defaultStore: KeyValueStore = KeyValueStore()

    public static func configureDefault(store: KeyValueStore) {
        defaultStore = store
    }

    public enum Backing {
        case userDefaults(UserDefaults)
        case file(URL, FileManager)
    }

    private static let indexFileName = ".keyvaluestore_keys.json"

    private let backing: Backing
    private let encoding: KeyValueStoreEncoding
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let plistEncoder: PropertyListEncoder
    private let plistDecoder: PropertyListDecoder
    private let indexLock = NSLock()

    /// Creates a store with the given backing (UserDefaults or file directory), encoding (JSON or PropertyList), and optional custom encoders/decoders.
    public init(
        backing: Backing = .userDefaults(.standard),
        encoding: KeyValueStoreEncoding = .json,
        encoder: JSONEncoder = JSONEncoder(),
        decoder: JSONDecoder = JSONDecoder(),
        plistEncoder: PropertyListEncoder? = nil,
        plistDecoder: PropertyListDecoder? = nil
    ) {
        self.backing = backing
        self.encoding = encoding
        self.encoder = encoder
        self.decoder = decoder
        self.plistEncoder = plistEncoder ?? PropertyListEncoder()
        self.plistDecoder = plistDecoder ?? PropertyListDecoder()
    }

    /// Saves a Codable value for the given key. Uses store encoding (JSON or PropertyList); pass encoder/plistEncoder to override for this call.
    public func save<T: Encodable>(_ value: T, forKey key: String, encoder: JSONEncoder? = nil, plistEncoder: PropertyListEncoder? = nil) throws {
        let data: Data
        if let enc = encoder {
            data = try enc.encode(value)
        } else if let plist = plistEncoder {
            data = try plist.encode(value)
        } else if encoding == .propertyList {
            data = try self.plistEncoder.encode(value)
        } else {
            data = try self.encoder.encode(value)
        }
        switch backing {
        case .userDefaults(let ud):
            ud.set(data, forKey: key)
            NotificationCenter.default.post(name: KeyValueStore.didChangeNotification, object: self, userInfo: ["key": key])
        case .file(let url, let fm):
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            let fileURL = url.appendingPathComponent(key.sanitizedFileName())
            try data.write(to: fileURL)
            addKeyToIndex(key: key, baseURL: url, fm: fm)
            NotificationCenter.default.post(name: KeyValueStore.didChangeNotification, object: self, userInfo: ["key": key])
        }
    }

    /// Loads the value for the given key, or nil if not found. Uses store encoding; pass decoder/plistDecoder to override for this call.
    public func load<T: Decodable>(forKey key: String, as type: T.Type, decoder: JSONDecoder? = nil, plistDecoder: PropertyListDecoder? = nil) throws -> T? {
        let data: Data?
        switch backing {
        case .userDefaults(let ud):
            data = ud.data(forKey: key)
        case .file(let url, let fm):
            let fileURL = url.appendingPathComponent(key.sanitizedFileName())
            data = fm.contents(atPath: fileURL.path)
        }
        guard let data = data else { return nil }
        if let dec = decoder {
            return try dec.decode(T.self, from: data)
        }
        if let plist = plistDecoder {
            return try plist.decode(T.self, from: data)
        }
        if encoding == .propertyList {
            return try self.plistDecoder.decode(T.self, from: data)
        }
        return try self.decoder.decode(T.self, from: data)
    }

    /// Removes the value for the given key.
    public func delete(forKey key: String) throws {
        switch backing {
        case .userDefaults(let ud):
            ud.removeObject(forKey: key)
            NotificationCenter.default.post(name: KeyValueStore.didChangeNotification, object: self, userInfo: ["key": key])
        case .file(let url, let fm):
            let fileURL = url.appendingPathComponent(key.sanitizedFileName())
            if fm.fileExists(atPath: fileURL.path) {
                try fm.removeItem(at: fileURL)
                removeKeyFromIndex(key: key, baseURL: url, fm: fm)
                NotificationCenter.default.post(name: KeyValueStore.didChangeNotification, object: self, userInfo: ["key": key])
            }
        }
    }

    /// Registers default values for keys (UserDefaults backing only). Values are not written to disk until the user changes them. Call at app launch for settings with defaults.
    public func register(defaults: [String: Any]) {
        switch backing {
        case .userDefaults(let ud):
            ud.register(defaults: defaults)
        case .file:
            break
        }
    }

    /// Registers default values on the default store (UserDefaults backing only).
    public static func register(defaults: [String: Any]) {
        defaultStore.register(defaults: defaults)
    }

    /// Saves a Codable value for the given type-safe key.
    public func save<T: Encodable, K: StoreKey>(_ value: T, forKey key: K, encoder: JSONEncoder? = nil, plistEncoder: PropertyListEncoder? = nil) throws {
        try save(value, forKey: key.rawValue, encoder: encoder, plistEncoder: plistEncoder)
    }

    /// Loads the value for the given type-safe key, or nil if not found.
    public func load<T: Decodable, K: StoreKey>(forKey key: K, as type: T.Type, decoder: JSONDecoder? = nil, plistDecoder: PropertyListDecoder? = nil) throws -> T? {
        try load(forKey: key.rawValue, as: type, decoder: decoder, plistDecoder: plistDecoder)
    }

    /// Removes the value for the given type-safe key.
    public func delete<K: StoreKey>(forKey key: K) throws {
        try delete(forKey: key.rawValue)
    }

    private func addKeyToIndex(key: String, baseURL: URL, fm: FileManager) {
        indexLock.lock()
        defer { indexLock.unlock() }
        let indexURL = baseURL.appendingPathComponent(Self.indexFileName, isDirectory: false)
        var keys = (try? readIndexData(url: indexURL, fm: fm)) ?? []
        if !keys.contains(key) {
            keys.append(key)
            try? (JSONEncoder().encode(keys) as Data).write(to: indexURL)
        }
    }

    private func removeKeyFromIndex(key: String, baseURL: URL, fm: FileManager) {
        indexLock.lock()
        defer { indexLock.unlock() }
        let indexURL = baseURL.appendingPathComponent(Self.indexFileName, isDirectory: false)
        var keys = (try? readIndexData(url: indexURL, fm: fm)) ?? []
        keys.removeAll { $0 == key }
        try? (JSONEncoder().encode(keys) as Data).write(to: indexURL)
    }

    private func readIndex(baseURL: URL, fm: FileManager) -> [String]? {
        indexLock.lock()
        defer { indexLock.unlock() }
        let indexURL = baseURL.appendingPathComponent(Self.indexFileName, isDirectory: false)
        return try? readIndexData(url: indexURL, fm: fm)
    }

    private func readIndexData(url: URL, fm: FileManager) throws -> [String] {
        let data = fm.contents(atPath: url.path) ?? Data()
        if data.isEmpty { return [] }
        return try JSONDecoder().decode([String].self, from: data)
    }

    // MARK: - Convenience: String, Bool, Int, Double, Data (no "as type" needed)

    /// Loads a string, or nil if not found.
    public func string(forKey key: String) throws -> String? {
        try load(forKey: key, as: String.self)
    }

    /// Returns true if a value exists for the key (any type).
    public func has(key: String) -> Bool {
        switch backing {
        case .userDefaults(let ud): return ud.object(forKey: key) != nil
        case .file(let url, let fm):
            let fileURL = url.appendingPathComponent(key.sanitizedFileName())
            return fm.fileExists(atPath: fileURL.path)
        }
    }

    /// Returns true if a value exists for the type-safe key.
    public func has<K: StoreKey>(key: K) -> Bool {
        has(key: key.rawValue)
    }

    /// Returns all keys that have a value. For UserDefaults backing: all keys in the suite. For file backing: logical keys from the index file (updated on each save/delete). If the index is missing (e.g. pre-existing store), returns directory filenames (sanitized key names).
    public func allKeys() -> [String] {
        switch backing {
        case .userDefaults(let ud):
            return Array(ud.dictionaryRepresentation().keys)
        case .file(let url, let fm):
            if let keys = readIndex(baseURL: url, fm: fm), !keys.isEmpty { return keys }
            guard let contents = try? fm.contentsOfDirectory(atPath: url.path) else { return [] }
            return contents.filter { $0 != Self.indexFileName }.sorted()
        }
    }

    /// Loads a Bool, or nil if not found.
    public func bool(forKey key: String) throws -> Bool? {
        try load(forKey: key, as: Bool.self)
    }

    /// Loads an Int, or nil if not found.
    public func int(forKey key: String) throws -> Int? {
        try load(forKey: key, as: Int.self)
    }

    /// Loads a Double, or nil if not found.
    public func double(forKey key: String) throws -> Double? {
        try load(forKey: key, as: Double.self)
    }

    /// Loads raw Data, or nil if not found.
    public func data(forKey key: String) throws -> Data? {
        try load(forKey: key, as: Data.self)
    }

    /// Type-safe: string for key.
    public func string<K: StoreKey>(forKey key: K) throws -> String? {
        try load(forKey: key, as: String.self)
    }

    /// Type-safe: bool for key.
    public func bool<K: StoreKey>(forKey key: K) throws -> Bool? {
        try load(forKey: key, as: Bool.self)
    }

    /// Type-safe: int for key.
    public func int<K: StoreKey>(forKey key: K) throws -> Int? {
        try load(forKey: key, as: Int.self)
    }

    /// Type-safe: double for key.
    public func double<K: StoreKey>(forKey key: K) throws -> Double? {
        try load(forKey: key, as: Double.self)
    }

    /// Type-safe: data for key.
    public func data<K: StoreKey>(forKey key: K) throws -> Data? {
        try load(forKey: key, as: Data.self)
    }

    // MARK: - Async API

    public func save<T: Encodable>(_ value: T, forKey key: String, encoder: JSONEncoder? = nil, plistEncoder: PropertyListEncoder? = nil) async throws {
        try await Task.detached(priority: .userInitiated) {
            try self.save(value, forKey: key, encoder: encoder, plistEncoder: plistEncoder)
        }.value
    }

    public func load<T: Decodable>(forKey key: String, as type: T.Type, decoder: JSONDecoder? = nil, plistDecoder: PropertyListDecoder? = nil) async throws -> T? {
        try await Task.detached(priority: .userInitiated) {
            try self.load(forKey: key, as: type, decoder: decoder, plistDecoder: plistDecoder)
        }.value
    }

    public func delete(forKey key: String) async throws {
        try await Task.detached(priority: .userInitiated) {
            try self.delete(forKey: key)
        }.value
    }

    public static func save<T: Encodable>(_ value: T, forKey key: String, encoder: JSONEncoder? = nil, plistEncoder: PropertyListEncoder? = nil) async throws {
        try await defaultStore.save(value, forKey: key, encoder: encoder, plistEncoder: plistEncoder)
    }

    public static func load<T: Decodable>(forKey key: String, as type: T.Type, decoder: JSONDecoder? = nil, plistDecoder: PropertyListDecoder? = nil) async throws -> T? {
        try await defaultStore.load(forKey: key, as: type, decoder: decoder, plistDecoder: plistDecoder)
    }

    public static func delete(forKey key: String) async throws {
        try await defaultStore.delete(forKey: key)
    }

    // MARK: - Static API (default store)

    public static func save<T: Encodable>(_ value: T, forKey key: String, encoder: JSONEncoder? = nil, plistEncoder: PropertyListEncoder? = nil) throws {
        try defaultStore.save(value, forKey: key, encoder: encoder, plistEncoder: plistEncoder)
    }

    public static func load<T: Decodable>(forKey key: String, as type: T.Type, decoder: JSONDecoder? = nil, plistDecoder: PropertyListDecoder? = nil) throws -> T? {
        try defaultStore.load(forKey: key, as: type, decoder: decoder, plistDecoder: plistDecoder)
    }

    public static func delete(forKey key: String) throws {
        try defaultStore.delete(forKey: key)
    }

    public static func string(forKey key: String) throws -> String? {
        try defaultStore.string(forKey: key)
    }

    public static func bool(forKey key: String) throws -> Bool? {
        try defaultStore.bool(forKey: key)
    }

    public static func int(forKey key: String) throws -> Int? {
        try defaultStore.int(forKey: key)
    }

    public static func double(forKey key: String) throws -> Double? {
        try defaultStore.double(forKey: key)
    }

    public static func data(forKey key: String) throws -> Data? {
        try defaultStore.data(forKey: key)
    }

    public static func save<T: Encodable, K: StoreKey>(_ value: T, forKey key: K, encoder: JSONEncoder? = nil, plistEncoder: PropertyListEncoder? = nil) throws {
        try defaultStore.save(value, forKey: key, encoder: encoder, plistEncoder: plistEncoder)
    }

    public static func load<T: Decodable, K: StoreKey>(forKey key: K, as type: T.Type, decoder: JSONDecoder? = nil, plistDecoder: PropertyListDecoder? = nil) throws -> T? {
        try defaultStore.load(forKey: key, as: type, decoder: decoder, plistDecoder: plistDecoder)
    }

    public static func save<T: Encodable, K: StoreKey>(_ value: T, forKey key: K, encoder: JSONEncoder? = nil, plistEncoder: PropertyListEncoder? = nil) async throws {
        try await defaultStore.save(value, forKey: key.rawValue, encoder: encoder, plistEncoder: plistEncoder)
    }

    public static func load<T: Decodable, K: StoreKey>(forKey key: K, as type: T.Type, decoder: JSONDecoder? = nil, plistDecoder: PropertyListDecoder? = nil) async throws -> T? {
        try await defaultStore.load(forKey: key.rawValue, as: type, decoder: decoder, plistDecoder: plistDecoder)
    }

    public static func delete<K: StoreKey>(forKey key: K) async throws {
        try await defaultStore.delete(forKey: key.rawValue)
    }

    public static func delete<K: StoreKey>(forKey key: K) throws {
        try defaultStore.delete(forKey: key)
    }

    public static func string<K: StoreKey>(forKey key: K) throws -> String? {
        try defaultStore.string(forKey: key)
    }

    public static func bool<K: StoreKey>(forKey key: K) throws -> Bool? {
        try defaultStore.bool(forKey: key)
    }

    public static func int<K: StoreKey>(forKey key: K) throws -> Int? {
        try defaultStore.int(forKey: key)
    }

    public static func double<K: StoreKey>(forKey key: K) throws -> Double? {
        try defaultStore.double(forKey: key)
    }

    public static func data<K: StoreKey>(forKey key: K) throws -> Data? {
        try defaultStore.data(forKey: key)
    }

    public static func has(key: String) -> Bool {
        defaultStore.has(key: key)
    }

    public static func has<K: StoreKey>(key: K) -> Bool {
        defaultStore.has(key: key.rawValue)
    }

    public static func allKeys() -> [String] {
        defaultStore.allKeys()
    }
}

private extension String {
    func sanitizedFileName() -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        return String(unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
    }
}
