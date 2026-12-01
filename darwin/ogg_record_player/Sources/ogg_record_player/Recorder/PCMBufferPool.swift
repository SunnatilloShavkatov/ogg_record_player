import Foundation
import os.lock

/// Reuses fixed-size raw PCM buffers between CoreAudio's real-time input callback and
/// `OggOpusRecorder.processingQueue` so steady-state recording avoids per-packet `malloc`/`free`.
final class PCMBufferPool {
  struct Buffer {
    let pointer: UnsafeMutableRawPointer
    let capacity: Int
  }

  private let lock: UnsafeMutablePointer<os_unfair_lock>
  private var available: [Buffer] = []
  private let maxCount: Int

  init(capacity: Int = 4096, initialCount: Int = 4, maxCount: Int = 16) {
    self.lock = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
    self.lock.initialize(to: os_unfair_lock())
    self.maxCount = maxCount
    available.reserveCapacity(maxCount)
    for _ in 0..<initialCount {
      if let pointer = malloc(capacity) {
        available.append(Buffer(pointer: pointer, capacity: capacity))
      }
    }
  }

  deinit {
    os_unfair_lock_lock(lock)
    let remaining = available
    available.removeAll(keepingCapacity: false)
    os_unfair_lock_unlock(lock)
    lock.deinitialize(count: 1)
    lock.deallocate()
    for buffer in remaining {
      free(buffer.pointer)
    }
  }

  func acquire(minimumCapacity: Int) -> Buffer? {
    let size = max(minimumCapacity, 1)
    var popped: Buffer?
    os_unfair_lock_lock(lock)
    if let index = available.indices.last(where: { available[$0].capacity >= size }) {
      popped = available.remove(at: index)
    }
    os_unfair_lock_unlock(lock)
    if let popped = popped {
      return popped
    }
    guard let pointer = malloc(size) else { return nil }
    return Buffer(pointer: pointer, capacity: size)
  }

  func recycle(_ buffer: Buffer) {
    var shouldFree = false
    os_unfair_lock_lock(lock)
    if available.count < maxCount {
      available.append(buffer)
    } else {
      shouldFree = true
    }
    os_unfair_lock_unlock(lock)
    if shouldFree {
      free(buffer.pointer)
    }
  }
}
