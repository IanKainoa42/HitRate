import Foundation

/// Who keeps HitRate Coach for free after the app went free on the App Store.
///
/// The price stayed $2.99 through builds 41–47 and went free on 2026-12-27
/// while build 47 was live, so build 47+ has both paid and free installs. Only
/// the original purchase date can tell those apart.
///
/// On iOS, `AppTransaction.originalAppVersion` is the **CFBundleVersion** (build
/// number) from the customer's original download — not the marketing version.
/// Sandbox, TestFlight, and App Review always report `"1.0"` here (Apple DTS).
enum CoachGrandfatherPolicy {
    /// Installs below this build qualify whatever their date. Never bump it.
    static let alwaysGrandfatheredBelowBuild = 41

    /// 2026-12-29 00:00 UTC. The price went free 2026-12-27 14:25 UTC; the extra
    /// day and a half covers storefront lag, so nobody who paid is missed.
    static let paidEraEnd = Date(timeIntervalSince1970: 1_798_502_400)

    /// True when the customer got HitRate while it was a paid app.
    static func qualifies(originalAppVersion: String, originalPurchaseDate: Date) -> Bool {
        // Must stay ahead of the date check: non-production environments report
        // "1.0" with a years-old purchase date, and App Review must hit the paywall.
        guard originalAppVersion != "1.0", let build = Int(originalAppVersion) else { return false }
        return build < alwaysGrandfatheredBelowBuild || originalPurchaseDate < paidEraEnd
    }
}
