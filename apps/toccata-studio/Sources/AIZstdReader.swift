import Foundation
import libzstd

/// Harness appends independent Zstandard frames. Neither frame nor buffer
/// boundaries are JSONL boundaries. Keep the line splitter alive across both.
enum AIZstdReader {
    static func forEachChunk(in file: FileHandle, _ consume: (UnsafeRawBufferPointer) throws -> Void) throws {
        guard let stream = ZSTD_createDStream() else { throw CocoaError(.fileReadUnknown) }
        defer { ZSTD_freeDStream(stream) }
        guard ZSTD_isError(ZSTD_initDStream(stream)) == 0,
              ZSTD_isError(ZSTD_DCtx_setParameter(stream, ZSTD_d_windowLogMax, 26)) == 0 else {
            throw CocoaError(.fileReadUnknown)
        }
        var remaining = 0
        var bytes = Data(count: ZSTD_DStreamOutSize())
        try bytes.withUnsafeMutableBytes { (destination: UnsafeMutableRawBufferPointer) in
            while let chunk = try file.read(upToCount: 512 * 1024), !chunk.isEmpty {
                try chunk.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
                    var input = ZSTD_inBuffer(src: source.baseAddress, size: source.count, pos: 0)
                    var flush = false
                    repeat {
                        try Task.checkCancellation()
                        var output = ZSTD_outBuffer(dst: destination.baseAddress, size: destination.count, pos: 0)
                        let before = input.pos
                        remaining = ZSTD_decompressStream(stream, &output, &input)
                        guard ZSTD_isError(remaining) == 0,
                              input.pos > before || output.pos > 0 || input.pos == input.size else {
                            throw CocoaError(.fileReadCorruptFile)
                        }
                        if output.pos > 0 {
                            try consume(UnsafeRawBufferPointer(start: output.dst, count: output.pos))
                        }
                        flush = remaining != 0 && output.pos == output.size
                    } while input.pos < input.size || flush
                }
            }
        }
        // A partially appended frame must not replace the last valid snapshot.
        guard remaining == 0 else { throw CocoaError(.fileReadCorruptFile) }
    }
}
