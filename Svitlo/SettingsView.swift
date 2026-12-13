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
                Section("Моя черга") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                        ForEach(SvitloAPI.queues, id: \.self) { q in
                            Button { queue = q } label: {
                                Text(q)
                                    .font(AppFont.unbounded(17, .medium))
                                    .foregroundColor(queue == q ? Color(hex: 0x111111) : Theme.ink)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(queue == q ? Theme.y : Theme.card,
                                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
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
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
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
