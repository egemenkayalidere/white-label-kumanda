import SwiftUI

struct EmulatorPicker: View {
    let emulators: [EmulatorTarget]
    let selected: EmulatorTarget?
    let error: String?
    let loading: Bool
    let refresh: () async -> Void
    let reconnect: () async -> Void
    let select: (EmulatorTarget) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let error {
                    ContentUnavailableView("Emülatörler Alınamadı",
                                           systemImage: "wifi.exclamationmark",
                                           description: Text(error))
                } else if loading && emulators.isEmpty {
                    ProgressView("Emülatörler yükleniyor…")
                } else if emulators.isEmpty {
                    ContentUnavailableView("Açık Android Emülatörü Yok",
                                           systemImage: "tv.slash",
                                           description: Text("Mac’te bir Android emülatörü açıp listeyi yenile."))
                } else {
                    ForEach(emulators) { emulator in
                        Button { select(emulator) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(emulator.name)
                                    Text(emulator.serial).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if selected == emulator {
                                    Image(systemName: "checkmark")
                                        .accessibilityLabel("Seçili")
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("emulator-\(emulator.serial)")
                    }
                }
            }
            .navigationTitle("Emülatör Seç")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await reconnect() }
            .task { await refresh() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Kapat") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Yenile", systemImage: "arrow.clockwise") { Task { await reconnect() } }
                        .labelStyle(.iconOnly)
                        .disabled(loading)
                        .accessibilityHint("Listeyi yeniler ve seçili emülatöre yeniden bağlanmayı dener.")
                        .accessibilityIdentifier("retry-emulator-connection")
                }
            }
        }
    }
}
