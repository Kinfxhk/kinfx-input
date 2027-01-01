import Foundation

enum LineMove {
  static func offset(_ before: String, _ after: String, _ n: Int) -> Int {
    let text = before + after
    let rows = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
    let parts = before.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
    let current = parts.count - 1
    let target = current + min(rows.count - 1 - current, max(-current, n))
    // Keep the grapheme column, including across a two-unit CRLF separator.
    let end = rows[target].prefix(parts.last?.count ?? 0).endIndex
    return end.utf16Offset(in: text) - before.utf16.count
  }
}
final class Quick {
  private var source = Data()
  private var spans = [UInt32: Range<Int>]()
  private var suffixes = [String]()
  var suggesting: Bool { !suffixes.isEmpty }
  var idle: Bool { raw.isEmpty && !suggesting }
  // Index contiguous rows without retaining 138k String objects in the extension.
  func loadAssociations(_ data: Data) {
    source = data
    spans.removeAll()
    data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
      var start = 0
      var field = 0
      var key: UInt32 = 0
      for i in 0...buf.count {
        let byte: UInt8 = i == buf.count ? 10 : buf[i]
        if byte == 10 {
          if field == 2 && key > 0 {
            let lo = spans[key]?.lowerBound ?? start
            spans[key] = lo..<i
          }
          start = i + 1
          field = 0
          key = 0
        } else if byte == 9 {
          field += 1
        } else if field == 1 && byte >= 97 && byte <= 112 {
          key = (key << 4) | UInt32(byte - 97)
        }
      }
    }
  }
  func associate(_ s: String) {
    flush()
    guard let key = s.unicodeScalars.last?.value, let span = spans[key] else { return }
    suffixes = source[span].split(separator: 10).map {
      String(decoding: $0.prefix(while: { $0 != 9 }), as: UTF8.self)
    }
  }
  private(set) var table = [String: [String]]()
  private(set) var raw = ""
  private(set) var page = 0
  var all: [String] {
    if suggesting { return suffixes }
    let roots = table[raw] ?? []
    guard raw.utf8.count == 1, let byte = raw.utf8.first, (97...122).contains(byte) else {
      return roots
    }
    return roots + [raw, raw.uppercased()]
  }
  var pages: Int { (all.count + 8) / 9 }
  var visible: [String] { Array(all.dropFirst(page * 9).prefix(9)) }
  convenience init(dictionaryURL: URL?) {
    self.init(dictionaryURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "")
  }
  init(_ text: String) {
    for row in text.split(separator: "\n").drop(while: { $0 != "..." }).dropFirst() {
      let pair = row.split(separator: "\t")
      if pair.count >= 2 { table[String(pair[1]), default: []].append(String(pair[0])) }
    }
  }
  func add(_ s: String) {
    suffixes = []
    raw += s
    page = 0
  }
  func remove() {
    if !raw.isEmpty { raw.removeLast() }
    page = 0
  }
  func turn(_ n: Int) { if pages > 0 { page = (page + pages + n) % pages } }
  @discardableResult func flush() -> String {
    defer {
      suffixes = []
      raw = ""
      page = 0
    }
    return raw
  }
  func take(_ i: Int) -> String {
    guard visible.indices.contains(i) else { return "" }
    defer { flush() }
    return visible[i]
  }
}
