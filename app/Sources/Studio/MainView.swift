import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Слева — персонажи. Справа — три шага: ваш голос → дубли → скачать.
struct MainView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @StateObject private var rec = Recorder()
    @State private var showNew = false
    @State private var newInGroup: VoiceGroup? = nil
    @State private var groupEdit: GroupEdit? = nil
    @State private var groupName = ""
    @State private var deletingGroup: VoiceGroup? = nil

    /// окно с именем группы: новая (в проекте, можно сразу с персонажем) или переименование
    enum GroupEdit: Identifiable {
        case new(project: String, with: String?)
        case rename(VoiceGroup)
        var id: String {
            switch self {
            case .new(let p, let v): return "new:\(p):\(v ?? "")"
            case .rename(let g): return "rename:\(g.id)"
            }
        }
    }
    @State private var editing: Voice? = nil
    @State private var confirmDelete = false
    @State private var confirmClear = false

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            VStack(spacing: 0) {
                if let v = store.voice {
                    ScrollView {
                        VStack(spacing: 12) {
                            header(v)
                            Step(n: 1, title: "Your voice", hint: "Say the line the way it should sound: stress, intonation, emotion.",
                                 done: store.recording != nil) { recorder }
                                .dropDestination(for: URL.self) { urls, _ in
                                    guard let u = urls.first else { return false }
                                    store.importRecording(u)
                                    return true
                                }
                            Step(n: 2, title: "Takes", hint: "Your recording in the character's voice.", done: !store.takes(for: v).isEmpty) { takes }
                            Step(n: 3, title: "Export", done: false) { download }
                        }
                        .padding(20)
                    }
                } else {
                    ContentUnavailableView {
                        Label("Choose a character", systemImage: "person.crop.circle")
                    } description: {
                        Text("Pick one on the left or create a new one")
                    } actions: {
                        Button("New Character") { newInGroup = nil; showNew = true }
                    }
                }
                footer
            }
        }
        .sheet(isPresented: $showNew) { NewVoiceSheet(group: newInGroup) }
        .sheet(item: $editing) { v in NewVoiceSheet(editing: v) }
        .alert(deleteTitle, isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { if let v = store.voice { store.deleteVoice(v) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(deleteMessage)
        }
    }

    // MARK: персонажи

    private var sidebar: some View {
        List(selection: $store.voiceID) {
            ForEach(store.projectKeys, id: \.self) { p in
                Section(isExpanded: store.expanded("p:" + p)) {
                    ForEach(store.groups(in: p)) { g in
                        DisclosureGroup(isExpanded: store.expanded("g:" + g.id)) {
                            ForEach(store.voices(in: p, group: g.id)) { v in voiceRow(v) }
                        } label: {
                            groupRow(g)
                        }
                    }
                    ForEach(store.voices(in: p, group: nil)) { v in voiceRow(v) }
                } header: {
                    Text(projectTitle(p))
                        .contentShape(Rectangle())
                        .contextMenu {
                            Button("New Group in “\(projectTitle(p))”…") { askNewGroup(p) }
                        }
                        .dropDestination(for: String.self) { ids, _ in
                            ids.forEach { store.move($0, to: nil) }
                            return !ids.isEmpty
                        }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 12) {
                Button { newInGroup = nil; showNew = true } label: {
                    Label("New Character", systemImage: "plus").lineLimit(1).fixedSize()
                }
                Spacer(minLength: 4)
                Button { askNewGroup(store.voice?.project ?? store.projectKeys.first ?? "observer") } label: {
                    Image(systemName: "folder.badge.plus")
                }
                .help("New character group")
                Button { confirmDelete = true } label: { Image(systemName: "trash") }
                    .help("Delete character")
                    .disabled(store.voice == nil)
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 320)
        .alert(groupEditTitle, isPresented: Binding(get: { groupEdit != nil }, set: { if !$0 { groupEdit = nil } })) {
            TextField("Group name", text: $groupName)
            Button(groupEditIsNew ? "Create" : "Save") { commitGroupEdit() }
            Button("Cancel", role: .cancel) { groupEdit = nil }
        }
        .alert("Delete group “\(deletingGroup?.name ?? "")”?",
               isPresented: Binding(get: { deletingGroup != nil }, set: { if !$0 { deletingGroup = nil } })) {
            Button("Delete Group", role: .destructive) { if let g = deletingGroup { store.deleteGroup(g) }; deletingGroup = nil }
            Button("Cancel", role: .cancel) { deletingGroup = nil }
        } message: {
            Text("Characters and their takes stay: they move to “\(projectTitle(deletingGroup?.project ?? ""))” without a group.")
        }
    }

    private func projectTitle(_ p: String) -> String { store.registry.projects[p]?.title ?? p }

    private func voiceRow(_ v: Voice) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(v.name)
            if let a = v.about, !a.isEmpty {
                Text(a).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.vertical, 2)
        .tag(v.id)
        .draggable(v.id)
        .contextMenu {
            Button("Edit “\(v.name)”…") { store.voiceID = v.id; editing = v }
            Menu("Move to Group") {
                ForEach(store.groups(in: v.project)) { g in
                    Button(g.name) { store.move(v.id, to: g.id) }.disabled(store.group(of: v)?.id == g.id)
                }
                if !store.groups(in: v.project).isEmpty { Divider() }
                Button("New Group…") { askNewGroup(v.project, with: v.id) }
                if store.group(of: v) != nil { Button("No Group") { store.move(v.id, to: nil) } }
            }
            Divider()
            Button("Delete “\(v.name)”…", role: .destructive) { store.voiceID = v.id; confirmDelete = true }
        }
    }

    private func groupRow(_ g: VoiceGroup) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "folder").foregroundStyle(.secondary)
            Text(g.name).fontWeight(.medium)
            Spacer(minLength: 4)
            Text("\(store.voices(in: g.project, group: g.id).count)").font(.caption).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { ids, _ in
            ids.forEach { store.move($0, to: g.id) }
            return !ids.isEmpty
        }
        .contextMenu {
            Button("New Character in Group…") { newInGroup = g; showNew = true }
            Button("Rename…") { groupName = g.name; groupEdit = .rename(g) }
            Divider()
            Button("Delete Group…", role: .destructive) {
                if store.voices(in: g.project, group: g.id).isEmpty { store.deleteGroup(g) } else { deletingGroup = g }
            }
        }
    }

    private func askNewGroup(_ p: String, with v: String? = nil) {
        groupName = ""
        groupEdit = .new(project: p, with: v)
    }

    private var groupEditIsNew: Bool { if case .new = groupEdit { return true } else { return false } }

    private var groupEditTitle: String {
        switch groupEdit {
        case .new(let p, _): return "New group in “\(projectTitle(p))”"
        case .rename(let g): return "Rename “\(g.name)”"
        case nil: return ""
        }
    }

    private func commitGroupEdit() {
        switch groupEdit {
        case .new(let p, let v):
            if let g = store.addGroup(project: p, name: groupName), let v { store.move(v, to: g.id) }
        case .rename(let g):
            store.renameGroup(g, to: groupName)
        case nil: break
        }
        groupEdit = nil
    }

    private func header(_ v: Voice) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(v.name).font(.title2.bold())
                    if let a = v.about, !a.isEmpty {
                        Text(a).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer()
                Button { editing = v } label: { Label("Edit", systemImage: "pencil") }
                    .help("Change the voice sample, description or name")
            }
            if let s = v.sample {
                AudioStrip(url: URL(fileURLWithPath: s), height: 36) {
                    Text("Sample").foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.15)))
    }

    private var deleteTitle: String { "Delete “\(store.voice?.name ?? "")”?" }
    private var deleteMessage: String {
        guard let v = store.voice else { return "" }
        if store.ownsSample(v) {
            return "The voice sample goes to the Trash. Finished takes stay."
        }
        return "The character is removed from the list. Game files and finished takes stay."
    }

    // MARK: 2

    private var recorder: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Button {
                    if rec.recording {
                        if let u = rec.stop() { store.setRecording(u) }
                    } else {
                        player.stop()
                        Task { if !(await rec.start()) && rec.denied { store.error = "No microphone access: System Settings → Privacy & Security → Microphone" } }
                    }
                } label: {
                    Label(rec.recording ? "Stop" : (store.recording == nil ? "Record" : "Re-record"),
                          systemImage: rec.recording ? "stop.fill" : "mic.fill")
                        .frame(minWidth: 110)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.large)
                .keyboardShortcut("r", modifiers: .command)
                if rec.recording {
                    Text(clock(rec.elapsed)).monospacedDigit().foregroundStyle(.red)
                } else {
                    Button { store.pickRecording() } label: { Label("Replace with File…", systemImage: "folder") }
                        .controlSize(.large)
                        .help("Use an existing recording from a file (or drag it here)")
                }
                Spacer()
            }
            if rec.recording {
                LiveWave(levels: rec.levels, height: 40)
            } else if let r = store.recording {
                AudioStrip(url: r, height: 40)
            }
        }
    }

    // MARK: 3

    private var takes: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Button { store.generate() } label: {
                    Label("Generate Takes", systemImage: "waveform").frame(minWidth: 190)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(store.recording == nil || store.voice == nil || store.busy || rec.recording || !store.redoing.isEmpty)
                .keyboardShortcut(.return, modifiers: .command)
                if store.busy { ProgressView().controlSize(.small) }
                if store.recording == nil { Text("Record your voice first").foregroundStyle(.secondary) }
                Spacer()
                let n = store.takes(for: store.voice).count
                if n > 0 {
                    Button(role: .destructive) { confirmClear = true } label: {
                        Label("Clear (\(n))", systemImage: "trash")
                    }
                    .help("Move all takes of this character to the Trash")
                    .disabled(store.busy || !store.redoing.isEmpty)
                }
            }
            .alert("Move all takes of “\(store.voice?.name ?? "")” to the Trash?", isPresented: $confirmClear) {
                Button("Move to Trash", role: .destructive) { if let v = store.voice { store.trashAll(for: v, player: player) } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Takes: \(store.takes(for: store.voice).count). You can restore them from the Trash.")
            }
            let list = store.takes(for: store.voice)
            if !list.isEmpty {
                VStack(spacing: 0) {
                    ForEach(list.prefix(40)) { t in
                        TakeRow(t: t, fresh: t.batch == store.lastBatch)
                        if t.id != list.prefix(40).last?.id { Divider() }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
            }
        }
    }

    // MARK: 4

    private var download: some View {
        HStack(spacing: 12) {
            Button { store.download() } label: {
                Label(store.picked.isEmpty ? "Export" : "Export (\(store.picked.count))", systemImage: "arrow.down.circle")
                    .frame(minWidth: 130)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(store.picked.isEmpty)
            Text(store.picked.isEmpty ? "Check the takes to export" : "To Downloads → Dubwright")
                .foregroundStyle(.secondary)
            Spacer()
        }
    }

    private var footer: some View {
        HStack {
            if let e = store.error {
                Button { store.error = nil } label: {
                    Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).lineLimit(2)
                }
                .buttonStyle(.plain)
            } else {
                Text(store.status).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
        }
        .font(.callout)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

struct Step<Content: View>: View {
    let n: Int
    let title: String
    var hint: String? = nil
    var done: Bool
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle().fill(done ? Color.accentColor : Color.secondary.opacity(0.35))
                if done { Image(systemName: "checkmark").font(.caption.bold()) } else { Text("\(n)").font(.callout.bold()) }
            }
            .foregroundStyle(.white)
            .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.title3.bold())
                    if let hint { Text(hint).font(.callout).foregroundStyle(.secondary) }
                }
                content
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.15)))
    }
}

struct TakeRow: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    let t: Take
    let fresh: Bool

    var body: some View {
        HStack(spacing: 12) {
            AudioStrip(url: t.wav, height: 30, version: t.created) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text("Take \(t.take)").fontWeight(fresh ? .semibold : .regular)
                        if fresh { Text("new").font(.caption2.bold()).padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(Color.accentColor.opacity(0.2))) }
                    }
                    Text("\(t.id) · \(when)").font(.caption).foregroundStyle(.secondary)
                }
                .frame(width: 150, alignment: .leading)
            }
            if store.redoing.contains(t.id) {
                ProgressView().controlSize(.small).frame(width: 22)
            } else {
                Button { store.redo(t, player: player) } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .frame(width: 22)
                    .help("Redo the take: same recording, new variant (same ID)")
                    .disabled(store.busy)
            }
            Button { if player.current == t.wav { player.stop() }; store.trash(t) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .frame(width: 22)
                .help("Move the take to the Trash")
                .disabled(store.redoing.contains(t.id))
            Toggle("", isOn: Binding(get: { store.picked.contains(t.id) },
                                     set: { on in if on { store.picked.insert(t.id) } else { store.picked.remove(t.id) } }))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .help("Mark for export")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            guard let u = urls.first else { return false }
            store.replaceTake(t, with: u, player: player)
            return true
        }
        .contextMenu {
            Button("Redo") { store.redo(t, player: player) }.disabled(store.busy || store.redoing.contains(t.id))
            Button("Replace with File…") { store.pickTakeFile(t, player: player) }
            Divider()
            Button("Copy ID \(t.id)") { store.copyID(t) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([t.wav]) }
            Divider()
            Button("Move to Trash", role: .destructive) { store.trash(t) }
        }
    }

    private var when: String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        guard let d = f.date(from: t.created) else { return "" }
        let o = DateFormatter()
        o.locale = Locale(identifier: "en_US")
        o.dateFormat = Calendar.current.isDateInToday(d) ? "HH:mm" : "MMM d HH:mm"
        return o.string(from: d)
    }
}
