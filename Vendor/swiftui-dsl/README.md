# MapLibre SwiftUI DSL (local dependency)

The Swift sources are copied unchanged from [snagglegrolop/swiftui-dsl](https://github.com/snagglegrolop/swiftui-dsl/tree/b4f853556b1e278b66a76d250621582f81bc0bfc), revision `b4f853556b1e278b66a76d250621582f81bc0bfc`, which was previously resolved by the app. It includes the circle and symbol modifiers used by Catenary.

The remote fork's manifest only permits MapLibre Native 6.x. This local package preserves the existing DSL implementation while allowing Catenary to use the official stable 7.1.0 SDK. The native framework remains a SwiftPM binary dependency and is not vendored. The manifest pins the SDK to 7.1.0, declares iOS 15.5 minimum for the package, and excludes upstream test-only dependencies and targets (run upstream DSL tests separately).

When upgrading, review the upstream/fork changes and update the source snapshot and license if needed. Keep the application license copy in `catenary-ios/Resources/MapLibreSwiftUI-LICENSE.txt` synchronized with `LICENSE.md`.
