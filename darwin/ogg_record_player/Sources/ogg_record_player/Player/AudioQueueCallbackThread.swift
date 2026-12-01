import Foundation

/// One long-lived thread whose run loop receives the buffer callbacks of every player's AudioQueue.
final class AudioQueueCallbackThread: Thread {
  static let shared: AudioQueueCallbackThread = {
    let thread = AudioQueueCallbackThread()
    thread.name = "uz.plugin.ogg_record_player.audioqueue"
    thread.qualityOfService = .userInitiated
    thread.start()
    thread.ready.wait()
    return thread
  }()

  private let ready = DispatchSemaphore(value: 0)
  // Written once on this thread before `ready` is signalled.
  private(set) var runLoop: CFRunLoop!

  override func main() {
    runLoop = CFRunLoopGetCurrent()
    // A run loop without a source returns at once; the port keeps this one running.
    RunLoop.current.add(NSMachPort(), forMode: .common)
    ready.signal()
    while true {
      CFRunLoopRun()
    }
  }
}
