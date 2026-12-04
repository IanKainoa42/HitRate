import SwiftUI

/// One of Ian's other App Store apps. Keep in sync with the developer page
/// (apps.apple.com/developer/id1864051409) and with the same list in
/// FormationFlow / CoachCard.
struct CoachingApp: Identifiable {
    let id: String          // App Store numeric ID
    let name: String
    let tagline: String
    let systemImage: String
    let price: String

    var storeURL: URL { URL(string: "https://apps.apple.com/app/id\(id)")! }

    static let others: [CoachingApp] = [
        CoachingApp(id: "6823235453", name: "StuntScope",
                    tagline: "Record a stunt or tumbling pass. The replay opens the moment you stop.",
                    systemImage: "video.badge.waveform", price: StuntScopeFreePromo.isActive ? "Free right now" : "Free"),
        CoachingApp(id: "6759989262", name: "FormationFlow",
                    tagline: "Plan formations and transitions, animate them, export a printable playbook.",
                    systemImage: "circle.grid.3x3", price: "Free"),
        CoachingApp(id: "6760259826", name: "CoachCard",
                    tagline: "Silent coaching whiteboard for iPad. Flash scores and cues across a loud gym.",
                    systemImage: "rectangle.on.rectangle.angled", price: "$4.99"),
        CoachingApp(id: "6766343275", name: "PracticeMix",
                    tagline: "Turn your competition mix into timed practice blocks with reps and rest.",
                    systemImage: "music.note.list", price: "$7.99"),
        CoachingApp(id: "6763985604", name: "Vid-e-Note",
                    tagline: "Draw on any video with Apple Pencil. Mark up stunts and tumbling frame by frame.",
                    systemImage: "pencil.and.scribble", price: "$4.99")
    ]
}

/// The StuntScope "free right now" promo. Its last day is 31 December 2026 on the device's clock;
/// from 1 January 2027 the announcement stops showing by itself, so a build that is never updated
/// does not keep saying it after the subscription starts.
enum StuntScopeFreePromo {
    static let end = DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: .current,
                                    year: 2027, month: 1, day: 1).date ?? .distantPast
    static var isActive: Bool { Date() < end }
}

/// Pinned on Home until dismissed. StuntScope 1.0 is free on the App Store for a
/// limited time; a subscription is planned later.
struct StuntScopePromoBanner: View {
    @AppStorage("dismissedStuntScopeFreePromo") private var dismissed = false
    @Environment(\.openURL) private var openURL

    private static let storeURL = URL(string: "https://apps.apple.com/app/id6823235453")!

    var body: some View {
        if !dismissed && StuntScopeFreePromo.isActive {
            HStack(alignment: .center, spacing: 8) {
                Button { openURL(Self.storeURL) } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "video.badge.waveform")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Theme.accentText)
                            .frame(width: 40, height: 40)
                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("StuntScope")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.label)
                            Text("FREE RIGHT NOW")
                                .font(.system(size: 11, weight: .heavy))
                                .tracking(0.6)
                                .foregroundStyle(Theme.accent)
                            Text("Record a stunt or tumbling pass. The replay opens the moment you stop.")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.label2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("StuntScope, free right now. Opens the App Store.")

                Button { dismissed = true } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.label2)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss StuntScope announcement")
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .wellBackground(cornerRadius: 14)
        }
    }
}

/// Training-floor register list of the rest of the toolkit. Rows open the App Store.
struct MoreCoachingAppsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("FROM THE SAME COACH")
                            .font(.system(size: 11, weight: .heavy)).tracking(1.6)
                            .foregroundStyle(Theme.accent)
                        Text("More coaching tools")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(Theme.label)
                    }
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Theme.label2)
                            .frame(width: 32, height: 32)
                            .wellBackground(cornerRadius: 16)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                }
                .padding(.bottom, 4)

                ForEach(CoachingApp.others) { app in
                    Button { openURL(app.storeURL) } label: {
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: app.systemImage)
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(Theme.accent)
                                .frame(width: 40, height: 40)
                                .background(Theme.surface2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(app.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.label)
                                    Spacer()
                                    Text(app.price).font(Theme.barlow(15, .semibold)).foregroundStyle(Theme.label2)
                                }
                                Text(app.tagline).font(.system(size: 13)).foregroundStyle(Theme.label2)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .wellBackground(cornerRadius: 14)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(app.name), \(app.price). Opens the App Store.")
                }

                Text("Built at CheerForce San Diego for real practices. Every app works offline with no account.")
                    .font(.system(size: 12)).foregroundStyle(Theme.label3)
                    .padding(.top, 4)
            }
            .padding(20)
        }
        .background(FloorBackdrop().ignoresSafeArea())
    }
}
