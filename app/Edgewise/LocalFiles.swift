import Foundation

/// Where the app keeps what it knows about the user: remembered facts, earlier replies, saved
/// phrases and typed sentences.
enum LocalFiles {
  /// Application Support, created if needed and left out of iCloud and computer backups.
  /// The files are written with complete protection; "kept on this device" also means a
  /// backup does not copy them off it. The mark is on the folder because every save replaces
  /// its file, and a mark on the file would go with the old one.
  static let directory: URL = {
    var url = FileManager.default.urls(for: .applicationSupportDirectory,
                                       in: .userDomainMask)[0]
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? url.setResourceValues(values)
    return url
  }()
}
