import AVFoundation
import Foundation

final class OggOpusRecorder {
  static let millisecondsPerSecond: TimeInterval = 1000

  enum Error: Swift.Error {
    case mediaServiceWereReset
    case missingAudioComponent
    case newAudioUnit(OSStatus)
    case disableOutput(OSStatus)
    case enableInput(OSStatus)
    case setRecordingCallback(OSStatus)
    case setStreamFormat(OSStatus)
    case initializeAudioUnit(OSStatus)
    case startAudioUnit(OSStatus)
  }

  enum CancelledReason: UInt {
    case audioSessionInterrupted = 0
    case audioRouteChange = 1
    case bufferEnqueueFailed = 2
    case userInitiated = 3
    /// The encoder failed to write, or the recording was too short to form a valid stream; the file is deleted.
    case unusableRecording = 4
  }

  let path: String

  var delegate: OggOpusRecorderDelegate?

  @Synchronized(value: false)
  var isRecording: Bool

  var writer: OggOpusWriter?
  let processingQueue = DispatchQueue(label: "uz.plugin.messenger.OggOpusRecorder")
  let bufferPool = PCMBufferPool()

  var audioUnit: AudioUnit?

  var retainedSelf: Unmanaged<OggOpusRecorder>?
  var waveform = WaveformBuilder()
  var numberOfEncodedSamples: UInt = 0
  var duration: TimeInterval = 0
  var stopAfterNumberOfPackets: Int?
  var stopFallbackWorkItem: DispatchWorkItem?
  var durationTimer: DispatchSourceTimer?
  var sampleRate: Int32 = 0

  public init(path: String) {
    self.path = path
  }

  func record(for duration: TimeInterval) {
    #if os(iOS)
      if AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint {
        DispatchQueue.main.async {
          self.delegate?.oggOpusRecorderIsWaitingForActivation(self)
        }
      }
    #endif
    processingQueue.async { [weak self] in
      // A second start while recording would open another audio unit on the same file.
      guard let self = self, !self.isRecording else {
        return
      }

      #if os(iOS)
        do {
          try AudioSession.shared.activate(client: self) { session in
            // `allowBluetooth` was renamed to `allowBluetoothHFP` in the iOS 26 SDK
            // (Swift 6.2 toolchain). Keep the old spelling for older toolchains.
            #if compiler(>=6.2)
              let options: AVAudioSession.CategoryOptions = [.allowBluetoothHFP]
            #else
              let options: AVAudioSession.CategoryOptions = [.allowBluetooth]
            #endif
            try session.setCategory(.playAndRecord,
                                    mode: .default,
                                    options: options)
            try session.setAllowHapticsAndSystemSoundsDuringRecording(true)
            // Voice messages need no low latency; 20 ms buffers mean 4x fewer render callbacks, each of which
            // allocates and hands a buffer to `processingQueue`, than the 5 ms used before.
            try session.setPreferredIOBufferDuration(0.02)
          }
        } catch {
          DispatchQueue.main.async {
            self.delegate?.oggOpusRecorder(self, didFailRecordingWithError: error)
          }
          return
        }
      #endif
      do {
        self.duration = duration
        self.stopAfterNumberOfPackets = nil
        // The same recorder can record again; nothing of the previous recording may leak into this one.
        self.numberOfEncodedSamples = 0
        self.waveform = WaveformBuilder()
        try self.startRecording()
        DispatchQueue.main.async {
          self.delegate?.oggOpusRecorderDidStartRecording(self)
        }
      } catch {
        self.discardFailedStart()
        #if os(iOS)
          try? AudioSession.shared.deactivate(client: self, notifyOthersOnDeactivation: true)
        #endif
        DispatchQueue.main.async {
          self.delegate?.oggOpusRecorder(self, didFailRecordingWithError: error)
        }
      }
    }
  }

  func stop() {
    processingQueue.async { [weak self] in
      guard let self = self, self.isRecording, self.stopAfterNumberOfPackets == nil else {
        return
      }
      #if os(iOS)
        let rawDuration = AVAudioSession.sharedInstance().ioBufferDuration
      #else
        let rawDuration = 0.02
      #endif
      // Fallback when simulator/route state leaves ioBufferDuration at 0 so division never traps.
      let packetDuration = rawDuration > 0.001 ? rawDuration : 0.02
      self.stopAfterNumberOfPackets = min(max(Int(ceil(0.1 / packetDuration)), 1), 50)
      let fallback = DispatchWorkItem { [weak self] in
        self?.stopRecordingNow()
      }
      self.stopFallbackWorkItem = fallback
      self.processingQueue.asyncAfter(deadline: .now() + 0.25, execute: fallback)
    }
  }

  /// `completion` runs on main once nothing is recording any more and the audio session is released.
  func cancel(for reason: CancelledReason, userInfo: [String: Any]? = nil, completion: (() -> Void)? = nil) {
    processingQueue.async { [weak self] in
      guard let self = self, self.isRecording else {
        if let completion = completion {
          DispatchQueue.main.async(execute: completion)
        }
        return
      }
      self.performCancel(for: reason, userInfo: userInfo, completion: completion)
    }
  }

  /// The media services daemon restarted: the audio unit is gone, so the recording cannot continue.
  func mediaServicesWereReset() {
    isRecording = false
    processingQueue.async { [weak self] in
      guard let self = self else { return }
      guard self.audioUnit != nil || self.writer != nil || self.retainedSelf != nil else { return }
      self.close()
      try? FileManager.default.removeItem(atPath: self.path)
      DispatchQueue.main.async {
        self.delegate?.oggOpusRecorder(self, didFailRecordingWithError: Error.mediaServiceWereReset)
      }
    }
  }
}
