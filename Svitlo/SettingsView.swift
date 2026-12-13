import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var base = ""
    @State private var queue = "3.1"

    var body: some View {
        NavigationStack {
            Form {
                Section("Черга") {
                    Picker("Моя черга", selection: $queue) {
                        ForEach(SvitloAPI.queues, id: \.self) { Text($0).tag($0) }
                    }
                }
                Section {
                    SecureField("Вставте ключ", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                    Button("Вставити з буфера") {
                        if let s = UIPasteboard.general.string { key = s.trimmingCharacters(in: .whitespacesAndNewlines) }
                    }
                } header: {
                    Text("API-ключ")
                } footer: {
                    Text("Зберігається лише на цьому iPhone у Keychain.")
                }
                Section {
                    TextField(SvitloAPI.defaultBase, text: $base)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Типова адреса") { base = SvitloAPI.defaultBase }
                } header: {
                    Text("Сервер")
                }
            }
            .navigationTitle("Налаштування")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Скасувати") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") {
                        store.queue = queue
                        store.base = base.isEmpty ? SvitloAPI.defaultBase : base
                        store.key = key.trimmingCharacters(in: .whitespacesAndNewlines)
                        dismiss()
                    }
                }
            }
            .onAppear {
                key = store.key
                base = store.base
                queue = store.queue
            }
        }
    }
}
