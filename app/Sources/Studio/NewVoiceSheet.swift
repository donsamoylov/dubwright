import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Новый персонаж или правка прежнего: пример голоса, описание (промт) или и то и другое.
struct NewVoiceSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) private var dismiss
    var editing: Voice? = nil
    var group: VoiceGroup? = nil      // новый персонаж сразу в эту группу
    @State private var origSample: URL? = nil
    @State private var origPrompt = ""
    @State private var name = ""
    @State private var project = ""
    @State private var sample: URL? = nil
    @State private var prompt = ""
    @State private var sampleText = ""   // что сказано в образце (нужно для реплик по тексту)
    @State private var variants: [URL] = []
    @State private var chosen: URL? = nil
    @State private var working = false
    @State private var err: String? = nil

    private var hasPrompt: Bool { !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// варианты нужны, если описание новое или поменялся пример
    private var needsVariants: Bool { hasPrompt && (editing == nil || prompt != origPrompt || sample != origSample) }
    private var ready: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && (needsVariants ? chosen != nil : sample != nil) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(editing == nil ? "New Character" : "Edit Character").font(.title2.bold())
                if editing == nil, let g = group { Text("in group “\(g.name)”").foregroundStyle(.secondary) }
            }

            HStack(spacing: 12) {
                TextField("Name", text: $name).textFieldStyle(.roundedBorder).frame(width: 220)
                Picker("", selection: $project) {
                    ForEach(store.projectKeys, id: \.self) { Text(store.registry.projects[$0]?.title ?? $0).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(editing != nil || group != nil)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Voice sample").font(.headline)
                HStack(spacing: 10) {
                    Button { pick() } label: {
                        Label(sample == nil ? "Load Audio…" : "Replace Audio…", systemImage: "square.and.arrow.down")
                    }
                    if let s = sample {
                        Text(s.lastPathComponent).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                        Button { player.stop(); sample = nil; reset() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                            .buttonStyle(.plain)
                            .help("Remove the sample")
                    } else {
                        Text("5–15 seconds, one voice, no music").foregroundStyle(.secondary)
                    }
                }
                if let s = sample { AudioStrip(url: s, height: 30) }
                if sample != nil && !needsVariants {
                    TextField("What is said in the sample (for text lines; read automatically if empty)", text: $sampleText, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...3)
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard let u = urls.first else { return false }
                sample = u
                reset()
                return true
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Voice description").font(.headline)
                TextField("e.g. low husky male voice, about 50, sounds tired", text: $prompt, axis: .vertical)
                    .lineLimit(2...4)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: prompt) { _, _ in reset() }
                Text(sample == nil ? "Description only: a voice is designed from it." :
                     hasPrompt ? "Sample and description: the sample voice, adjusted by the description." : "Sample only: the voice as in the recording.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            if !variants.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Pick a variant").font(.headline)
                    ForEach(Array(variants.enumerated()), id: \.offset) { i, u in
                        HStack(spacing: 10) {
                            Button { chosen = u } label: {
                                Image(systemName: chosen == u ? "largecircle.fill.circle" : "circle")
                            }
                            .buttonStyle(.plain)
                            .help("Choose this variant")
                            AudioStrip(url: u, height: 28) {
                                Button { chosen = u } label: { Text("Variant \(i + 1)") }
                                    .buttonStyle(.plain)
                                    .frame(width: 76, alignment: .leading)
                            }
                        }
                    }
                }
            }

            if let err { Text(err).foregroundStyle(.red) }
            if working, !store.status.isEmpty { Text(store.status).foregroundStyle(.secondary) }

            HStack {
                Button("Cancel") { player.stop(); store.dropVariants(variants); dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if working { ProgressView().controlSize(.small) }
                if needsVariants {
                    Button(variants.isEmpty ? "Suggest Variants" : "More Variants") { makeVariants() }
                        .disabled(working || (sample == nil && !hasPrompt))
                }
                Button(editing == nil ? "Create" : "Save") { create() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!ready || working)
            }
        }
        .padding(24)
        .frame(width: 560)
        .onAppear {
            if let v = editing {
                name = v.name
                project = v.project
                sample = v.sample.map { URL(fileURLWithPath: $0) }
                origSample = sample
                prompt = v.prompt ?? ""
                origPrompt = prompt
                sampleText = (v.refs["ru"] ?? v.refs.values.first)?.text.replacingOccurrences(of: "+", with: "") ?? ""
            } else if let g = group { project = g.project
            } else if let p = store.voice?.project, store.registry.projects[p] != nil { project = p }
            if store.registry.projects[project] == nil { project = store.defaultProject }
        }
    }

    private func reset() {
        store.dropVariants(variants)
        variants = []
        chosen = nil
    }

    private func pick() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.audio]
        p.allowsMultipleSelection = false
        if p.runModal() == .OK, let u = p.url {
            sample = u
            reset()
        }
    }

    private func makeVariants() {
        err = nil
        working = true
        let old = variants
        Task {
            do {
                let v = try await store.variants(prompt: prompt.trimmingCharacters(in: .whitespacesAndNewlines), sample: sample)
                store.dropVariants(old)
                variants = v
                chosen = v.first
            } catch { err = error.localizedDescription }
            working = false
        }
    }

    private func create() {
        player.stop()
        guard let wav = needsVariants ? chosen : sample else { return }
        do {
            if let v = editing {
                try store.updateVoice(v, name: name, wav: wav, prompt: hasPrompt ? prompt : nil, sampleText: sampleText)
            } else {
                try store.addVoice(name: name, project: project, wav: wav, prompt: hasPrompt ? prompt : nil,
                                   group: group?.project == project ? group?.id : nil, sampleText: sampleText)
            }
            store.dropVariants(variants)
            dismiss()
        } catch { err = error.localizedDescription }
    }
}
