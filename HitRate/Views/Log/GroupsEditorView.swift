import SwiftUI
import SwiftData
import CheerRulesKit

/// A rename field that types into a LOCAL buffer and only commits the result
/// on blur / return / dismiss — never per keystroke. The old direct binding
/// wrote through `OutcomeNames` (app-wide @Observable) or a SwiftData @Model
/// on every character, so each keystroke re-rendered the editor (and, after
/// the inset-well restyle, re-composited every shadow) mid-edit — the cursor
/// fought the keyboard. Committing on commit keeps the e2-1/e2-2 invariant
/// (labels re-render app-wide once the rename lands, just not per keystroke).
/// Manage the roster of skills/groups, identity, outcome names, and mode.
struct GroupsEditorView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var auth: AuthViewModel
    @Query(sort: \StuntGroup.orderIndex) private var allGroups: [StuntGroup]
    @Query(sort: \Team.orderIndex) private var teams: [Team]
    @Query(sort: \Subject.orderIndex) private var allSubjects: [Subject]

    @AppStorage("appMode") private var appModeRaw = AppMode.athlete.rawValue
    @AppStorage("athleteName") private var athleteName = ""
    @AppStorage("orgName") private var orgName = ""
    @AppStorage("currentTeamID") private var currentTeamID = ""
    @AppStorage(Sounds.defaultsKey) private var soundsOn = true

    // Outcome rename slots (blank = standard name) — observable store so the
    // rest of the app re-renders on rename.
    @State private var outcomeNames = OutcomeNames.shared

    // Swipe-deleted group/team awaiting confirmation (only when it has reps).
    @State private var pendingDelete: StuntGroup?
    // A skill-type switch awaiting confirmation (only when it would re-read logged reps).
    @State private var pendingTypeChange: PendingTypeChange?
    // Swipe-deleted athlete / stunt group awaiting confirmation (only with reps).
    @State private var pendingSubjectDelete: Subject?
    @State private var editingOutcomesFor: StuntGroup?
    @State private var editingTemplate: OutcomeTemplate?
    @State private var paywallOpen = false
    @ObservedObject private var coach = CoachEntitlement.shared

    private var mode: AppMode { AppMode(rawValue: appModeRaw) ?? .athlete }

    /// The active team and its roster — the editor edits this team.
    private var currentTeam: Team? { teams.current(id: currentTeamID) }
    private var groups: [StuntGroup] { allGroups.inTeam(currentTeam) }

    /// WHO the reps are logged for in this folder — the second axis of the
    /// capture matrix (subject × skill). Same wording rule as Capture/Home:
    /// coach mode calls them stunt groups, athlete mode athletes.
    private var subjects: [Subject] { allSubjects.inTeam(currentTeam) }
    private var subjectKind: SubjectKind { mode == .coach ? .group : .person }
    private var subjectsTitle: String { subjectKind == .person ? "Athletes" : "Stunt Groups" }

    /// The active folder's user-created outcomes, in display order.
    private var customOutcomes: [CustomOutcome] {
        (currentTeam?.customOutcomes ?? []).sorted { $0.orderIndex < $1.orderIndex }
    }

    /// The active folder's user-made skill types (reusable outcome sets).
    private var customTypes: [OutcomeTemplate] {
        (currentTeam?.outcomeTemplates ?? [])
            .filter { $0.deletedAt == nil }
            .sorted { $0.orderIndex < $1.orderIndex }
    }

    // Bucket wording for the active folder (its `itemNoun` override, else the
    // AppMode default). Views read these, never `mode.noun` directly.
    private var noun: String { currentTeam.noun(for: mode) }
    private var nounTitle: String { currentTeam.nounTitle(for: mode) }
    private var nounPlural: String { currentTeam.nounPlural(for: mode) }
    private var nounPluralTitle: String { currentTeam.nounPluralTitle(for: mode) }

    var body: some View {
        NavigationStack {
            List {
                if mode == .athlete {
                    Section("You") {
                        TextField("Your name", text: $athleteName)
                    }
                    .listRowBackground(glassRow)
                } else {
                    Section("Program") {
                        TextField("Program", text: $orgName)
                    }
                    .listRowBackground(glassRow)
                }

                Section("\(nounPluralTitle) · \(currentTeam?.name ?? "")") {
                    ForEach(groups) { g in
                        // No number/color chip: a card is known by its NAME.
                        // `number` still drives sync, card set numbers, and the
                        // heatmap key — it's just not shown next to the name.
                        HStack(spacing: 10) {
                            RenameField(prompt: "Name", value: g.name) { new in
                                g.name = new
                                try? context.save()
                            }
                            // Skill TYPE — a United category (carries execution
                            // drivers + outcome wording) OR a custom outcome set
                            // (your own type / "Other", no drivers).
                            Menu {
                                Section("United") {
                                    ForEach(SkillCategory.allCases, id: \.self) { c in
                                        Button {
                                            requestType(.category(c), for: g)
                                        } label: {
                                            Label(c.displayName, systemImage: c.icon)
                                        }
                                    }
                                }
                                if !customTypes.isEmpty {
                                    Section("Your types") {
                                        ForEach(customTypes) { t in
                                            Button {
                                                requestType(.custom(name: t.name, defs: t.defs), for: g)
                                            } label: {
                                                Label(t.name, systemImage: "square.on.square")
                                            }
                                        }
                                    }
                                }
                                Section {
                                    Button {
                                        requestType(.custom(name: "Other", defs: OutcomeTemplate.otherDefs), for: g)
                                    } label: {
                                        Label("Other (good / bad)", systemImage: "circle.dashed")
                                    }
                                    Button { addType() } label: {
                                        Label("New type…", systemImage: "plus")
                                    }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: g.usesCustomType ? "square.on.square" : g.category.icon)
                                        .font(.system(size: 10, weight: .semibold))
                                    Text(g.typeName)
                                        .font(.system(size: 12, weight: .semibold))
                                }
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(Theme.fill)
                                .clipShape(Capsule())
                            }
                            // Per-skill outcome swap (the good→bad scale).
                            Button {
                                editingOutcomesFor = g
                            } label: {
                                Image(systemName: "slider.horizontal.below.square.filled.and.square")
                                    .font(.system(size: 14))
                                    .foregroundStyle(Theme.accent)
                            }
                            .buttonStyle(.plain)
                        }
                        // Custom swipe action, deliberately NOT role: .destructive:
                        // a destructive swipe makes iOS animate the row away
                        // immediately, but a repped skill isn't deleted yet (it
                        // goes through the confirm alert) — the row snapped back
                        // and the delete felt like it needed two presses. The
                        // plain red button skips the eager removal animation;
                        // the row only leaves when the model actually deletes.
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button("Delete") { requestDelete(g) }.tint(.red)
                        }
                    }
                    .onDelete { idx in   // edit-mode minus button path
                        guard let i = idx.first else { return }
                        requestDelete(groups[i])
                    }
                    .onMove { from, to in
                        var arr = groups
                        arr.move(fromOffsets: from, toOffset: to)
                        for (i, g) in arr.enumerated() { g.orderIndex = i }
                        try? context.save()
                    }

                    Button {
                        let next = (groups.map(\.number).max() ?? 0) + 1
                        let g = StuntGroup(name: "\(nounTitle) \(next)",
                                           number: next, orderIndex: groups.count)
                        g.team = currentTeam
                        context.insert(g)
                        try? context.save()
                    } label: {
                        Label("Add \(noun)", systemImage: "plus")
                    }
                }
                .listRowBackground(glassRow)

                subjectsSection

                // Outcomes are now per-skill (label + color + credit), edited via
                // the slider icon on each skill row → SkillOutcomesEditor. The old
                // global per-kind rename sections were retired with that change.

                Section {
                    Text("Each skill sets its own outcomes — tap the outcome icon on a skill above to rename them, recolor them, set their weight, or add more (e.g. a blue \"Balk\").")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.label2)
                } header: {
                    Text("Outcomes")
                }
                .listRowBackground(glassRow)

                skillTypesSection

                customOutcomesSection

                // Folder management lives on the folder-list home page now —
                // the editor is purely this folder's skills + settings.

                Section {
                    Toggle("Tap sounds", isOn: $soundsOn)
                } footer: {
                    Text("Pops on the counter pad. Like keyboard clicks, they follow the ring/silent switch.")
                }
                .listRowBackground(glassRow)

                Section {
                    Picker("Mode", selection: $appModeRaw) {
                        Text("Just me").tag(AppMode.athlete.rawValue)
                        Text("Coach").tag(AppMode.coach.rawValue)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Mode")
                } footer: {
                    Text("Coach mode tracks multiple stunt groups and puts your program on the share cards. Your logged reps carry over either way.")
                }
                .listRowBackground(glassRow)

                Section {
                    NavigationLink {
                        AccountView()
                    } label: {
                        Label(auth.isUpgraded ? "Account" : "Save your account",
                              systemImage: auth.isUpgraded
                                ? "person.crop.circle.badge.checkmark"
                                : "person.crop.circle.badge.plus")
                    }
                    // The settings-shaped door to the subscription — plans,
                    // price, restore. Gated actions open the same paywall.
                    Button { paywallOpen = true } label: {
                        Label(coach.isCoach ? "HitRate Coach · active" : "HitRate Coach",
                              systemImage: coach.isCoach ? "checkmark.seal.fill" : "person.2.fill")
                    }
                } header: {
                    Text("Account")
                } footer: {
                    Text(auth.isUpgraded
                         ? "Saved with \(auth.providerName) — your decks follow your account to any phone."
                         : "Your decks live under this phone until you save your account.")
                }
                .listRowBackground(glassRow)

                Section {
                    NavigationLink {
                        DataManagementView(team: currentTeam)
                    } label: {
                        Label("Manage data", systemImage: "externaldrive")
                    }
                } header: {
                    Text("Data")
                } footer: {
                    Text("Export a backup, clear history, or erase everything.")
                }
                .listRowBackground(glassRow)

                Section {
                } footer: {
                    Text("HitRate \(appVersion)")
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)
                }
            }
            .scrollContentBackground(.hidden)
            .background(FloorBackdrop().ignoresSafeArea())
            .navigationTitle(mode == .athlete ? "My \(nounPluralTitle)" : nounPluralTitle)
            .navigationBarTitleDisplayMode(.inline)
            .alert(
                "Delete \(pendingDelete?.name ?? "")?",
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }),
                presenting: pendingDelete
            ) { g in
                Button("Move to Trash", role: .destructive) {
                    withAnimation { softDelete(g) }
                    renumber()
                }
                Button("Cancel", role: .cancel) {}
            } message: { g in
                Text("This \(noun) and its \(g.attempts.count) logged reps move to the Trash. Restore them anytime from Data Management.")
            }
            .alert(
                "Change \(pendingTypeChange?.group.displayName ?? "") to \(pendingTypeChange?.choice.name ?? "")?",
                isPresented: Binding(
                    get: { pendingTypeChange != nil },
                    set: { if !$0 { pendingTypeChange = nil } }),
                presenting: pendingTypeChange
            ) { change in
                Button("Change Type", role: .destructive) {
                    applyType(change.choice, to: change.group)
                }
                Button("Cancel", role: .cancel) {}
            } message: { change in
                Text("This \(noun) has \(change.group.attempts.count) logged reps. Each rep keeps its position in the outcome list, so it will be read against the \(change.choice.name) outcomes. Hit rate, streaks and history change with it.")
            }
            .alert(
                "Remove \(pendingSubjectDelete?.displayName ?? "")?",
                isPresented: Binding(
                    get: { pendingSubjectDelete != nil },
                    set: { if !$0 { pendingSubjectDelete = nil } }),
                presenting: pendingSubjectDelete
            ) { s in
                Button("Remove", role: .destructive) {
                    withAnimation { softDelete(s) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { s in
                Text("Its \(s.attempts.count) logged reps are kept and still count in the team totals — they just stop showing under this \(subjectKind.label.lowercased()).")
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        try? context.save()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .sheet(isPresented: $paywallOpen) {
                CoachPaywallView(reason: .general)
            }
            .sheet(item: $editingOutcomesFor) { g in
                SkillOutcomesEditor(group: g)
            }
            .sheet(item: $editingTemplate) { t in
                OutcomeTemplateEditor(template: t)
            }
        }
    }

    /// Well row surface — solid so separators/swipe actions stay readable.
    private var glassRow: Color { Theme.well }

    private var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }

    private func renumber() {
        for (i, g) in groups.enumerated() { g.orderIndex = i }
        try? context.save()
    }

    /// Shared by the swipe action and the edit-mode minus: empty skills delete
    /// on the spot; repped skills confirm the cascade first.
    private func requestDelete(_ g: StuntGroup) {
        if g.attempts.isEmpty {
            withAnimation {
                softDelete(g)
                renumber()
            }
        } else {
            pendingDelete = g   // has reps — confirm before trashing
        }
    }

    /// Soft-delete: the skill + its reps move to the Trash, kept and restorable.
    private func softDelete(_ g: StuntGroup) {
        g.deletedAt = .now
        try? context.save()
    }

    /// Switching a skill's type swaps the outcome list under its logged reps
    /// (a rep stores a slot index, not an outcome). When that would change how
    /// existing reps read, confirm first; otherwise apply on the spot.
    private func requestType(_ choice: SkillTypeChoice, for g: StuntGroup) {
        if g.rereadsLoggedReps(switchingTo: choice.defs) {
            pendingTypeChange = PendingTypeChange(group: g, choice: choice)
        } else {
            applyType(choice, to: g)
        }
    }

    private func applyType(_ choice: SkillTypeChoice, to g: StuntGroup) {
        switch choice {
        case .category(let c): g.applyCategory(c)
        case .custom(let name, let defs): g.applyCustomType(name: name, defs: defs)
        }
        try? context.save()
    }

    // MARK: Athletes / stunt groups (who the reps are logged for)

    /// The folder's subjects, manageable OUTSIDE a live practice. Before this
    /// section the only way to add one was the unlabeled person+ icon inside
    /// CaptureView, so a coach setting up a deck never met the concept.
    @ViewBuilder
    private var subjectsSection: some View {
        Section {
            ForEach(subjects) { s in
                HStack(spacing: 10) {
                    Image(systemName: s.kind.icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.label3)
                        .frame(width: 20)
                    RenameField(prompt: s.kind.label, value: s.name) { new in
                        s.name = new
                        try? context.save()
                    }
                }
                // Same non-destructive-role swipe as the skill rows above: a
                // repped subject goes through the confirm alert first.
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button("Remove") { requestDelete(s) }.tint(.red)
                }
            }
            .onDelete { idx in   // edit-mode minus button path
                guard let i = idx.first else { return }
                requestDelete(subjects[i])
            }
            .onMove { from, to in
                var arr = subjects
                arr.move(fromOffsets: from, toOffset: to)
                for (i, s) in arr.enumerated() { s.orderIndex = i }
                try? context.save()
            }

            Button { addSubject() } label: {
                Label("Add \(subjectKind.label.lowercased())", systemImage: "plus")
            }
        } header: {
            Text(subjectsTitle)
        } footer: {
            Text(subjectKind == .person
                 ? "Add each athlete you log for. In practice, pin a skill and every athlete gets a row — tap the outcome for each."
                 : "Add each stunt group on this team. In practice, pin a skill and every stunt group gets a row — tap the outcome for each. No separate deck per group.")
        }
        .listRowBackground(glassRow)
    }

    private func addSubject() {
        guard let team = currentTeam else { return }
        let next = (subjects.map(\.orderIndex).max() ?? -1) + 1
        let s = Subject(name: "\(subjectKind.label) \(subjects.count + 1)",
                        kind: subjectKind, orderIndex: next)
        s.team = team
        context.insert(s)
        try? context.save()
    }

    /// Unrepped subjects go on the spot; repped ones confirm first.
    private func requestDelete(_ s: Subject) {
        if s.attempts.isEmpty {
            withAnimation { softDelete(s) }
        } else {
            pendingSubjectDelete = s
        }
    }

    /// Soft-delete (tombstone syncs like any other subject edit); reps are kept.
    private func softDelete(_ s: Subject) {
        s.deletedAt = .now
        try? context.save()
    }

    // MARK: Skill types (reusable outcome sets, per folder)

    @ViewBuilder
    private var skillTypesSection: some View {
        Section {
            ForEach(customTypes) { t in
                Button {
                    editingTemplate = t
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "square.on.square")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.accent)
                        Text(t.name.isEmpty ? "Untitled type" : t.name)
                            .foregroundStyle(Theme.label)
                        Spacer(minLength: 6)
                        Text("\(t.defs.count) outcomes")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button("Delete") { deleteType(t) }.tint(.red)
                }
            }
            .onDelete { idx in if let i = idx.first { deleteType(customTypes[i]) } }

            Button { addType() } label: {
                Label("New type", systemImage: "plus")
            }
        } header: {
            Text("Skill types · \(currentTeam?.name ?? "")")
        } footer: {
            Text("Your own pre-made outcome sets. Build one here, then pick it as a skill's type to seed its outcome buttons. Editing a type doesn't change skills already using it. (The 6 United types carry execution drivers; custom types don't.)")
        }
        .listRowBackground(glassRow)
    }

    /// Create a new custom type (seeded good/bad) and open its editor.
    private func addType() {
        guard let team = currentTeam else { return }
        let next = (customTypes.map(\.orderIndex).max() ?? -1) + 1
        let t = OutcomeTemplate(name: "New type", defs: OutcomeTemplate.otherDefs, orderIndex: next)
        t.team = team
        context.insert(t)
        try? context.save()
        editingTemplate = t
    }

    private func deleteType(_ t: OutcomeTemplate) {
        withAnimation {
            // Soft delete, like a skill: the tombstone syncs, so the type stays
            // gone on every device. A hard delete left the cloud copy behind and
            // the next sync brought the type back.
            t.deletedAt = .now
            for (i, x) in customTypes.enumerated() { x.orderIndex = i }
            try? context.save()
        }
    }

    // MARK: Custom outcomes (per folder)

    @ViewBuilder
    private var customOutcomesSection: some View {
        Section {
            ForEach(customOutcomes) { o in
                HStack(spacing: 10) {
                    // Single-pick color menu (closes after one — fine for a
                    // one-shot choice; the hated close-after-each was multi-select).
                    Menu {
                        ForEach(0..<Theme.groupRainbow.count, id: \.self) { i in
                            Button {
                                o.colorIndex = i
                                try? context.save()
                            } label: {
                                Label("Color \(i + 1)",
                                      systemImage: o.colorIndex == i ? "checkmark.circle.fill" : "circle.fill")
                            }
                        }
                    } label: {
                        Circle().fill(o.color).frame(width: 18, height: 18)
                            .overlay(Circle().stroke(.white.opacity(0.15), lineWidth: 1))
                    }
                    RenameField(prompt: "Name", value: o.name) { new in
                        let t = new.trimmingCharacters(in: .whitespaces)
                        guard !t.isEmpty else { return }
                        o.name = t
                        try? context.save()
                    }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button("Delete") { deleteCustomOutcome(o) }.tint(.red)
                }
            }
            .onDelete { idx in if let i = idx.first { deleteCustomOutcome(customOutcomes[i]) } }
            .onMove { from, to in
                var arr = customOutcomes
                arr.move(fromOffsets: from, toOffset: to)
                for (i, o) in arr.enumerated() { o.orderIndex = i }
                try? context.save()
            }

            Button {
                addCustomOutcome()
            } label: {
                Label("Add issue", systemImage: "plus")
            }
        } header: {
            Text("Issues · \(currentTeam?.name ?? "")")
        } footer: {
            Text("Issues this deck tracks — anything that comes up that you want to count (e.g. timing off, wrong count, dropped). They appear as their own tap buttons in practice and tally separately, so they never change your hit-rate.")
        }
        .listRowBackground(glassRow)
    }

    private func addCustomOutcome() {
        let outs = customOutcomes
        let next = (outs.map(\.orderIndex).max() ?? -1) + 1
        let co = CustomOutcome(name: "Issue \(outs.count + 1)",
                               colorIndex: outs.count % Theme.groupRainbow.count,
                               orderIndex: next)
        co.team = currentTeam
        context.insert(co)
        try? context.save()
    }

    private func deleteCustomOutcome(_ o: CustomOutcome) {
        withAnimation {
            context.delete(o)   // cascades its tallies
            for (i, x) in customOutcomes.enumerated() { x.orderIndex = i }
            try? context.save()
        }
    }

}

/// A skill type picked from the type menu: a United category or a custom
/// outcome set (one of the folder's own types, or the built-in "Other").
private enum SkillTypeChoice {
    case category(SkillCategory)
    case custom(name: String, defs: [OutcomeDef])

    var name: String {
        switch self {
        case .category(let c): return c.displayName
        case .custom(let name, _): return name
        }
    }

    /// The outcome list the skill ends up with.
    var defs: [OutcomeDef] {
        switch self {
        case .category(let c): return c.defaultOutcomeDefs
        case .custom(_, let defs): return defs
        }
    }
}

private struct PendingTypeChange {
    let group: StuntGroup
    let choice: SkillTypeChoice
}

/// Per-skill outcome editor — the flexible outcome list. Each outcome is a
/// label + a palette color + a credit weight (Hit 100 / Decent 67 / Rough 33 /
/// Miss 0). Color is independent of credit (a blue "Balk" can still be a miss);
/// the weighted hit rate is the average credit, and any 100% outcome is "a hit".
/// Edits a local @State buffer (not the @Model) so typing never fights the
/// cursor; saves through `setOutcomeDefs`. Add + edit are always safe; a trailing
/// outcome with no logged reps can be removed (keeps existing reps' slots valid).
struct SkillOutcomesEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let group: StuntGroup

    @State private var defs: [OutcomeDef] = []
    @State private var confirmingReset = false

    private func commit() {
        group.setOutcomeDefs(defs)
        try? context.save()
    }

    /// Back to the category: its preset outcomes, its type name and its
    /// execution drivers (a custom type's label goes with its list).
    private func resetToPreset() {
        defs = group.category.defaultOutcomeDefs
        group.outcomeDefsRaw = ""
        group.typeLabelRaw = ""
        try? context.save()
    }

    private func repsAt(_ slot: Int) -> Int {
        group.attempts.filter { $0.outcomeRaw == slot }.count
    }
    /// Only the trailing outcome with no reps can be removed — deleting an inner
    /// slot would re-map every higher rep's history.
    private func canDelete(_ i: Int) -> Bool {
        i == defs.count - 1 && defs.count > 1 && repsAt(i) == 0
    }

    private func labelBinding(_ i: Int) -> Binding<String> {
        Binding(get: { i < defs.count ? defs[i].label : "" },
                set: { guard i < defs.count else { return }; defs[i].label = $0; commit() })
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(defs.indices, id: \.self) { i in
                        HStack(spacing: 10) {
                            // Color — free palette, independent of credit.
                            Menu {
                                ForEach(OutcomeColor.allCases) { c in
                                    Button { defs[i].colorRaw = c.rawValue; commit() } label: {
                                        Label(c.rawValue.capitalized, systemImage: "circle.fill")
                                    }
                                }
                            } label: {
                                Circle().fill(defs[i].color).frame(width: 16, height: 16)
                                    .overlay(Circle().stroke(.white.opacity(0.15), lineWidth: 1))
                            }

                            TextField("Outcome", text: labelBinding(i))
                                .foregroundStyle(Theme.label)
                                .tint(Theme.accent)

                            Spacer(minLength: 6)

                            // Credit — the weight that drives the hit rate AND
                            // whether the rep is a landing (≥50% keeps a streak).
                            Menu {
                                ForEach(OutcomeCredit.allCases) { cr in
                                    Button { defs[i].credit = cr.rawValue; commit() } label: {
                                        Label("\(cr.label) — \(cr.isLanding ? "landing" : "fall")",
                                              systemImage: cr.isLanding ? "checkmark.circle.fill" : "xmark.circle")
                                    }
                                }
                            } label: {
                                Text("\(defs[i].credit)%")
                                    .font(.system(size: 12, weight: .bold))
                                    .monospacedDigit()
                                    .foregroundStyle(defs[i].color)
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(Theme.fill)
                                    .clipShape(Capsule())
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            if canDelete(i) {
                                Button("Delete", role: .destructive) {
                                    defs.remove(at: i); commit()
                                }.tint(.red)
                            }
                        }
                    }

                    if defs.count < 6 {
                        Button {
                            defs.append(OutcomeDef("New outcome", .gray, .decent))
                            commit()
                        } label: {
                            Label("Add outcome", systemImage: "plus")
                        }
                    }
                } header: {
                    Text("Outcomes · good → bad")
                } footer: {
                    CreditLegend()
                }
                .listRowBackground(Theme.well)

                Section {
                    Button(role: .destructive) {
                        if group.rereadsLoggedReps(switchingTo: group.category.defaultOutcomeDefs) {
                            confirmingReset = true
                        } else {
                            resetToPreset()
                        }
                    } label: {
                        Label("Reset to \(group.category.displayName) preset",
                              systemImage: "arrow.counterclockwise")
                    }
                }
                .listRowBackground(Theme.well)
            }
            .scrollContentBackground(.hidden)
            .background(FloorBackdrop().ignoresSafeArea())
            .navigationTitle(group.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { commit(); dismiss() }.fontWeight(.semibold)
                }
            }
            .onAppear { defs = group.outcomeDefs }
            .alert("Reset to \(group.category.displayName) preset?", isPresented: $confirmingReset) {
                Button("Reset", role: .destructive) { resetToPreset() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("\(group.displayName) has \(group.attempts.count) logged reps. Each rep keeps its position in the outcome list, so it will be read against the preset outcomes. Hit rate, streaks and history change with it.")
            }
        }
    }
}

/// Editor for a custom SKILL TYPE (reusable outcome set). A template has no
/// logged reps, so any outcome can be removed (down to 1). Name + list edit a
/// local buffer and commit back to the model on change.
struct OutcomeTemplateEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let template: OutcomeTemplate

    @State private var defs: [OutcomeDef] = []

    private func commit() {
        template.defs = defs
        try? context.save()
    }

    private func labelBinding(_ i: Int) -> Binding<String> {
        Binding(get: { i < defs.count ? defs[i].label : "" },
                set: { guard i < defs.count else { return }; defs[i].label = $0; commit() })
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Type name") {
                    RenameField(prompt: "Type name", value: template.name) { new in
                        let t = new.trimmingCharacters(in: .whitespaces)
                        template.name = t.isEmpty ? "Untitled type" : t
                        try? context.save()
                    }
                    .foregroundStyle(Theme.label)
                }
                .listRowBackground(Theme.well)

                Section {
                    ForEach(defs.indices, id: \.self) { i in
                        HStack(spacing: 10) {
                            Menu {
                                ForEach(OutcomeColor.allCases) { c in
                                    Button { defs[i].colorRaw = c.rawValue; commit() } label: {
                                        Label(c.rawValue.capitalized, systemImage: "circle.fill")
                                    }
                                }
                            } label: {
                                Circle().fill(defs[i].color).frame(width: 16, height: 16)
                                    .overlay(Circle().stroke(.white.opacity(0.15), lineWidth: 1))
                            }

                            TextField("Outcome", text: labelBinding(i))
                                .foregroundStyle(Theme.label)
                                .tint(Theme.accent)

                            Spacer(minLength: 6)

                            Menu {
                                ForEach(OutcomeCredit.allCases) { cr in
                                    Button { defs[i].credit = cr.rawValue; commit() } label: {
                                        Label("\(cr.label) — \(cr.isLanding ? "landing" : "fall")",
                                              systemImage: cr.isLanding ? "checkmark.circle.fill" : "xmark.circle")
                                    }
                                }
                            } label: {
                                Text("\(defs[i].credit)%")
                                    .font(.system(size: 12, weight: .bold))
                                    .monospacedDigit()
                                    .foregroundStyle(defs[i].color)
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(Theme.fill)
                                    .clipShape(Capsule())
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            if defs.count > 1 {
                                Button("Delete", role: .destructive) {
                                    defs.remove(at: i); commit()
                                }.tint(.red)
                            }
                        }
                    }

                    if defs.count < 6 {
                        Button {
                            defs.append(OutcomeDef("New outcome", .gray, .decent))
                            commit()
                        } label: {
                            Label("Add outcome", systemImage: "plus")
                        }
                    }
                } header: {
                    Text("Outcomes · good → bad")
                } footer: {
                    CreditLegend()
                }
                .listRowBackground(Theme.well)
            }
            .scrollContentBackground(.hidden)
            .background(FloorBackdrop().ignoresSafeArea())
            .navigationTitle("Skill type")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { commit(); dismiss() }.fontWeight(.semibold)
                }
            }
            .onAppear { defs = template.defs }
        }
    }
}

/// Shared credit-tier legend for both outcome editors — spells out what each
/// credit means and the 50% LANDING line (a landing keeps a streak; a fall
/// breaks it), so the number you assign each outcome is unambiguous.
struct CreditLegend: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Credit is the weight behind each outcome — your hit rate is the average of these.")
            ForEach(OutcomeCredit.allCases) { cr in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: cr.isLanding ? "checkmark.circle.fill" : "xmark.circle")
                        .foregroundStyle(cr.isLanding ? Theme.accent : Theme.label3)
                    Text("\(cr.label) — \(cr.definition)")
                }
            }
            Text("50% or more is a LANDING — you stayed up, and it keeps a streak going. Below 50% is a fall or balk and breaks a streak. Color is yours; only a trailing outcome with no reps can be removed.")
        }
    }
}
