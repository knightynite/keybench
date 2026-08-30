import SwiftUI
import UniformTypeIdentifiers

/// Type or paste your own passage, or load a plain text file, and save it for reuse.
struct CustomTextEditor: View {
    @Bindable var app: AppState
    @Binding var isPresented: Bool

    @State private var name = ""
    @State private var body_ = ""
    @State private var saved: [(id: Int64, name: String)] = []
    @State private var importing = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Custom text").font(.title3.weight(.semibold))

            if !saved.isEmpty {
                HStack {
                    Text("Saved").font(.caption).foregroundStyle(.secondary)
                    ForEach(saved, id: \.id) { entry in
                        Button(entry.name) { load(entry) }
                            .controlSize(.small)
                            .contextMenu {
                                Button("Delete", role: .destructive) { delete(entry) }
                            }
                    }
                    Spacer()
                }
            }

            TextField("Name", text: $name).textFieldStyle(.roundedBorder)
            TextEditor(text: $body_)
                .font(Theme.monoSmall)
                .frame(minHeight: 220)
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.secondary.opacity(0.3)))

            HStack {
                Text("\(wordCount) words").font(.caption).foregroundStyle(.secondary)
                Button("Load a .txt file") { importing = true }.controlSize(.small)
                if let error {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
                Spacer()
                Button("Cancel") { isPresented = false }
                Button("Use this text") { use() }
                    .buttonStyle(.borderedProminent)
                    .disabled(wordCount == 0)
            }
        }
        .padding(20)
        .frame(width: 620)
        .onAppear(perform: reload)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText]) { result in
            switch result {
            case .success(let url):
                // Files chosen through the picker come with a security scope that has to
                // be claimed explicitly, even outside the sandbox.
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    body_ = try String(contentsOf: url, encoding: .utf8)
                    if name.isEmpty { name = url.deletingPathExtension().lastPathComponent }
                    error = nil
                } catch {
                    self.error = "Could not read that file."
                }
            case .failure(let e):
                self.error = e.localizedDescription
            }
        }
    }

    private var wordCount: Int {
        body_.split(whereSeparator: { $0.isWhitespace }).count
    }

    private func reload() {
        saved = (try? app.store.db.query(
            "SELECT id, name FROM custom_corpus ORDER BY created_at DESC", []
        ) { ($0.int(0), $0.text(1)) }) ?? []
    }

    private func load(_ entry: (id: Int64, name: String)) {
        name = entry.name
        body_ = (try? app.store.db.queryOne("SELECT body FROM custom_corpus WHERE id = ?",
                                            [.init(entry.id)]) { $0.text(0) }) as? String ?? ""
    }

    private func delete(_ entry: (id: Int64, name: String)) {
        _ = try? app.store.db.run("DELETE FROM custom_corpus WHERE id = ?", [.init(entry.id)])
        reload()
    }

    private func use() {
        let title = name.isEmpty ? "Custom" : name
        if !name.isEmpty {
            _ = try? app.store.db.run("""
                INSERT INTO custom_corpus (name, body, created_at) VALUES (?, ?, ?)
                ON CONFLICT(name) DO UPDATE SET body = excluded.body
                """, [.text(title), .text(body_), .double(Date().timeIntervalSince1970)])
        }
        app.apply { c in
            c.corpus = .custom(title)
            c.customBody = body_
            // Custom text is used as written, so the run ends when the passage does.
            c.mode = .quote
        }
        isPresented = false
    }
}
