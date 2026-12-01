import AVFoundation
import Foundation

extension OggRecordPlayerApi {
  /// Recordings stop and finish on their own after 3 minutes, like Android's `MAX_RECORD_DURATION`.
  private static let maxRecordingDuration: TimeInterval = 180

  /// Returns the recorder id, or -1 when `path` is empty or the calling engine is not attached.
  @objc(createRecorderForEngine:path:)
  public static func createRecorder(engine engineId: Int64, _ path: String) -> Int {
    guard !path.isEmpty else { return -1 }
    return onMainSync {
      guard let scope = scope(forEngine: engineId) else { return -1 }
      let recorder = OggOpusRecorder(path: path)
      let id = generateId()
      recorder.delegate = RecorderEventForwarder(recorderId: id, scope: scope)
      scope.recorders[id] = recorder
      return id
    }
  }

  /// Returns `PERMISSION_DENIED` when the user refused the microphone, like Android; otherwise `nil`. iOS would
  /// record silence instead of failing. An undetermined permission still starts: iOS asks the user then.
  @objc public static func startRecord(_ recorderId: Int) -> String? {
    if microphonePermission() == permissionPermanentlyDenied { return "PERMISSION_DENIED" }
    onMain { recorder(recorderId)?.record(for: maxRecordingDuration) }
    return nil
  }

  @objc public static func stopRecord(_ recorderId: Int) {
    onMain { recorder(recorderId)?.stop() }
  }

  /// Answers once the recording released the audio session: a `play` sent right after the Dart `dispose()`
  /// would otherwise still find the recorder owning it and be refused.
  @objc public static func destroyRecorder(_ recorderId: Int, callback: @escaping () -> Void) {
    onMain {
      guard let scope = scope(owning: recorderId), let recorder = scope.recorders.removeValue(forKey: recorderId) else {
        callback()
        return
      }
      recorder.cancel(for: .userInitiated) { callback() }
    }
  }
}
