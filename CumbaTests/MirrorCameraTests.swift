import AVFoundation
import Testing

@testable import Cumba

struct MirrorCameraTests {
  // The view must reuse this one layer. A layer made per view joined the session on the main
  // thread while it was starting on the camera queue, and the app crashed.
  @Test func previewLayerIsMadeOnceAndAttached() {
    let camera = CameraSession()
    #expect(camera.previewLayer.session === camera.session)
    #expect(!camera.session.isRunning)
  }
}
