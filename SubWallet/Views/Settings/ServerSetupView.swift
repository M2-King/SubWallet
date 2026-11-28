import SwiftUI
import UIKit

/// Connects SubWallet to the user's own sync server (see /server in the repo).
struct ServerSetupView: View {
    let existing: ServerConfig?
    let onSave: (ServerConfig) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var token = ""
    @State private var key = ""
    @State private var testing = false
    @State private var error: String?
    @State private var copied = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("http://1.2.3.4:8787", text: $address)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Access token", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Server")
                } footer: {
                    Text("The address and token of the SubWallet sync server running on your cloud server.")
                }

                Section {
                    TextField("SW-XXXXX-XXXXX-XXXXX-XXXXX-XXXXX", text: $key, axis: .vertical)
                        .font(.system(.body, design: .monospaced))
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                    Button("Create New Key") {
                        key = ServerConfig.newKey()
                        copied = false
                    }
                    Button("Paste") {
                        if let s = UIPasteboard.general.string { key = s.trimmingCharacters(in: .whitespacesAndNewlines) }
                    }
                    if !key.isEmpty {
                        Button(copied ? String(localized: "Copied") : String(localized: "Copy Key")) {
                            UIPasteboard.general.string = ServerConfig.normalizeKey(key) ?? key
                            Haptics.success()
                            copied = true
                        }
                    }
                } header: {
                    Text("Encryption key")
                } footer: {
                    Text("Create the key on your first device, then enter the same key on your other devices. Your subscriptions are encrypted with it before they leave the device, so the server only stores data it can’t read. Keep a copy: without the key the data can’t be recovered.")
                }

                Section {
                    Button {
                        Task { await connect() }
                    } label: {
                        HStack {
                            Text("Test & Connect").fontWeight(.semibold)
                            Spacer()
                            if testing { ProgressView() }
                        }
                    }
                    .disabled(testing || address.isEmpty || token.isEmpty || key.isEmpty)
                } footer: {
                    if let error {
                        Text(error).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(Text("Your Server"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                if let existing {
                    address = existing.baseURL.absoluteString
                    token = existing.token
                    key = existing.key
                }
            }
        }
    }

    @MainActor
    private func connect() async {
        error = nil
        guard let url = ServerConfig.normalizeURL(address) else {
            error = String(localized: "Enter the server address, like http://1.2.3.4:8787.")
            return
        }
        guard let k = ServerConfig.normalizeKey(key) else {
            error = String(localized: "The encryption key should look like SW-XXXXX-XXXXX-XXXXX-XXXXX-XXXXX.")
            return
        }
        let cfg = ServerConfig(baseURL: url, token: token.trimmingCharacters(in: .whitespacesAndNewlines), key: k)
        testing = true
        let problem = await ServerClient.test(cfg)
        testing = false
        if let problem {
            Haptics.warning()
            error = problem
            return
        }
        Haptics.success()
        onSave(cfg)
        dismiss()
    }
}
