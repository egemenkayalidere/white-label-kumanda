import SwiftUI

@main
struct WhiteLabelRemoteApp: App {
    var body: some Scene {
        WindowGroup { RemoteScreen() }
    }
}

@MainActor
@Observable
private final class RemoteState {
    var pairing = Pairing.load()
    var frame: UIImage?
    var status = "Mac ile Eşleştir"
    var keyError: String?
    var connecting = false
    var pairingError: String?
    var showPairingConfirmation = false
    private(set) var target: EmulatorTarget?
    private(set) var emulators: [EmulatorTarget] = []
    private(set) var loadingEmulators = false
    private(set) var emulatorListError: String?
    private var preferredName = UserDefaults.standard.string(forKey: "preferredAvd")
    @ObservationIgnored private var typing = RemoteInputQueue()
    @ObservationIgnored private var inputTask: Task<Void, Never>?
    var revision = UUID()
    private var connection: PinnedConnection?

    init() {
        if let pairing {
            connection = PinnedConnection(endpoint: pairing.endpoint, token: pairing.token)
            status = "Bağlanıyor"
        }
    }

    func connect(_ text: String) async {
        guard !connecting else { return }
        connecting = true
        pairingError = nil
        defer { connecting = false }
        do {
            let link = try PairingLink(text)
            status = "Mac’e Bağlanıyor"
            let temporary = PinnedConnection(endpoint: link.endpoint)
            let data = try await temporary.perform("/pair", body: ["code": link.code])
            let result = try JSONDecoder().decode([String: String].self, from: data)
            guard let token = result["token"], Endpoint.validToken(token) else { throw BridgeError.denied }
            let paired = Pairing(endpoint: link.endpoint, token: token)
            try paired.save()
            stopInput()
            if pairing?.endpoint != paired.endpoint {
                preferredName = nil
                UserDefaults.standard.removeObject(forKey: "preferredAvd")
            }
            target = nil
            emulators = []
            emulatorListError = nil
            keyError = nil
            showPairingConfirmation = true
            pairing = paired
            connection = PinnedConnection(endpoint: paired.endpoint, token: token)
            frame = nil
            status = "Bağlanıyor"
            revision = UUID()
        } catch { pairingError = message(for: error) }
    }

    func reset() {
        Pairing.remove()
        pairing = nil
        connection = nil
        preferredName = nil
        UserDefaults.standard.removeObject(forKey: "preferredAvd")
        target = nil
        emulators = []
        frame = nil
        keyError = nil
        pairingError = nil
        showPairingConfirmation = false
        stopInput()
        status = "Mac ile Eşleştir"
        revision = UUID()
    }

    func select(_ emulator: EmulatorTarget) {
        guard emulators.contains(emulator) else { return }
        preferredName = emulator.name
        UserDefaults.standard.set(emulator.name, forKey: "preferredAvd")
        guard target != emulator else { return }
        restartPreview(for: emulator)
    }

    func refreshAndReconnect() async {
        guard !loadingEmulators else { return }
        let beforeRefresh = revision
        await refreshEmulators()
        guard !Task.isCancelled, revision == beforeRefresh else { return }
        restartPreview(for: preferredTarget)
    }

    private func restartPreview(for emulator: EmulatorTarget?) {
        stopInput()
        keyError = nil
        frame = nil
        target = emulator
        status = emulator == nil ? missingTargetStatus : "Bağlanıyor"
        revision = UUID()
    }

    private var preferredTarget: EmulatorTarget? {
        guard let preferredName else { return emulators.count == 1 ? emulators.first : nil }
        let matches = emulators.filter { $0.name == preferredName }
        return matches.count == 1 ? matches.first : nil
    }

    private var missingTargetStatus: String {
        emulatorListError ?? (emulators.isEmpty ? "Açık Android Emülatörü Yok" : "Emülatör Seç")
    }

    func refreshEmulators() async {
        guard let connection, !loadingEmulators else { return }
        loadingEmulators = true
        defer { loadingEmulators = false }
        do {
            let data = try await connection.perform("/emulators")
            guard !Task.isCancelled, self.connection === connection else { return }
            emulators = try JSONDecoder().decode(EmulatorInventory.self, from: data).emulators
            emulatorListError = nil
        } catch {
            guard !Task.isCancelled, self.connection === connection else { return }
            emulators = []
            emulatorListError = message(for: error)
        }
    }

    func watch() async {
        guard let connection else { return }
        while !Task.isCancelled && self.connection === connection {
            guard let target else {
                await refreshEmulators()
                guard !Task.isCancelled, self.connection === connection, self.target == nil else { return }
                if let emulator = preferredTarget {
                    select(emulator)
                    return
                }
                status = missingTargetStatus
                try? await Task.sleep(for: .seconds(2))
                continue
            }
            do {
                let data = try await connection.perform("/frame", target: target)
                guard !Task.isCancelled, self.connection === connection, self.target == target else { return }
                guard let image = UIImage(data: data) else { throw BridgeError.unavailable }
                frame = image
                status = "Bağlı"
            } catch {
                guard !Task.isCancelled, self.connection === connection, self.target == target else { return }
                frame = nil
                stopInput()
                status = message(for: error)
                if (error as? BridgeError) == .targetUnavailable {
                    self.target = nil
                    continue
                }
                if (error as? BridgeError) == .denied { return }
            }
            try? await Task.sleep(for: frame == nil ? .seconds(2) : .milliseconds(700))
        }
    }

    func enqueue(_ input: RemoteInput) {
        guard let connection, let target, frame != nil else { return }
        guard typing.append(input) else {
            keyError = "Girişler işleniyor. Biraz bekle."
            return
        }
        guard inputTask == nil else { return }
        inputTask = Task { await drain(connection, target: target) }
    }

    func stopInput() {
        inputTask?.cancel()
        inputTask = nil
        typing.removeAll()
    }

    private func drain(_ connection: PinnedConnection, target: EmulatorTarget) async {
        defer { if !Task.isCancelled { inputTask = nil } }
        keyError = nil
        do {
            while !typing.isEmpty && !Task.isCancelled {
                if typing.startsWithText { try await Task.sleep(for: .milliseconds(65)) }
                guard let input = typing.next() else { return }
                switch input {
                case .text(let value): _ = try await connection.perform("/text", body: ["text": value], target: target)
                case .key(let code): _ = try await connection.perform("/key", body: ["key": code], target: target)
                }
                try await Task.sleep(for: .milliseconds(125))
            }
        } catch {
            guard !Task.isCancelled, self.connection === connection else { return }
            typing.removeAll()
            keyError = (error as? BridgeError)?.errorDescription ?? "Komut doğrulanamadı."
        }
    }

    private func message(for error: Error) -> String {
        if let bridge = error as? BridgeError { return bridge.localizedDescription }
        let code = (error as? URLError)?.code
        if code == .serverCertificateUntrusted || code == .cancelled {
            return "Mac’in Kimliği Doğrulanamadı"
        }
        return "Mac’e Erişilemiyor. Yerel Ağı Kontrol Et."
    }
}

private struct RemoteScreen: View {
    @Environment(\.scenePhase) private var phase
    @State private var state = RemoteState()
    @State private var showEmulators = false
    @State private var showQR = false
    @State private var landscapeFeedback = RemoteKeyFeedback()
    private var scanning: Bool {
        !state.showPairingConfirmation && (showQR || state.pairing == nil)
    }
    var body: some View {
        GeometryReader { geometry in
            if state.showPairingConfirmation {
                PairingConfirmation()
            } else if scanning {
                PairingScreen(connecting: state.connecting, error: $state.pairingError,
                              close: state.pairing == nil ? nil : { showQR = false }) { code in
                    Task { await state.connect(code) }
                }
            } else if geometry.size.width > geometry.size.height {
                landscape(height: geometry.size.height)
            } else {
                ViewThatFits(in: .vertical) {
                    portrait
                    ScrollView {
                        portrait
                    }
                }
            }
        }
        .background(RemoteTheme.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .tint(RemoteTheme.accent)
        .statusBarHidden(scanning)
        .task(id: WatchID(revision: state.revision, phase: phase, scanning: scanning)) {
            if phase == .active && !scanning { await state.watch() }
        }
        .onChange(of: state.showPairingConfirmation) { _, confirmed in
            if confirmed { showQR = false }
        }
        .onChange(of: phase) { _, next in
            if next != .active { state.stopInput() }
        }
        .sheet(isPresented: $showEmulators) {
            EmulatorPicker(emulators: state.emulators, selected: state.target, error: state.emulatorListError,
                           loading: state.loadingEmulators, refresh: state.refreshEmulators,
                           reconnect: state.refreshAndReconnect) { target in
                state.select(target)
                showEmulators = false
            }
        }
        .task(id: ConfirmationID(visible: state.showPairingConfirmation, phase: phase)) {
            guard state.showPairingConfirmation, phase == .active else { return }
            do {
                try await Task.sleep(for: .milliseconds(UIAccessibility.isVoiceOverRunning ? 2600 : 1600))
                guard !Task.isCancelled else { return }
                state.showPairingConfirmation = false
            } catch { /* Reappearing in the foreground restarts the confirmation interval. */ }
        }
    }

    private var portrait: some View {
        VStack(alignment: .leading, spacing: RemoteTheme.inset) {
            header.fixedSize(horizontal: false, vertical: true)
            previewCard.fixedSize(horizontal: false, vertical: true)
            RemoteControls(isReady: state.frame != nil, send: state.enqueue)
        }
        .padding(.horizontal, RemoteTheme.inset)
        .padding(.bottom, RemoteTheme.inset)
        .frame(maxWidth: 550)
        .frame(maxWidth: .infinity)
    }

    private var header: some View {
        HStack(spacing: RemoteTheme.gap) {
            Image(systemName: "appletvremote.gen4.fill")
                .font(.title3.weight(.semibold))
                .frame(width: RemoteTheme.minimumTouch, height: RemoteTheme.minimumTouch)
                .background(RemoteTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: RemoteTheme.keyRadius))
                .foregroundStyle(RemoteTheme.accent)
                .accessibilityHidden(true)
            Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "TV Kumandası")
                .font(.title3.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            headerActions(compact: false)
        }
    }

    private var previewCard: some View {
        VStack(spacing: 0) {
            preview
                .aspectRatio(16 / 9.0, contentMode: .fit)
                .padding(RemoteTheme.gap)
            Button {
                showEmulators = true
            } label: {
                HStack(spacing: RemoteTheme.gap) {
                    Image(systemName: "tv")
                        .font(.body.weight(.medium))
                        .frame(width: 34)
                        .foregroundStyle(RemoteTheme.accent)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(state.target?.name ?? "Emülatör Seç")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Label(state.status, systemImage: state.frame == nil ? "wifi.slash" : "wifi")
                            .font(.caption)
                            .foregroundStyle(state.frame == nil ? RemoteTheme.secondary : RemoteTheme.positive)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(RemoteTheme.secondary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, RemoteTheme.inset)
                .padding(.vertical, RemoteTheme.gap)
                .frame(minHeight: RemoteTheme.minimumTouch)
                .contentShape(Rectangle())
            }
            .buttonStyle(RemoteKeyStyle())
            .accessibilityElement(children: .combine)
            .accessibilityHint("Emülatör listesini açar.")
            .accessibilityIdentifier("emulator-selector")
            if let error = state.keyError {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(RemoteTheme.warning)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, RemoteTheme.inset)
                    .padding(.bottom, RemoteTheme.gap)
            }
        }
        .modifier(RemoteCard())
    }

    private func landscape(height: CGFloat) -> some View {
        let rowHeight = min(49, max(32, floor((height - 146) / 5)))
        return VStack(spacing: 6) {
            HStack(spacing: 8) {
                Label(state.keyError ?? state.status, systemImage: state.frame == nil ? "wifi.slash" : "wifi")
                    .font(.footnote)
                    .lineLimit(1)
                    .foregroundStyle(state.keyError == nil ? RemoteTheme.secondary : RemoteTheme.warning)
                Spacer(minLength: 6)
                emulatorSelector.font(.footnote)
                Button("Geri", systemImage: "arrow.uturn.backward") {
                    landscapeFeedback.perform { state.enqueue(.key("back")) }
                }
                    .font(.footnote.weight(.semibold))
                    .disabled(state.frame == nil)
                headerActions(compact: true)
            }
            .frame(height: 28)
            preview
                .frame(minHeight: 34, maxHeight: .infinity)
            LandscapeKeyboard(rowHeight: rowHeight, isReady: state.frame != nil,
                              feedback: landscapeFeedback, send: state.enqueue)
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 2)
    }

    private func headerActions(compact: Bool) -> some View {
        qrButton(compact: compact)
    }

    private func qrButton(compact: Bool) -> some View {
        Button {
            state.stopInput()
            state.pairingError = nil
            showQR = true
        } label: {
            shortcut("QR", icon: "qrcode.viewfinder", compact: compact)
        }
        .buttonStyle(RemoteKeyStyle())
        .accessibilityLabel("QR Tara")
        .accessibilityIdentifier("open-qr-scanner")
        .contextMenu {
            Button("Eşleştirmeyi Kaldır", systemImage: "link.badge.minus", role: .destructive) {
                state.reset()
            }
        }
    }

    private func shortcut(_ title: String, icon: String, compact: Bool) -> some View {
        VStack(spacing: 2) {
            Image(systemName: icon).font(.body.weight(.semibold))
            if !compact {
                Text(title).font(.caption2.weight(.semibold))
                    .lineLimit(1)
            }
        }
        .foregroundStyle(RemoteTheme.accent)
        .frame(minWidth: RemoteTheme.minimumTouch, minHeight: compact ? 28 : RemoteTheme.minimumTouch)
        .background(RemoteTheme.elevated, in: RoundedRectangle(cornerRadius: RemoteTheme.keyRadius))
        .contentShape(Rectangle())
    }

    private var emulatorSelector: some View {
        Button {
            showEmulators = true
        } label: {
            Label(state.target?.name ?? "Emülatör Seç", systemImage: "tv")
                .lineLimit(1)
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("emulator-selector")
    }

    private var preview: some View {
        RoundedRectangle(cornerRadius: RemoteTheme.keyRadius)
            .fill(RemoteTheme.screen)
            .overlay {
                if let frame = state.frame {
                    Image(uiImage: frame).resizable().scaledToFit().accessibilityLabel("Android TV Önizlemesi")
                } else {
                    VStack(spacing: RemoteTheme.gap) {
                        Image(systemName: "tv").font(.title2)
                        if state.target == nil {
                            Text("Görüntü İçin Emülatör Seçin").font(.footnote)
                        } else {
                            Text("Görüntü Bekleniyor").font(.footnote)
                        }
                    }
                    .foregroundStyle(RemoteTheme.secondary)
                    .accessibilityElement(children: .combine)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: RemoteTheme.keyRadius))
            .overlay { RoundedRectangle(cornerRadius: RemoteTheme.keyRadius).strokeBorder(RemoteTheme.outline) }
    }
}

private struct ConfirmationID: Equatable {
    let visible: Bool
    let phase: ScenePhase
}

private struct WatchID: Equatable {
    let revision: UUID
    let phase: ScenePhase
    let scanning: Bool
}

struct RemoteKeyStyle: ButtonStyle {
    var pressTravel: CGFloat = 0

    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        let pressed = enabled && configuration.isPressed
        configuration.label
            .opacity(enabled ? (pressed ? 0.72 : 1) : 0.4)
            .scaleEffect(pressed && !reduceMotion && pressTravel == 0 ? 0.95 : 1)
            .offset(y: pressed && !reduceMotion ? pressTravel : 0)
    }
}
