import CryptoKit
import Foundation

/// What the file held when last read or written, kept as lengths and digests
/// rather than copies: equality is all they are asked, and a copy of a long
/// document and its text would cost three times its size. The text's digest
/// is of its UTF-8.
nonisolated struct KnownContents: Equatable, Sendable {
  var size = 0
  var digest = TextFile.digest(of: Data())
  var textLength = 0
  var textDigest = TextFile.digest(of: Data())
  /// The file as the file system described it then, when that is known.
  var stamp: FileStamp?
}

/// Which file it is, how long, and when it was last written. While all
/// three hold, nothing has written the file, and it need not be read to know.
nonisolated struct FileStamp: Equatable, Sendable {
  var fileNumber: UInt64
  var sizeBytes: Int64
  var modifiedSeconds: Int
  var modifiedNanoseconds: Int

  init(_ information: stat) {
    fileNumber = UInt64(information.st_ino)
    sizeBytes = Int64(information.st_size)
    modifiedSeconds = information.st_mtimespec.tv_sec
    modifiedNanoseconds = information.st_mtimespec.tv_nsec
  }

  init?(of url: URL) {
    var information = stat()
    guard stat(url.path, &information) == 0 else { return nil }
    self.init(information)
  }

  /// A volume that keeps whole seconds can take two writes in one second
  /// and show one time, so only a time with a fraction proves no write.
  var provesNoWrite: Bool { modifiedNanoseconds != 0 }
}

/// Reading and writing a document's file. Saving writes UTF-8 with plain
/// line endings and no byte order mark, which reading drops; a file holding
/// anything else would be changed by a save.
nonisolated enum TextFile {
  struct Loaded {
    var text: String
    var known: KnownContents
    /// Whether a save would write back the very bytes that were read.
    var savesUnchanged: Bool
  }

  private static let byteOrderMark: [UInt8] = [0xEF, 0xBB, 0xBF]
  private static let chunkUnits = 16_384

  static func digest(of data: Data) -> Data { Data(SHA256.hash(data: data)) }

  /// Reads the file as text: carriage returns and a byte order mark are
  /// dropped, and bytes that are not UTF-8 read as replacement characters.
  static func read(_ url: URL) throws -> Loaded {
    // Taken before the bytes, so a write during the read shows as a change.
    let stamp = FileStamp(of: url)
    var contents = try Data(contentsOf: url, options: .mappedIfSafe)
    let hasCarriageReturns = contents.contains(0x0D)
    // Most files have none, so only those are copied without them.
    if hasCarriageReturns { contents = Data(contents.filter { $0 != 0x0D }) }
    let hasByteOrderMark = contents.starts(with: byteOrderMark)
    let body = hasByteOrderMark ? contents.dropFirst(byteOrderMark.count) : contents
    let strict = String(data: body, encoding: .utf8)
    let text = strict ?? String(decoding: body, as: UTF8.self)
    let isPlain = strict != nil && !hasByteOrderMark
    let digest = digest(of: contents)
    // A file that saves unchanged, as nearly every file does, shares one
    // digest for its bytes and its text.
    let known = KnownContents(
      size: contents.count, digest: digest, textLength: (text as NSString).length,
      textDigest: isPlain ? digest : digestOfText(text as NSString), stamp: stamp)
    return Loaded(text: text, known: known, savesUnchanged: isPlain && !hasCarriageReturns)
  }

  /// The text's UTF-8 a piece at a time, so a long document is never held
  /// twice over.
  static func forEachUTF8Chunk(of text: NSString, _ body: (UnsafeRawBufferPointer) throws -> Void) rethrows {
    let length = text.length
    var buffer = [UInt8](repeating: 0, count: chunkUnits * 4)
    var location = 0
    while location < length {
      var chunk = NSRange(location: location, length: min(chunkUnits, length - location))
      // A surrogate pair stays whole.
      if NSMaxRange(chunk) < length && text.character(at: NSMaxRange(chunk) - 1) & 0xFC00 == 0xD800 {
        chunk.length += 1
      }
      var used = 0
      text.getBytes(
        &buffer, maxLength: buffer.count, usedLength: &used, encoding: String.Encoding.utf8.rawValue,
        options: .allowLossy, range: chunk, remaining: nil)
      try buffer.withUnsafeBytes { try body(UnsafeRawBufferPointer(rebasing: $0[0..<used])) }
      location = NSMaxRange(chunk)
    }
  }

  static func digestOfText(_ text: NSString) -> Data {
    var hash = SHA256()
    forEachUTF8Chunk(of: text) { hash.update(bufferPointer: $0) }
    return Data(hash.finalize())
  }

  /// Whether the file still holds what was last read or written, read as
  /// `read` reads it so carriage returns compare equal. Read a piece at a
  /// time, as a copy of a long file would outlast the check.
  static func diskMatches(_ url: URL, known: KnownContents) -> Bool {
    // Auto-save asks this before every write. An untouched file answers
    // without being read.
    if let stamp = known.stamp, stamp.provesNoWrite, stamp == FileStamp(of: url) { return true }
    guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
    defer { try? handle.close() }
    var hash = SHA256()
    var size = 0
    while let piece = try? handle.read(upToCount: 1 << 16), !piece.isEmpty {
      let kept = piece.contains(0x0D) ? Data(piece.filter { $0 != 0x0D }) : piece
      size += kept.count
      if size > known.size { return false }
      hash.update(data: kept)
    }
    return size == known.size && Data(hash.finalize()) == known.digest
  }

  /// Writes the text as UTF-8 and returns what the file now holds. The text
  /// goes to a temporary file beside the target, which then takes its place,
  /// so a failed write leaves the original untouched. Without room for a
  /// temporary file, as in a folder only the file itself may be written in,
  /// the file is written in place rather than fail.
  static func write(_ text: NSString, to url: URL) throws -> KnownContents {
    let target = url.resolvingSymlinksInPath()
    let temporary = target.deletingLastPathComponent()
      .appendingPathComponent(".\(target.lastPathComponent).\(UUID().uuidString).tmp")
    var mode: mode_t = 0o644
    var information = stat()
    if stat(target.path, &information) == 0 { mode = information.st_mode & 0o777 }

    var descriptor = Darwin.open(temporary.path, O_WRONLY | O_CREAT | O_EXCL, mode)
    let inPlace = descriptor < 0
    if inPlace { descriptor = Darwin.open(target.path, O_WRONLY | O_CREAT | O_TRUNC, mode) }
    guard descriptor >= 0 else { throw CocoaError(.fileWriteNoPermission) }

    var hash = SHA256()
    var size = 0
    var written = stat()
    do {
      try forEachUTF8Chunk(of: text) { bytes in
        var written = 0
        while written < bytes.count {
          let result = Darwin.write(descriptor, bytes.baseAddress! + written, bytes.count - written)
          guard result > 0 else { throw CocoaError(.fileWriteUnknown) }
          written += result
        }
        hash.update(bufferPointer: bytes)
        size += bytes.count
      }
      guard fsync(descriptor) == 0 else { throw CocoaError(.fileWriteUnknown) }
      // Moving the file into place changes none of what the stamp holds.
      let isDescribed = fstat(descriptor, &written) == 0
      if !isDescribed { written.st_mtimespec.tv_nsec = 0 }
      close(descriptor)
      if !inPlace, rename(temporary.path, target.path) != 0 { throw CocoaError(.fileWriteUnknown) }
    } catch {
      close(descriptor)
      if !inPlace { unlink(temporary.path) }
      throw error
    }
    // The bytes are the text's UTF-8, so one digest stands for both.
    let digest = Data(hash.finalize())
    return KnownContents(
      size: size, digest: digest, textLength: text.length, textDigest: digest, stamp: FileStamp(written))
  }
}
