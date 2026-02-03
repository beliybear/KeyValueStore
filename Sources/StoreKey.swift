import Foundation

/// Type-safe key for the store. Use an enum for your keys.
public protocol StoreKey {
    var rawValue: String { get }
}

/// Convenient protocol for enum keys: e.g. `enum AppKeys: String, StringStoreKey { case token, userId }`.
public protocol StringStoreKey: StoreKey, RawRepresentable where RawValue == String {}
