# KeyValueStore

Type-safe key–value storage over UserDefaults or files. Codable, async, no dependencies.

## Requirements

- iOS 15.0+ / macOS 12.0+
- Swift 5.9+
- Xcode 15.0+

## Installation

### Swift Package Manager

```swift
dependencies: [
    .package(url: "https://github.com/beliybear/KeyValueStore.git", from: "1.0.0")
]
```

## Usage

```swift
import KeyValueStore

let store = KeyValueStore()
try store.save("value", forKey: "key")
let s: String? = try store.load(forKey: "key", as: String.self)

// Type-safe keys
enum AppKeys: String, StringStoreKey { case token, theme }
try store.save("Bearer xyz", forKey: AppKeys.token)

// SwiftUI
@KeyValueStorage(key: "theme", store: .defaultStore) var theme: String?
```

## Credits

- [beliybear](https://socprofile.com/beliy.bear/) (Ian Belyakov)

## License

MIT
