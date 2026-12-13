import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var m: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var newQueue = "3.1"

    private let presets = ["Дім", "Квартира", "Батьки", "Робота", "Дача"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach($m.profiles) { $p in
                        HStack {
                            TextField("Назва", text: $p.name)
                            Picker("Черга", selection: $p.queue) {
                                ForEach(QUEUES, id: \.self) { Text($0).tag($0) }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                        }
                    }
                    .onDelete { m.profiles.remove(atOffsets: $0) }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            TextField("Нова назва", text: $newName)
                            Picker("Черга", selection: $newQueue) {
                                ForEach(QUEUES, id: \.self) { Text($0).tag($0) }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(presets, id: \.self) { n in
                                    Button(n) { newName = n }.buttonStyle(.bordered).controlSize(.small)
                                }
                            }
                        }
                        Button {
                            let name = newName.trimmingCharacters(in: .whitespaces)
                            let p = Profile(name: name, queue: newQueue)
                            m.profiles.append(p)
                            m.activeID = p.id
                            newName = ""
                        } label: {
                            Label("Додати графік", systemImage: "plus.circle.fill")
                        }
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Мої графіки")
                } footer: {
                    Text("Номер черги є в рахунку за світло або на сайті hoe.com.ua за вашою адресою. Щоб видалити графік, проведіть по ньому вліво.")
                }

                Section {
                    Toggle("Сповіщення", isOn: $m.notifyOn)
                    Picker("Попереджати за", selection: $m.lead) {
                        Text("15 хв").tag(15)
                        Text("30 хв").tag(30)
                        Text("1 год").tag(60)
                    }
                    .disabled(!m.notifyOn)
                } header: {
                    Text("Сповіщення")
                } footer: {
                    Text("Перед відключенням і коли мають дати світло. Плануються на телефоні за останнім графіком, тож приходять і без інтернету.")
                }

                Section {
                    SecureField("Ключ API (sv_…)", text: $m.apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                    TextField("Сервер", text: $m.base)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.footnote.monospaced())
                } header: {
                    Text("API")
                } footer: {
                    Text("Ключ — той самий, що в Cloudflare (секрет API_KEY). Зберігається в Keychain телефона.")
                }

                Section("Віджети") {
                    Text("Утримуйте палець на початковому екрані або екрані блокування → «+» або «Налаштувати» → «Світло». Чергу і назву для віджета обирають, натиснувши на нього й утримуючи → «Редагувати віджет».")
                        .font(.footnote)
                }
            }
            .navigationTitle("Налаштування")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
        }
    }
}
