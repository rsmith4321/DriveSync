import DriveSyncCore
import SwiftUI

struct ProfileView: View {
    @Environment(AppModel.self) private var model
    let profile: Profile

    @State private var name = ""
    @State private var editingPair: FolderPair?
    @State private var selectedPair: UUID?
    @State private var showSchedule = false
    @State private var mirrorReview: MirrorReview?
    @State private var confirmDelete = false

    var body: some View {
        VStack(spacing: 0) {
            header
            if let live = model.liveReport(for: profile.id) {
                LiveProgressCard(report: live, compact: true)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
            }
            Divider()
            if profile.pairs.isEmpty {
                ContentUnavailableView {
                    Label("Add a folder pair", systemImage: "folder.badge.plus")
                } description: {
                    Text("Pick a folder on your Mac and a folder in Google Drive. DriveSync uploads what's new and changed, and never deletes on Drive unless you choose Mirror and approve the list.")
                } actions: {
                    Button("Add Folder Pair…") { editingPair = newPair() }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.connections.isEmpty)
                    if model.connections.isEmpty {
                        Button("Connect Google Drive First") { model.selection = .connections }
                    }
                }
            } else {
                pairsList
                Divider()
                compareArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .navigationTitle(profile.name)
        .navigationSubtitle(scheduleSummary)
        .toolbar { toolbar }
        .onAppear {
            name = profile.name
            if selectedPair == nil { selectedPair = profile.pairs.first?.id }
        }
        .sheet(item: $editingPair) { pair in
            PairEditor(profile: profile, pair: pair)
        }
        .sheet(isPresented: $showSchedule) {
            ScheduleEditor(profile: profile)
        }
        .sheet(item: $mirrorReview) { review in
            MirrorReviewSheet(review: review) {
                model.start(profile, mode: .mirror, onlyPair: review.pair.id, approvals: [review.pair.id: review.result.removalDigest])
            }
        }
        .confirmationDialog("Delete “\(profile.name)”?", isPresented: $confirmDelete) {
            Button("Delete Backup", role: .destructive) { model.delete(profile) }
        } message: {
            Text("This removes the backup settings and its schedule. Nothing is deleted from your Mac or Google Drive.")
        }
    }

    private var scheduleSummary: String {
        guard profile.schedule.enabled else { return "Runs when you start it" }
        let window = profile.schedule.windowHours.map { "for up to \(Int($0)) hours" } ?? "until done"
        return "Every night at \(profile.schedule.timeText), \(window)"
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            TextField("Backup name", text: $name)
                .textFieldStyle(.plain)
                .font(.title2.weight(.semibold))
                .onSubmit(rename)
                .frame(maxWidth: 360)
            Spacer()
            Button {
                showSchedule = true
            } label: {
                Label(scheduleSummary, systemImage: profile.schedule.enabled ? "moon.stars.fill" : "moon.stars")
            }
            .buttonStyle(.link)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func rename() {
        guard name != profile.name else { return }
        var copy = profile
        copy.name = name
        if !model.save(copy) { name = profile.name }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Button {
                model.compareAll(profile)
            } label: {
                Label("Compare", systemImage: "rectangle.split.2x1")
            }
            .help("See what will upload, without changing anything")
            .disabled(profile.pairs.isEmpty || model.isComparing(profile))

            Button {
                model.start(profile)
            } label: {
                Label("Update", systemImage: "icloud.and.arrow.up")
            }
            .help("Upload new and changed files. Never deletes on Drive.")
            .disabled(profile.pairs.isEmpty || model.isRunning)

            Menu {
                Button("Schedule…") { showSchedule = true }
                Button("Add Folder Pair…") { editingPair = newPair() }
                    .disabled(model.connections.isEmpty)
                Divider()
                Button("Delete Backup…", role: .destructive) { confirmDelete = true }
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
        }
    }

    private func newPair() -> FolderPair {
        FolderPair(remote: model.connections.first?.name ?? "")
    }

    // MARK: Pairs

    private var pairsList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Folder pairs").font(.headline)
                Spacer()
                Button {
                    editingPair = newPair()
                } label: {
                    Label("Add Folder Pair", systemImage: "plus")
                }
                .buttonStyle(.borderless)
            }
            ForEach(profile.pairs) { pair in
                PairRow(pair: pair, report: model.liveReport(for: profile.id)?.pairs.first { $0.id == pair.id },
                        compare: model.compares[pair.id], selected: selectedPair == pair.id)
                    .contentShape(Rectangle())
                    .onTapGesture { selectedPair = pair.id }
                    .contextMenu { pairMenu(pair) }
                    .overlay(alignment: .trailing) {
                        Menu {
                            pairMenu(pair)
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .padding(.trailing, 10)
                    }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private func pairMenu(_ pair: FolderPair) -> some View {
        Button("Compare") { selectedPair = pair.id; model.compare(pair, in: profile) }
        Button("Update This Pair") { model.start(profile, onlyPair: pair.id) }
            .disabled(model.isRunning)
        Button("Edit…") { editingPair = pair }
        Button("Show in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: pair.source) }
        Divider()
        Button("Remove Pair", role: .destructive) {
            var copy = profile
            copy.pairs.removeAll { $0.id == pair.id }
            model.save(copy)
        }
    }

    // MARK: Compare

    @ViewBuilder
    private var compareArea: some View {
        let pair = profile.pairs.first { $0.id == selectedPair } ?? profile.pairs.first
        if let pair {
            switch model.compares[pair.id] {
            case .none:
                ContentUnavailableView {
                    Label("Compare “\(pair.displayName)”", systemImage: "rectangle.split.2x1")
                } description: {
                    Text("Compare lists what is new, changed, the same, and only on Drive. It uploads nothing.")
                } actions: {
                    Button("Compare") { model.compare(pair, in: profile) }
                }
            case .running(let progress):
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Comparing “\(pair.displayName)”…").font(.headline)
                    Text("Checked \(Format.count(progress.checks)) files, listed \(Format.count(progress.listed))")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Button("Stop") { model.cancelCompare(pair.id) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                ContentUnavailableView {
                    Label("Compare didn't finish", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                } actions: {
                    Button("Try Again") { model.compare(pair, in: profile) }
                }
            case .done(let result):
                CompareView(pair: pair, result: result,
                            onMirror: { mirrorReview = MirrorReview(pair: pair, result: result) },
                            onUpdate: { model.start(profile, onlyPair: pair.id) },
                            running: model.isRunning)
            }
        }
    }
}

struct PairRow: View {
    let pair: FolderPair
    let report: PairReport?
    let compare: CompareState?
    let selected: Bool

    var body: some View {
        HStack(spacing: 12) {
            endpoint(icon: "folder.fill", tint: .blue, title: pair.displayName, detail: pair.source)
            Image(systemName: "arrow.right")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.secondary)
            endpoint(icon: "icloud.fill", tint: .teal, title: pair.destination.split(separator: "/").last.map(String.init) ?? pair.destination,
                     detail: "\(pair.remote): \(pair.destination)")
            Spacer(minLength: 8)
            status
                .padding(.trailing, 36)
        }
        .padding(10)
        .background(selected ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 8))
    }

    private func endpoint(icon: String, tint: Color, title: String, detail: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(tint).font(.title3)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.medium).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
        }
        .frame(minWidth: 180, maxWidth: 320, alignment: .leading)
    }

    @ViewBuilder
    private var status: some View {
        if let report, report.state.isActive {
            if let p = report.progress, p.totalBytes > 0 {
                ProgressView(value: p.fraction ?? 0).frame(width: 90)
            } else {
                Text(report.state.label).foregroundStyle(.secondary)
            }
        } else if case .running = compare {
            ProgressView().controlSize(.small)
        } else if case .done(let result) = compare {
            let upload = result.tallies.upload
            if upload.files == 0 {
                Label("Up to date", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Text("\(Format.count(upload.files)) to upload · \(Format.bytes(upload.bytes))")
                    .foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }
}
