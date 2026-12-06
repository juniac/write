import Foundation

/// What `Write` answers in the terminal before the app starts.
nonisolated enum CommandLineOptions {
  static let usage = """
    Usage: Write [FILE]

    Opens FILE, a Markdown file, or an empty document without one. Write
    is a graphical app and keeps running until it is quit.

    Options:
      -h, --help     Show this message and exit
      -v, --version  Show the version and exit

    """

  /// What to print for the arguments, or nil when the app should start.
  static func output(for arguments: [String], version: String) -> String? {
    guard arguments.count > 1 else { return nil }
    switch arguments[1] {
    case "-h", "--help": return usage
    case "-v", "--version": return "Write \(version)\n"
    default: return nil
    }
  }

  /// The file named on the command line. It need not exist yet: the first
  /// save creates it. Xcode and macOS pass options of their own, which all
  /// start with a hyphen.
  static func file(in arguments: [String]) -> URL? {
    guard arguments.count > 1, !arguments[1].hasPrefix("-") else { return nil }
    return URL(fileURLWithPath: arguments[1]).standardizedFileURL
  }
}
