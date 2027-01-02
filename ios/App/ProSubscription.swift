import SwiftUI
import StoreKit

@MainActor final class ProSubscription: ObservableObject {
    static let shared = ProSubscription()
    static let monthly = "com.vvhisper.ios.pro.monthly"
    static let yearly = "com.vvhisper.ios.pro.yearly"
    static let ids = [yearly, monthly]
    static let changed = Notification.Name("vvhisper.subscriptionChanged")
    @Published private(set) var usage: WeeklyDictation.Status?
    @Published private(set) var products: [Product] = []
    @Published private(set) var busy = false
    @Published var message: String?
    private var generation = 0
    // StoreKit can deliver a refund before its entitlement snapshot catches up.
    private var revoked: Set<UInt64> = []
    private var listener: Task<Void, Never>?

    func start() {
        guard listener == nil else { return }
        listener = Task {
            for await update in StoreKit.Transaction.updates {
                guard case .verified(let transaction) = update, Self.ids.contains(transaction.productID) else { continue }
                if transaction.revocationDate != nil { revoked.insert(transaction.id) }
                await refresh()
                await transaction.finish()
            }
        }
    }

    func refresh() async {
        generation += 1
        let token = generation
        var expiration = Date.distantPast
        var subscription: String?
        for await result in StoreKit.Transaction.currentEntitlements {
            guard case .verified(let transaction) = result, Self.ids.contains(transaction.productID),
                  transaction.revocationDate == nil, !revoked.contains(transaction.id), !transaction.isUpgraded,
                  let end = transaction.expirationDate else { continue }
            if end > expiration { expiration = end; subscription = result.jwsRepresentation }
        }
        guard token == generation else { return }
        VoiceConfiguration.defaults.set(expiration.timeIntervalSince1970, forKey: WeeklyDictation.proKey)
        if VoiceConfiguration.cloudConsent, ServiceSession.baseURL != nil, ServiceSession.isEnrolled {
            do { try await bind(subscription: subscription) }
            catch {
                if token == generation { message = "Couldn’t sync dictation access. Reopen vvhisper to retry." }
            }
        }
        guard token == generation else { return }
        usage = try? WeeklyDictation().status()
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    private func bind(subscription: String?) async throws {
        let proof = try await AppTransaction.shared
        let app = try proof.payloadValue
        try await CloudQuota.send(.init(action: "bind", app: proof.jwsRepresentation,
                                        subscription: subscription, sandbox: app.environment == .sandbox))
    }

    func load() async {
        await refresh()
        guard usage?.pro != true else { return }
        do {
            let available = try await Product.products(for: Self.ids)
            products = Self.ids.compactMap { id in available.first { $0.id == id && $0.type == .autoRenewable } }
        } catch { products = [] }
    }

    func purchase(_ product: Product) async {
        guard !busy, Self.ids.contains(product.id) else { return }
        busy = true
        defer { busy = false }
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)):
                await refresh()
                await transaction.finish()
            case .userCancelled: break
            case .pending: message = "Waiting for purchase approval."
            default: message = "Couldn’t verify this purchase. Try Restore Purchases."
            }
        } catch { message = "Couldn’t complete the purchase. Please try again." }
    }

    func restore() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await AppStore.sync()
            await refresh()
            if message != nil { return }
            message = usage?.pro == true ? "Pro restored." : "No active subscription found."
        } catch { message = "Couldn’t restore purchases. Please try again." }
    }
}

struct ProView: View {
    @ObservedObject private var store = ProSubscription.shared
    @State private var loading = true
    @State private var selected = ProSubscription.yearly
    @State private var manage = false
    private var plan: Product? { store.products.first { $0.id == selected } ?? store.products.first }
    private var pro: Bool { store.usage?.pro == true }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "waveform.circle.fill").font(.system(size: 62)).foregroundStyle(.tint)
                Text(pro ? "Pro is active" : "Unlimited dictation").font(.largeTitle.bold())
                Text("Dictate, polish and translate without a weekly word limit.")
                    .foregroundStyle(.secondary)
                if pro {
                    Button("Manage Subscription") { manage = true }
                        .buttonStyle(.borderedProminent)
                } else {
                    if let usage = store.usage {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Free · \(usage.used) of 500 words used").font(.headline)
                            ProgressView(value: Double(usage.used), total: 500)
                            Text("Resets \(usage.reset.formatted(date: .abbreviated, time: .shortened)).")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }.padding().background(.background, in: RoundedRectangle(cornerRadius: 18))
                    }
                    if loading { ProgressView() }
                    else if let plan {
                        ForEach(store.products, id: \.id) { product in
                            Button { selected = product.id } label: {
                                HStack {
                                    Image(systemName: product.id == plan.id ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(Color.accentColor)
                                    Text(product.id == ProSubscription.yearly ? "Yearly" : "Monthly")
                                    Spacer()
                                    Text(product.displayPrice).bold()
                                }.padding().background(.background, in: RoundedRectangle(cornerRadius: 18))
                                .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.accentColor, lineWidth: product.id == plan.id ? 2 : 0))
                            }.buttonStyle(.plain).accessibilityAddTraits(product.id == plan.id ? .isSelected : [])
                        }
                        Button { Task { await store.purchase(plan) } } label: {
                            Text("Subscribe for \(plan.displayPrice) / \(plan.id == ProSubscription.yearly ? "year" : "month")")
                                .bold().frame(maxWidth: .infinity)
                        }.buttonStyle(.borderedProminent).controlSize(.large)
                        Text("Renews automatically until canceled. Manage or cancel in App Store subscriptions.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Text("Plans are unavailable right now.")
                        Button("Try Again") { Task { await load() } }
                    }
                    Text("Each Chinese character, English word or number counts once, before polishing or translation. Typing is always free.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if store.busy { ProgressView() }
                Button("Restore Purchases") { Task { await store.restore() } }
                HStack(spacing: 24) {
                    Link("Privacy Policy", destination: URL(string: "https://vvhisper-voice.nothingmirror.workers.dev/privacy")!)
                    Link("Terms of Use", destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)
                }.font(.footnote)
            }.multilineTextAlignment(.center).frame(maxWidth: 480).padding(24)
                .frame(maxWidth: .infinity).disabled(store.busy)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .task { await load() }
        .manageSubscriptionsSheet(isPresented: $manage)
        .alert("vvhisper Pro", isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {
            Button("OK") { store.message = nil }
        } message: { Text(store.message ?? "") }
    }
    private func load() async {
        loading = true
        await store.load()
        loading = false
    }
}
