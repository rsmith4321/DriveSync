import AppKit
import DriveSyncCore
import SwiftUI

struct ProfileView: View {
    @Environment(AppModel.self) private var model
    let profile: Profile

    @State private var editingPair: FolderPair?
    @State private var selectedPair: UUID?
    @State private var showSchedule = false
    @State private var mirrorReview: MirrorReview?
    @State private var confirmMirror: FolderPair?
    @State private var recoveryPair: FolderPair?

    var body: some View {
        Group {
            if let pair = model.comparisonPair(for: profile) {
                comparisonPage(for: pair)
                    .navigationTitle("Compare")
                    .navigationSubtitle(profile.name)
            } else {
                backupPage
                    .navigationTitle(Binding(get: { profile.name }, set: { model.rename(profile, to: $0) }))
                    .navigationSubtitle(scheduleSummary)
                    .toolbar { toolbar }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            if selectedPair == nil { selectedPair = profile.pairs.first?.id }
        }
        .sheet(item: $editingPair) { pair in
            PairEditor(profile: profile, pair: pair)
        }
        .sheet(isPresented: $showSchedule) {
            ScheduleEditor(profile: profile)
        }
        .confirmationDialog("Use Mirror for “\(confirmMirror?.displayName ?? "")”?",
                            isPresented: Binding(get: { confirmMirror != nil }, set: { if !$0 { confirmMirror = nil } })) {
            Button("Use Mirror") {
                if let pair = confirmMirror { setMode(.mirror, for: pair) }
            }
        } message: {
            Text("Mirror makes the Drive backup follow the Mac. It moves Drive-only files to “\(PairRules.reserved)” and replaces differing Drive copies. Runs that would move more than \(Engine.unattendedRemovalLimit.formatted()) files require a review.")
        }
        .sheet(item: $mirrorReview) { review in
            MirrorReviewSheet(review: review) {
                model.startReviewedMirror(profile, pair: review.pair, result: review.result)
            }
        }
        .sheet(item: $recoveryPair) { pair in
            VersionsView(pair: pair)
                .onDisappear { model.cancelCompare(pair.id) }
        }
    }

    private var backupPage: some View {
        VStack(spacing: 0) {
            HStack {
                backButton("Back to Backups") { model.openBackups() }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            Divider()
            if profile.pairs.isEmpty {
                emptyState
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let live = model.liveReport(for: profile.id) {
                            LiveProgressCard(report: live, compact: true)
                                .padding([.horizontal, .top], 16)
                        } else if let previous = model.lastFinishedReport(for: profile.id) {
                            LastTransferSummaryCard(report: previous)
                                .padding([.horizontal, .top], 16)
                        }
                        pairsSection
                        if let pair = selectedFolderPair {
                            pairActions(for: pair)
                        }
                        FolderActivityDashboard(profile: profile)
                            .padding(.horizontal, 16)
                    }
                    .padding(.bottom, 16)
                }
            }
        }
    }

    private var selectedFolderPair: FolderPair? {
        profile.pairs.first { $0.id == selectedPair } ?? profile.pairs.first
    }

    private func backButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: "chevron.left")
                .lineLimit(1)
        }
        .buttonStyle(.borderless)
    }

    private func requestMode(_ mode: SyncMode, for pair: FolderPair) {
        guard mode != pair.mode else { return }
        if mode == .mirror { confirmMirror = pair } else { setMode(.update, for: pair) }
    }

    private func setMode(_ mode: SyncMode, for pair: FolderPair) {
        var copy = profile
        guard let index = copy.pairs.firstIndex(where: { $0.id == pair.id }) else { return }
        copy.pairs[index].mode = mode
        model.savePairChanges(copy)
    }

    private var backUpHelp: String {
        let modes = Set(profile.pairs.map(\.mode))
        if modes == [.update] { return "Upload new files and changes from the Mac. Keep Drive-only files and newer Drive copies." }
        if modes == [.mirror] { return "Apply Mac changes to Drive and move Drive-only files into \(PairRules.reserved)." }
        return "Run each folder pair now in its own mode (Update or Mirror)."
    }

    private var scheduleSummary: String {
        guard profile.schedule.enabled else { return "Runs when you start it" }
        let window = profile.schedule.windowHours.map { "up to \(Int($0)) hours" } ?? "until done"
        return "Nightly at \(profile.schedule.timeText), \(window)"
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Add a Folder Pair", systemImage: "folder.badge.plus")
        } description: {
            Text("Choose a folder on your Mac and a backup folder in Google Drive. Start with Update to upload changes and keep existing Drive files.")
        } actions: {
            if model.connections.isEmpty {
                Button("Connect Google Drive…") { model.selection = .connections }
                    .buttonStyle(.borderedProminent)
            } else {
                Button("Add Folder Pair…") { editingPair = newPair() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                showSchedule = true
            } label: {
                Label("Schedule", systemImage: profile.schedule.enabled ? "moon.fill" : "moon")
            }
            .help(profile.schedule.enabled ? scheduleSummary : "Set up a nightly backup")

            Button {
                model.openComparison(profile, pairID: selectedPair, compareAll: true)
            } label: {
                Label("Compare", systemImage: "arrow.left.arrow.right.square")
            }
            .help("Open the preview for this backup and compare any folder pair without results")
            .disabled(profile.pairs.isEmpty || (model.isRunning && !profile.pairs.contains { model.compares[$0.id] != nil }))

            Button {
                model.start(profile)
            } label: {
                Label("Back Up Now", systemImage: "icloud.and.arrow.up")
            }
            .help(backUpHelp)
            .disabled(profile.pairs.isEmpty || model.isRunning)

            Menu {
                Button("Add Folder Pair…") { editingPair = newPair() }
                    .disabled(model.connections.isEmpty)
                Button("Schedule…") { showSchedule = true }
                Divider()
                Button("Delete Backup…", role: .destructive) { model.confirmDelete = profile }
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
            .help("More actions")
        }
    }

    private func newPair() -> FolderPair {
        FolderPair(remote: model.connections.first?.name ?? "")
    }

    // MARK: Pairs

    private var pairsSection: some View {
        let live = model.liveReport(for: profile.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Folder Pairs").font(.headline)
                Spacer()
                Button {
                    editingPair = newPair()
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .controlSize(.small)
                .disabled(model.connections.isEmpty)
            }
            .padding(.horizontal, 16)

            List(selection: $selectedPair) {
                ForEach(profile.pairs) { pair in
                    PairRow(pair: pair,
                            report: live?.pairs.first { $0.id == pair.id },
                            run: live,
                            compare: model.compares[pair.id],
                            onMode: { requestMode($0, for: pair) })
                        .tag(pair.id)
                }
            }
            .listStyle(.inset)
            .alternatingRowBackgrounds(.disabled)
            .scrollContentBackground(.hidden)
            .frame(height: CGFloat(min(profile.pairs.count, 4)) * 62 + 12)
            .contextMenu(forSelectionType: UUID.self) { ids in
                if let id = ids.first, let pair = profile.pairs.first(where: { $0.id == id }) {
                    pairMenu(pair)
                }
            } primaryAction: { ids in
                if let id = ids.first { editingPair = profile.pairs.first { $0.id == id } }
            }
        }
        .padding(.top, 12)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private func pairMenu(_ pair: FolderPair) -> some View {
        Button(model.compares[pair.id] == nil ? "Compare" : "View Comparison") {
            selectedPair = pair.id
            model.openComparison(profile, pairID: pair.id)
        }
        .disabled(model.isRunning && model.compares[pair.id] == nil)
        Button("Back Up This Pair Now") { model.start(profile, onlyPair: pair.id) }
            .disabled(model.isRunning)
        Picker("Mode", selection: Binding(get: { pair.mode }, set: { requestMode($0, for: pair) })) {
            ForEach(SyncMode.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        Divider()
        Button("Recover Versions…") { recoveryPair = pair }
            .disabled(model.isRunning)
        Button("Edit…") { editingPair = pair }
        Button("Show in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: pair.source) }
        Divider()
        Button("Remove Pair", role: .destructive) {
            var copy = profile
            copy.pairs.removeAll { $0.id == pair.id }
            model.savePairChanges(copy)
        }
    }

    private func pairActions(for pair: FolderPair) -> some View {
        HStack {
            Button {
                model.openComparison(profile, pairID: pair.id)
            } label: {
                Label(model.compares[pair.id] == nil ? "Compare Selected Pair" : "View Comparison",
                      systemImage: "arrow.left.arrow.right.square")
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.isRunning && model.compares[pair.id] == nil)
            Button("Edit Pair…") { editingPair = pair }
            Button("Recover Versions…") { recoveryPair = pair }
                .disabled(model.isRunning)
        }
        .padding(.horizontal, 16)
    }

    // MARK: Compare

    private func comparisonPage(for pair: FolderPair) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    backButton("Back to \(profile.name)") { model.openProfile(profile.id) }
                    Spacer()
                    if profile.pairs.count > 1 {
                        Button("Compare All Again") { model.compareAll(profile) }
                            .disabled(model.isRunning || model.isComparing(profile))
                    }
                }
                HStack(alignment: .center) {
                    if profile.pairs.count > 1 {
                        Picker("Folder Pair", selection: Binding(
                            get: { pair.id },
                            set: { next in
                                selectedPair = next
                                model.openComparison(profile, pairID: next)
                            }
                        )) {
                            ForEach(profile.pairs) { candidate in
                                Text(candidate.displayName).tag(candidate.id)
                            }
                        }
                        .fixedSize(horizontal: true, vertical: false)
                    } else {
                        Text(pair.displayName)
                            .font(.headline)
                            .lineLimit(1)
                    }
                    Spacer()
                    if case .done(let result) = model.compares[pair.id] {
                        let planned = result.tallies.upload
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("Planned Upload")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("\(Format.bytes(planned.bytes)) · \(Format.count(planned.files)) \(planned.files == 1 ? "file" : "files")")
                                .font(.title3.weight(.semibold))
                                .monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .padding(16)
            Divider()
            compareArea(for: pair)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func compareArea(for pair: FolderPair) -> some View {
        switch model.compares[pair.id] {
        case .none:
            ContentUnavailableView {
                Label("Compare “\(pair.displayName)”", systemImage: "arrow.left.arrow.right.square")
            } description: {
                Text("See what's new, changed, the same, and only on Drive before anything uploads.")
            } actions: {
                Button("Compare") { model.compare(pair, in: profile) }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isRunning)
            }
        case .running(let progress):
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.large)
                Text("Comparing “\(pair.displayName)”…")
                    .font(.headline)
                if let limit = progress.googleDriveLimit, limit.retrying {
                    Label(limit.description, systemImage: "clock.badge.exclamationmark")
                        .foregroundStyle(.orange)
                }
                Text("Listed \(Format.count(progress.listed)) items · checked \(Format.count(progress.checks))")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Button("Stop Comparison") { model.cancelCompare(pair.id) }
            }
        case .failed(let message):
            ContentUnavailableView {
                Label("Compare Didn't Finish", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { model.compare(pair, in: profile) }
            }
        case .done(let result):
            CompareView(pair: pair, result: result,
                        onMirror: {
                            if result.removals.isEmpty {
                                model.startReviewedMirror(profile, pair: pair, result: result)
                            } else {
                                mirrorReview = MirrorReview(pair: pair, result: result)
                            }
                        },
                        onUpdate: { model.start(profile, onlyPair: pair.id) },
                        onCompare: { model.compare(pair, in: profile) },
                        onRecover: { recoveryPair = pair },
                        onExclude: { model.excludeFromCompare($0, pair: pair, profileID: profile.id) },
                        running: model.isRunning)
                .id(pair.id)
        }
    }
}

/// An icon on a tinted rounded tile, like the endpoints in System Settings.
struct IconTile: View {
    let symbol: String
    let tone: IconTone
    var size: CGFloat = 30

    @Environment(\.backgroundProminence) private var background
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let glyph = Image(systemName: symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
        if isEnabled, background == .standard {
            glyph.foregroundStyle(.white)
                .background(tone.tileColor, in: RoundedRectangle(cornerRadius: size * 0.24))
        } else {
            glyph
        }
    }
}

struct PairRow: View {
    let pair: FolderPair
    let report: PairReport?
    let run: RunReport?
    let compare: CompareState?
    let onMode: (SyncMode) -> Void

    var body: some View {
        HStack(spacing: 12) {
            endpoint(tile: IconTile(symbol: "folder.fill", tone: .mac), title: pair.displayName,
                     detail: (pair.source as NSString).abbreviatingWithTildeInPath)
            Image(systemName: pair.mode == .mirror ? "equal" : "arrow.right")
                .font(.body.weight(.semibold))
                .iconTint(pair.mode == .mirror ? .change : .mac)
                .frame(width: 18)
                .accessibilityLabel(pair.mode == .mirror ? "mirrors to" : "uploads to")
            endpoint(tile: IconTile(symbol: "icloud.fill", tone: .drive),
                     title: pair.destination.split(separator: "/").last.map(String.init) ?? pair.destination,
                     detail: "\(pair.remote) · \(pair.destination)")
            Spacer(minLength: 8)
            status
            Picker("Mode", selection: Binding(get: { pair.mode }, set: onMode)) {
                ForEach(SyncMode.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help(pair.mode.explanation)
        }
        .padding(.vertical, 6)
    }

    private func endpoint(tile: IconTile, title: String, detail: String) -> some View {
        HStack(spacing: 9) {
            tile
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.medium).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
        }
        .frame(minWidth: 150, idealWidth: 240, maxWidth: 260, alignment: .leading)
    }

    @ViewBuilder
    private var status: some View {
        if let report, let run, run.state == .quota {
            let status = FolderPairRunStatus(pair: report, in: run)
            Text(status.label).foregroundStyle(color(status.state))
        } else if let report, report.state.isActive {
            if let p = report.progress, p.totalBytes > 0 {
                ProgressView(value: p.fraction ?? 0).frame(width: 100)
            } else {
                Text(report.state.label).foregroundStyle(.secondary)
            }
        } else if case .running = compare {
            ProgressView().controlSize(.small)
        } else if case .done(let result) = compare {
            let upload = result.tallies.upload
            if pair.mode == .mirror && !result.mirrorReady {
                Label("Mirror needs review", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            } else if !result.hasUpdates && pair.mode == .update && result.tallies.newerOnDrive.files > 0 {
                Text("\(result.tallies.newerOnDrive.files.formatted()) newer on Drive")
                    .foregroundStyle(.secondary)
            } else if !result.hasUpdates && (pair.mode == .update || result.removals.isEmpty) {
                Label("Up to date", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                VStack(alignment: .trailing, spacing: 1) {
                    if upload.files > 0 {
                        Text("\(Format.count(upload.files)) to upload · \(Format.bytes(upload.bytes))")
                    }
                    if result.pendingFolderCreations > 0 {
                        Text("\(result.pendingFolderCreations.formatted()) folders to create")
                    }
                    if pair.mode == .mirror && !result.removals.isEmpty {
                        Text("\(Format.count(Int64(result.removals.count))) to remove")
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
        } else if !pair.includeSubfolders.isEmpty || !pair.excludedSubfolders.isEmpty {
            let selected = pair.includeSubfolders.isEmpty ? "Whole folder" : "\(pair.includeSubfolders.count) selected"
            let excluded = pair.excludedSubfolders.isEmpty ? "" : " · \(pair.excludedSubfolders.count) excluded"
            Text(selected + excluded)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}
