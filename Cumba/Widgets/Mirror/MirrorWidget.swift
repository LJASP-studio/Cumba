import AVFoundation
import Observation
import SwiftUI

/// Front camera as a mirror. The camera starts only when you click the widget and stops when
/// the panel closes or the tab changes; access is requested from Settings, never from the
/// panel.
@MainActor
@Observable
final class MirrorWidget: NotchWidget {
  static let kind = "mirror"
  static var title: String { String(localized: "Mirror", comment: "Widget name") }
  static let symbol = "web.camera"
  static let size = WidgetSize.compact
  static var summary: String {
    String(localized: "Your camera as a quick mirror", comment: "Widget description")
  }

  private(set) var authorization = AVCaptureDevice.authorizationStatus(for: .video)
  private(set) var isOn = false
  @ObservationIgnored let camera = CameraSession()
  @ObservationIgnored private let openSettings: @MainActor (SettingsPage) -> Void

  required init(context: WidgetContext) {
    openSettings = context.openSettings
  }

  func makeView() -> AnyView {
    AnyView(MirrorView(widget: self))
  }

  func makeSettingsView() -> AnyView? {
    AnyView(MirrorSettingsView(widget: self))
  }

  func activate() {
    authorization = AVCaptureDevice.authorizationStatus(for: .video)
  }

  func deactivate() {
    turnOff()
  }

  func shutdown() {
    turnOff()
  }

  func turnOn() {
    guard authorization == .authorized else { return }
    camera.start()
    isOn = true
  }

  func turnOff() {
    camera.stop()
    isOn = false
  }

  func requestAccess() async {
    _ = await AVCaptureDevice.requestAccess(for: .video)
    authorization = AVCaptureDevice.authorizationStatus(for: .video)
  }

  func showSettings() {
    openSettings(.permissions)
  }
}

/// Owns the capture session. Every call to it runs on one private serial queue, because
/// starting and stopping a session blocks.
///
/// The preview layer is made once, here, and stays attached to the session. Attaching a new
/// preview layer each time the view appeared changed the session on the main thread while
/// `startRunning()` was walking its outputs on the camera queue, and AVFoundation threw.
final class CameraSession: @unchecked Sendable {
  let session = AVCaptureSession()
  let previewLayer: AVCaptureVideoPreviewLayer
  private let queue = DispatchQueue(label: "io.github.muazfurkan.ljaspnotch.camera")
  private var isConfigured = false

  init() {
    previewLayer = AVCaptureVideoPreviewLayer(session: session)
    previewLayer.videoGravity = .resizeAspectFill
  }

  func start() {
    queue.async { [self] in
      if !isConfigured {
        configure()
      }
      if isConfigured && !session.isRunning {
        session.startRunning()
      }
    }
  }

  func stop() {
    queue.async { [self] in
      if session.isRunning {
        session.stopRunning()
      }
    }
  }

  private func configure() {
    let discovery = AVCaptureDevice.DiscoverySession(
      deviceTypes: [.builtInWideAngleCamera, .external], mediaType: .video, position: .unspecified)
    guard let device = discovery.devices.first,
      let input = try? AVCaptureDeviceInput(device: device)
    else {
      Log.widgets.error("No camera available for the mirror")
      return
    }
    session.beginConfiguration()
    session.sessionPreset = .medium
    if session.canAddInput(input) {
      session.addInput(input)
      isConfigured = true
    }
    session.commitConfiguration()
  }
}

private struct MirrorView: View {
  let widget: MirrorWidget

  var body: some View {
    switch widget.authorization {
    case .authorized where widget.isOn:
      CameraPreview(previewLayer: widget.camera.previewLayer)
        // A mirror shows you flipped, like a real one.
        .scaleEffect(x: -1, y: 1)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { widget.turnOff() }
        .help(Text("Click to turn the camera off"))
        .accessibilityLabel(Text("Camera mirror"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { widget.turnOff() }
    case .authorized:
      Button {
        widget.turnOn()
      } label: {
        WidgetCard {
          VStack(spacing: 6) {
            Image(systemName: "web.camera")
              .panelFont(.title2)
              .accessibilityHidden(true)
            Text("Click to Show the Camera")
              .panelFont(.caption)
              .multilineTextAlignment(.center)
          }
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    default:
      WidgetCard {
        VStack(alignment: .leading, spacing: 6) {
          WidgetHeader("Mirror", symbol: "web.camera", color: .gray)
          Button("Allow in Settings") { widget.showSettings() }
            .controlSize(.small)
        }
      }
    }
  }
}

/// Shows the session's one preview layer. The view only hosts it and never touches the session.
private struct CameraPreview: NSViewRepresentable {
  let previewLayer: AVCaptureVideoPreviewLayer

  func makeNSView(context: Context) -> PreviewHostView {
    PreviewHostView(previewLayer: previewLayer)
  }

  func updateNSView(_ nsView: PreviewHostView, context: Context) {}

  static func dismantleNSView(_ nsView: PreviewHostView, coordinator: ()) {
    nsView.detach()
  }
}

private final class PreviewHostView: NSView {
  private let previewLayer: AVCaptureVideoPreviewLayer

  init(previewLayer: AVCaptureVideoPreviewLayer) {
    self.previewLayer = previewLayer
    super.init(frame: .zero)
    wantsLayer = true
    // A layer has one parent, so this also takes it from a view that is going away.
    layer?.addSublayer(previewLayer)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  override func layout() {
    super.layout()
    if previewLayer.superlayer === layer {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      previewLayer.frame = bounds
      CATransaction.commit()
    }
  }

  /// Lets go of the layer unless a newer view has taken it already.
  func detach() {
    if previewLayer.superlayer === layer {
      previewLayer.removeFromSuperlayer()
    }
  }
}

private struct MirrorSettingsView: View {
  let widget: MirrorWidget

  var body: some View {
    switch widget.authorization {
    case .authorized:
      Label("Camera access granted", systemImage: "checkmark.circle.fill")
        .foregroundStyle(.green)
    case .notDetermined:
      Button("Allow Camera Access") {
        Task { await widget.requestAccess() }
      }
    default:
      VStack(alignment: .leading, spacing: 6) {
        Text("Camera access was denied. You can allow it in System Settings.")
          .foregroundStyle(.secondary)
        Button("Open Privacy Settings") {
          if let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")
          {
            NSWorkspace.shared.open(url)
          }
        }
      }
    }
  }
}
