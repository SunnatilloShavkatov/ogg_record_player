import AVFoundation
import Foundation

extension OggOpusRecorder {
  func startRecording() throws {
    sampleRate = 16000
    writer = try OggOpusWriter(path: path, inputSampleRate: sampleRate)

    let retainedSelf = Unmanaged.passRetained(self)
    let callback = AURenderCallbackStruct(
      inputProc: recordingCallback(_:_:_:_:_:_:),
      inputProcRefCon: retainedSelf.toOpaque()
    )
    let unit: AudioUnit
    do {
      unit = try RemoteIOInput.makeAudioUnit(
        streamFormat: audioRecorderNativeStreamDescription(Float64(sampleRate)),
        callback: callback
      )
    } catch {
      retainedSelf.release()
      throw error
    }
    audioUnit = unit
    self.retainedSelf = retainedSelf
    self.isRecording = true

    let result = AudioOutputUnitStart(unit)
    guard result == noErr else {
      self.isRecording = false
      self.audioUnit = nil
      self.retainedSelf = nil
      AudioUnitUninitialize(unit)
      AudioComponentInstanceDispose(unit)
      retainedSelf.release()
      throw Error.startAudioUnit(result)
    }

    let timer = DispatchSource.makeTimerSource(queue: processingQueue)
    timer.schedule(deadline: .now() + duration)
    timer.setEventHandler { [weak self] in
      self?.stopRecordingNow()
    }
    timer.resume()
    self.durationTimer = timer
  }

  /// Releases what a failed `startRecording()` left behind: the encoder with its half-written file, and the
  /// reference to the audio unit that every failing path has already disposed.
  func discardFailedStart() {
    isRecording = false
    stopAfterNumberOfPackets = nil
    stopFallbackWorkItem?.cancel()
    stopFallbackWorkItem = nil
    durationTimer?.cancel()
    durationTimer = nil
    writer?.close()
    writer = nil
    audioUnit = nil
    try? FileManager.default.removeItem(atPath: path)
  }

  func performCancel(for reason: CancelledReason, userInfo: [String: Any]? = nil, completion: (() -> Void)? = nil) {
    self.close()
    // Before the session is released: the next recorder may use the same path.
    try? FileManager.default.removeItem(atPath: self.path)
    #if os(iOS)
      try? AudioSession.shared.deactivate(client: self, notifyOthersOnDeactivation: true)
    #endif
    DispatchQueue.main.async {
      self.delegate?.oggOpusRecorder(self, didCancelRecordingForReason: reason, userInfo: userInfo)
      completion?()
    }
  }

  func stopRecordingNow() {
    guard self.isRecording else { return }
    let finalized = self.close()
    guard finalized else {
      try? FileManager.default.removeItem(atPath: self.path)
      DispatchQueue.main.async {
        self.delegate?.oggOpusRecorder(self, didCancelRecordingForReason: .unusableRecording, userInfo: nil)
      }
      #if os(iOS)
        try? AudioSession.shared.deactivate(client: self, notifyOthersOnDeactivation: true)
      #endif
      return
    }
    let waveform = self.waveform.makeWaveform()
    let duration = self.numberOfEncodedSamples * UInt(Self.millisecondsPerSecond) / UInt(self.sampleRate)
    let metadata = AudioMetadata(duration: duration, waveform: waveform)
    DispatchQueue.main.async {
      self.delegate?.oggOpusRecorder(self, didFinishRecordingWithMetadata: metadata)
    }
    #if os(iOS)
      try? AudioSession.shared.deactivate(client: self, notifyOthersOnDeactivation: true)
    #endif
  }

  /// Stops the audio unit before releasing its context and closes the writer. Returns whether the file is valid.
  @discardableResult
  func close() -> Bool {
    self.isRecording = false
    self.stopAfterNumberOfPackets = nil
    self.stopFallbackWorkItem?.cancel()
    self.stopFallbackWorkItem = nil
    self.durationTimer?.cancel()
    self.durationTimer = nil
    if let audioUnit = self.audioUnit {
      AudioOutputUnitStop(audioUnit)
      AudioUnitUninitialize(audioUnit)
      AudioComponentInstanceDispose(audioUnit)
      self.audioUnit = nil
    }
    self.retainedSelf?.release()
    self.retainedSelf = nil
    let finalized = self.writer?.close() ?? false
    self.writer = nil
    return finalized
  }

  fileprivate func process(size: Int, render: (inout AudioBufferList) -> OSStatus) -> OSStatus {
    guard size > 0 else {
      return kAudio_ParamError
    }
    guard let pooled = bufferPool.acquire(minimumCapacity: size) else {
      return kAudio_MemFullError
    }
    let buffer = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(size), mData: pooled.pointer)
    var bufferList = AudioBufferList(mNumberBuffers: 1, mBuffers: buffer)
    let result = render(&bufferList)
    let actualByteCount = min(size, Int(bufferList.mBuffers.mDataByteSize))
    guard result == noErr, actualByteCount > 0 else {
      bufferPool.recycle(pooled)
      return result
    }
    let pool = bufferPool
    processingQueue.async { [weak self] in
      defer { pool.recycle(pooled) }
      guard let self = self, self.isRecording else { return }
      if let number = self.stopAfterNumberOfPackets {
        if number > 0 {
          self.stopAfterNumberOfPackets = number - 1
        } else {
          self.stopRecordingNow()
          return
        }
      }
      self.numberOfEncodedSamples += UInt(actualByteCount / 2)
      self.writer?.write(bytes: pooled.pointer, count: actualByteCount)
      if self.writer?.writeFailed == true {
        self.performCancel(for: .unusableRecording)
        return
      }
      self.waveform.append(bytes: pooled.pointer, count: actualByteCount)
    }
    return result
  }
}

private func recordingCallback(
  _ inRefCon: UnsafeMutableRawPointer,
  _ ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
  _ inTimeStamp: UnsafePointer<AudioTimeStamp>,
  _ inBusNumber: UInt32,
  _ inNumberFrames: UInt32,
  _ ioData: UnsafeMutablePointer<AudioBufferList>?
) -> OSStatus {
  let recorder = Unmanaged<OggOpusRecorder>.fromOpaque(inRefCon).takeUnretainedValue()
  guard let audioUnit = recorder.audioUnit else {
    return noErr
  }
  return recorder.process(size: Int(inNumberFrames) * 2) { bufferList -> OSStatus in
    AudioUnitRender(audioUnit,
                    ioActionFlags,
                    inTimeStamp,
                    RemoteIOBus.input,
                    inNumberFrames,
                    &bufferList)
  }
}
