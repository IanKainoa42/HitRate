import StoreKit
import SwiftUI
import os

/// HitRate Coach — the paid tier, introduced in v1.9; the app itself went
/// free on 2026-12-27. Athletes log, see their dashboard, earn cards and use
/// the watch for free. Coaches pay for the TEAM features: more than one folder,
/// sharing a folder by join code, homework, and the CSV backup.
///
/// Anyone who got HitRate while it was a paid app is grandfathered into Coach
/// for life. See `CoachGrandfatherPolicy`.
///
/// Rules carried over from FormationFlow's EntitlementManager (IAN-517/544):
/// - never revoke because `Transaction.currentEntitlements` came back empty —
///   it does that offline; only revoke past a known expiry + grace;
/// - the cached decision lives in UserDefaults but is only ever DOWNGRADED by
///   a verified, dated expiry, so a forged default buys at most a few days.
@MainActor
final class CoachEntitlement: ObservableObject {
    static let shared = CoachEntitlement()

    static let yearlyID  = "com.ianrichardson.HitRate.coach.yearly"
    static let monthlyID = "com.ianrichardson.HitRate.coach.monthly"
    static let productIDs: Set<String> = [yearlyID, monthlyID]

    /// Days past a subscription's expiry before we actually lock team features.
    /// Covers billing retry + a weekend without signal at a competition venue.
    static let graceDays = 3

    @Published private(set) var isCoach: Bool
    @Published private(set) var isGrandfathered: Bool
    @Published private(set) var products: [Product] = []
    @Published private(set) var isLoadingProducts = false
    @Published private(set) var lastError: String?

    private let defaults = UserDefaults.standard
    private let cachedKey = "coach.entitled"
    private let expiryKey = "coach.expiresAt"
    private let grandfatherKey = "coach.grandfathered"
    private var updatesTask: Task<Void, Never>?
    private let log = Logger(subsystem: "com.ianrichardson.HitRate", category: "CoachEntitlement")

    private init() {
        let grandfathered = UserDefaults.standard.bool(forKey: "coach.grandfathered")
        isGrandfathered = grandfathered
        isCoach = grandfathered || UserDefaults.standard.bool(forKey: "coach.entitled")
        updatesTask = Task { [weak self] in
            for await result in Transaction.updates {
                guard let self else { return }
                if case .verified(let t) = result {
                    await t.finish()
                    await self.refresh()
                }
            }
        }
    }

    deinit { updatesTask?.cancel() }

    // MARK: Launch

    /// Call once from the root. Cheap, offline-safe, never blocks UI.
    func start() async {
        await checkGrandfather()
        await refresh()
    }

    /// Paid-era buyers keep everything. Runs once and caches — the receipt's
    /// original version and purchase date never change.
    private func checkGrandfather() async {
        guard !isGrandfathered else { return }
        guard case .verified(let tx) = try? await AppTransaction.shared else { return }
        if CoachGrandfatherPolicy.qualifies(
            originalAppVersion: tx.originalAppVersion,
            originalPurchaseDate: tx.originalPurchaseDate
        ) {
            log.info(
                "Grandfathered: original build \(tx.originalAppVersion, privacy: .public), purchased \(tx.originalPurchaseDate, privacy: .public)"
            )
            setGrandfathered()
        }
    }

    // MARK: Entitlement

    func refresh() async {
        if isGrandfathered { return }
        var latestExpiry: Date?
        var active = false
        for await result in Transaction.currentEntitlements {
            guard case .verified(let t) = result,
                  Self.productIDs.contains(t.productID),
                  t.revocationDate == nil else { continue }
            active = true
            if let exp = t.expirationDate { latestExpiry = max(latestExpiry ?? .distantPast, exp) }
        }
        if active {
            grant(expiry: latestExpiry)
            return
        }
        // Nothing came back. Offline, that's meaningless — hold the cached
        // state unless we're provably past expiry + grace.
        if let exp = defaults.object(forKey: expiryKey) as? Date {
            let cutoff = Calendar.current.date(byAdding: .day, value: Self.graceDays, to: exp) ?? exp
            if Date() > cutoff { revoke() }
        }
    }

    // MARK: Store

    func loadProducts() async {
        guard products.isEmpty, !isLoadingProducts else { return }
        isLoadingProducts = true
        defer { isLoadingProducts = false }
        do {
            let loaded = try await Product.products(for: Self.productIDs)
            // Yearly first — it's the one we lead with.
            products = loaded.sorted { $0.id == Self.yearlyID && $1.id != Self.yearlyID }
            // An empty result does NOT throw — without this the paywall would sit
            // on "Loading plans…" forever with no spinner and no way past it.
            lastError = loaded.isEmpty
                ? "Coach plans aren't available right now. Try again in a moment."
                : nil
        } catch {
            lastError = "Couldn't reach the App Store. Check your connection and try again."
            log.error("Product load failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    enum PurchaseOutcome { case purchased, pending, cancelled, failed(String) }

    func purchase(_ product: Product) async -> PurchaseOutcome {
        do {
            switch try await product.purchase() {
            case .success(let verification):
                guard case .verified(let t) = verification else {
                    return .failed("The App Store couldn't verify that purchase.")
                }
                await t.finish()
                grant(expiry: t.expirationDate)
                return .purchased
            case .pending:   return .pending
            case .userCancelled: return .cancelled
            @unknown default: return .failed("Unknown purchase result.")
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    func restore() async -> Bool {
        try? await AppStore.sync()
        await checkGrandfather()
        await refresh()
        return isCoach
    }

    // MARK: State

    private func grant(expiry: Date?) {
        defaults.set(true, forKey: cachedKey)
        if let expiry { defaults.set(expiry, forKey: expiryKey) } else { defaults.removeObject(forKey: expiryKey) }
        if !isCoach { isCoach = true }
    }

    private func revoke() {
        defaults.set(false, forKey: cachedKey)
        defaults.removeObject(forKey: expiryKey)
        if isCoach { isCoach = false }
        log.info("Coach entitlement lapsed past grace")
    }

    private func setGrandfathered() {
        defaults.set(true, forKey: grandfatherKey)
        isGrandfathered = true
        isCoach = true
    }

    #if DEBUG
    func debugSetCoach(_ on: Bool) {
        defaults.set(on, forKey: cachedKey)
        defaults.removeObject(forKey: expiryKey)
        isCoach = on
    }
    #endif
}

// MARK: - Gate helper

/// The single question every team feature asks. Reads through the shared
/// entitlement so views don't each cache a copy.
enum CoachGate {
    /// Folders beyond the first are a Coach feature.
    static let freeFolderLimit = 1

    @MainActor
    static func allowsNewFolder(existingCount: Int) -> Bool {
        CoachEntitlement.shared.isCoach || existingCount < freeFolderLimit
    }
}
