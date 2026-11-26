import AVFoundation
import SwiftUI
import VisionKit

struct PairingScreen: View {
    let connecting: Bool
    @Binding var error: String?
    let close: (() -> Void)?
    let connect: (String) -> Void

    @Environment(\.scenePhase) private var phase
    @State private var camera: CameraAccess = .checking
    @State private var manual = false
    @State private var link = ""
    @State private var lastScan: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if camera == .ready && !connecting && !manual && error == nil {
                PairScanner { code in
                    guard code != lastScan, !connecting else { return false }
                    lastScan = code
                    connect(code)
                    return true
                } onFailure: {
                    camera = .unavailable
                }
                .ignoresSafeArea()
                .accessibilityHidden(true)
            }
        }
        .overlay {
            ScanGuide()
                .stroke(.white.opacity(0.92), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .frame(width: 218, height: 218)
                .shadow(color: .black.opacity(0.68), radius: 3)
                .accessibilityLabel("QR hizalama alanı")
                .accessibilityIdentifier("qr-guide")
                .allowsHitTesting(false)
        }
        .overlay {
            if connecting || camera == .checking {
                ProgressView()
                    .tint(.white)
                    .accessibilityLabel(connecting ? "Mac’e bağlanıyor" : "Kamera hazırlanıyor")
            }
        }
        .overlay(alignment: .topTrailing) {
            if let close {
                scannerButton("Kapat", image: "xmark", action: close)
                    .accessibilityIdentifier("close-qr-scanner")
                    .disabled(connecting)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if camera != .checking {
                scannerButton("Bağlantıyı Elle Gir", image: "keyboard") { manual = true }
                    .accessibilityIdentifier("manual-qr-entry")
                    .disabled(connecting)
            }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            await checkCamera()
        }
        .sheet(isPresented: $manual) {
            NavigationStack {
                Form {
                    SecureField("Eşleştirme Bağlantısı", text: $link)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Bağlan") {
                        let code = link
                        link = ""
                        manual = false
                        connect(code)
                    }
                    .disabled(link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .navigationTitle("Eşleştirme Bağlantısı")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Kapat") { manual = false }
                    }
                }
            }
        }
        .alert("Eşleştirme Başarısız", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("Tamam", role: .cancel) { lastScan = nil }
        } message: {
            Text(error ?? "")
        }
    }

    private func scannerButton(_ title: String, image: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: image)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(.black.opacity(0.65), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .padding(14)
    }

    private func checkCamera() async {
        guard DataScannerViewController.isSupported else {
            camera = .unavailable
            return
        }
        let allowed: Bool
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: allowed = true
        case .notDetermined: allowed = await AVCaptureDevice.requestAccess(for: .video)
        default: allowed = false
        }
        guard !Task.isCancelled else { return }
        camera = allowed && DataScannerViewController.isAvailable ? .ready : .unavailable
    }

    private enum CameraAccess {
        case checking, ready, unavailable
    }
}

private struct ScanGuide: Shape {
    func path(in rect: CGRect) -> Path {
        let arm = min(rect.width, rect.height) * 0.16
        var path = Path()
        for (x, horizontal) in [(rect.minX, arm), (rect.maxX, -arm)] {
            for (y, vertical) in [(rect.minY, arm), (rect.maxY, -arm)] {
                path.move(to: CGPoint(x: x + horizontal, y: y))
                path.addLine(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x, y: y + vertical))
            }
        }
        return path
    }
}

struct PairingConfirmation: View {
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 64, weight: .medium))
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            Text("Bağlandı")
                .font(.title.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("pairing-confirmed")
            Text("Mac ile eşleşti.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { AccessibilityNotification.Announcement("Mac’e bağlandı").post() }
    }
}

private struct PairScanner: UIViewControllerRepresentable {
    let onScan: (String) -> Bool
    let onFailure: () -> Void

    func makeUIViewController(context: Context) -> CameraHost {
        let host = CameraHost()
        host.scanner.delegate = context.coordinator
        host.onFailure = onFailure
        return host
    }

    func updateUIViewController(_ host: CameraHost, context: Context) {
        context.coordinator.onScan = onScan
        host.onFailure = onFailure
    }

    func makeCoordinator() -> Coordinator { Coordinator(onScan: onScan) }

    final class CameraHost: UIViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                qualityLevel: .balanced, recognizesMultipleItems: false,
                                                isHighlightingEnabled: false)
        var onFailure: (() -> Void)?

        override func viewDidLoad() {
            super.viewDidLoad()
            addChild(scanner)
            scanner.view.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(scanner.view)
            NSLayoutConstraint.activate([
                scanner.view.topAnchor.constraint(equalTo: view.topAnchor),
                scanner.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                scanner.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                scanner.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
            ])
            scanner.didMove(toParent: self)
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            do { try scanner.startScanning() }
            catch { onFailure?() }
        }

        override func viewWillDisappear(_ animated: Bool) {
            scanner.stopScanning()
            super.viewWillDisappear(animated)
        }
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onScan: (String) -> Bool
        init(onScan: @escaping (String) -> Bool) { self.onScan = onScan }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            for case let .barcode(code) in addedItems {
                guard let raw = code.payloadStringValue, (try? PairingLink(raw)) != nil, onScan(raw) else { continue }
                dataScanner.stopScanning()
                break
            }
        }
    }
}
