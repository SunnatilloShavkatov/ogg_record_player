import Foundation
import ogg_record_player_c

fileprivate let numberOfChannels: Int32 = 1;
fileprivate let outputBitRate: Int32 = 16 * 1024;

/// `ope_encoder_drain` on a very short or failed stream does not close cleanly. Drain only recordings that are
/// long enough and error-free; anything else is destroyed without draining and reported as unusable. Matches
/// `MIN_DRAIN_SAMPLES` in Android's `audio.c`.
fileprivate let minDrainSamples: Int64 = 4000

class OggOpusWriter {
    
    enum Error: Swift.Error {
        case createComments
        case createEncoder(Int32)
        case setBitrate(Int32)
    }
    
    private let comments: OpaquePointer
    private let encoder: OpaquePointer
    private var samplesWritten: Int64 = 0
    private(set) var writeFailed = false
    private var isClosed = false
    private var finalized = false
    
    init(path: String, inputSampleRate: Int32) throws {
        guard let comments = ope_comments_create() else {
            throw Error.createComments
        }
        
        var result = OPE_OK
        // Optional: the encoder is NULL when the file cannot be created, e.g. in a missing directory.
        let created = path.withCString { (cPath) -> OpaquePointer? in
            ope_encoder_create_file(cPath,
                                    comments,
                                    inputSampleRate,
                                    numberOfChannels,
                                    0,
                                    &result)
        }
        guard result == OPE_OK, let encoder = created else {
            ope_comments_destroy(comments)
            throw Error.createEncoder(result)
        }
        
        result = ope_encoder_set_bitrate(encoder, outputBitRate)
        guard result == OPE_OK else {
            ope_encoder_destroy(encoder)
            ope_comments_destroy(comments)
            throw Error.setBitrate(result)
        }
        
        self.encoder = encoder
        self.comments = comments
    }
    
    func write(pcmData: Data) {
        pcmData.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            write(bytes: base, count: pcmData.count)
        }
    }

    func write(bytes: UnsafeRawPointer, count: Int) {
        let numberOfPCMSamples = count / MemoryLayout<opus_int16>.size
        guard numberOfPCMSamples > 0 else { return }
        assert(numberOfPCMSamples < Int32.max)
        let pcm = bytes.assumingMemoryBound(to: opus_int16.self)
        let result = ope_encoder_write(encoder, pcm, Int32(numberOfPCMSamples))
        if result == OPE_OK {
            samplesWritten += Int64(numberOfPCMSamples)
        } else {
            writeFailed = true
        }
    }
    
    /// Closes the encoder and returns whether the file is a complete stream. A recording that was too short or had
    /// write errors is not drained, so its file is unusable and the caller must discard it. Safe to call more
    /// than once; later calls return the same answer without touching the encoder.
    @discardableResult
    func close() -> Bool {
        guard !isClosed else {
            return finalized
        }
        isClosed = true
        var drained = OPE_OK
        if !writeFailed && samplesWritten >= minDrainSamples {
            // The last pages are written here, so a full disk can surface only now.
            drained = ope_encoder_drain(encoder)
            finalized = drained == OPE_OK
        }
        // libopusenc 0.2.1 frees the file even when closing it fails, and destroy would free it again: leaking the
        // encoder is the safe choice.
        if drained != OPE_CLOSE_FAIL {
            ope_encoder_destroy(encoder)
        }
        ope_comments_destroy(comments)
        return finalized
    }
    
}
