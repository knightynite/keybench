import SwiftUI

/// Keyboard profiles: what the app detected, what the user knows about each board,
/// and the tools for fixing identity that IOKit cannot resolve on its own.
public struct KeyboardsView: View {
    @Environment(\.palette) private var palette
    @Bindable var app: AppState
    @State private var selection: Int64?
    @State private var mergeSource: Int64?

    public init(app: AppState) { self.app = app }

    public var body: some View {
        HSplitView {
            list.frame(minWidth: 200, idealWidth: 250, maxWidth: 320)
            detail.frame(minWidth: 360)
        }
        .onAppear { if selection == nil { selection = app.profiles.first?.id } }
    }

    private var list: some View {
        List(selection: $selection) {
            Section("Connected") {
                ForEach(app.capture.devices) { device in
                    let pid = app.capture.profileForDevice[device.id]
                    row(name: app.profileName(pid), device: device)
                        .tag(pid ?? -1)
                }
            }
            Section("All profiles") {
                ForEach(app.profiles) { p in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.name)
                        if !p.specSummary.isEmpty {
                            Text(p.specSummary).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .tag(p.id)
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func row(name: String, device: KeyboardDevice) -> some View {
        HStack(spacing: 8) {
            Circle().fill(palette.good).frame(width: 6, height: 6)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                Text("\(device.transport.rawValue) · \(device.identityBasis.rawValue)")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if device.isLikelyReceiver {
                Spacer()
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let id = selection, let profile = app.profiles.first(where: { $0.id == id }) {
            ProfileEditor(app: app, profile: profile, mergeSource: $mergeSource)
                .id(id)
        } else {
            ContentUnavailableView("No keyboard selected",
                                   systemImage: "keyboard",
                                   description: Text("Pick a keyboard to edit its specs."))
        }
    }
}

struct ProfileEditor: View {
    @Bindable var app: AppState
    @State var profile: Profile
    @Binding var mergeSource: Int64?
    @State private var linkedDevices: [String] = []

    init(app: AppState, profile: Profile, mergeSource: Binding<Int64?>) {
        self.app = app
        self._profile = State(initialValue: profile)
        self._mergeSource = mergeSource
    }

    var body: some View {
        Form {
            Section("Identity") {
                TextField("Name", text: $profile.name)
                TextField("Layout", text: $profile.layout)
                deviceLinks
            }
            Section("Build") {
                TextField("Switch", text: binding(\.switchType), prompt: Text("Gateron Brown"))
                TextField("Spring weight (g)", value: $profile.springG, format: .number)
                TextField("Actuation (mm)", value: $profile.actuationMM, format: .number)
                TextField("Keycaps", text: binding(\.keycap), prompt: Text("Cherry PBT"))
                TextField("Mounting", text: binding(\.mounting), prompt: Text("Gasket"))
                TextField("Lube", text: binding(\.lube))
                TextField("Firmware", text: binding(\.firmware), prompt: Text("QMK 0.22"))
            }
            Section("Notes") {
                TextEditor(text: binding(\.notes)).frame(minHeight: 60)
            }
            Section {
                Toggle("Retired", isOn: $profile.retired)
                    .help("Hidden from pickers, history is kept")
                mergeControls
            }
        }
        .formStyle(.grouped)
        .onChange(of: profile) { _, new in save(new) }
        .onAppear { linkedDevices = (try? app.store.devices(forProfile: profile.id)) ?? [] }
    }

    private var deviceLinks: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Linked devices").font(.caption).foregroundStyle(.secondary)
            if linkedDevices.isEmpty {
                Text("None. This profile is attributed by hand.")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
            ForEach(linkedDevices, id: \.self) { id in
                HStack {
                    Text(id).font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button {
                        try? app.store.unlinkDevice(id, fromProfile: profile.id)
                        linkedDevices.removeAll { $0 == id }
                    } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                }
            }
            // Adopting an unlinked device is how a board that moved USB ports gets
            // folded back into its existing profile.
            let unlinked = app.capture.devices.filter { d in
                !linkedDevices.contains(d.id)
            }
            if !unlinked.isEmpty {
                Menu("Link a connected device") {
                    ForEach(unlinked) { d in
                        Button(d.displayName) {
                            try? app.store.linkDevice(d.id, toProfile: profile.id)
                            linkedDevices.append(d.id)
                            app.capture.refreshDevices()
                        }
                    }
                }
                .menuStyle(.borderlessButton).controlSize(.small)
            }
        }
    }

    private var mergeControls: some View {
        Menu("Merge another profile into this one") {
            ForEach(app.profiles.filter { $0.id != profile.id }) { other in
                Button("\(other.name) →  \(profile.name)") {
                    try? app.store.mergeProfile(other.id, into: profile.id)
                    app.reloadProfiles()
                    app.capture.refreshDevices()
                }
            }
        }
        .help("Use this when one keyboard ended up with two profiles, for example after plugging it into a different USB port.")
    }

    private func binding(_ path: WritableKeyPath<Profile, String?>) -> Binding<String> {
        Binding(get: { profile[keyPath: path] ?? "" },
                set: { profile[keyPath: path] = $0.isEmpty ? nil : $0 })
    }

    private func save(_ p: Profile) {
        try? app.store.updateProfile(p)
        app.reloadProfiles()
    }
}
