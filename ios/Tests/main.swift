import Foundation

precondition(LineMove.offset("abc\nd", "ef", -1) == -4)
precondition(LineMove.offset("a", "bc\ndef", 1) == 4)
precondition(Emoji.groups.count == 8 && Emoji.groups.allSatisfy { $0.count == 32 })
let q = Quick(try String(contentsOfFile: "../engine/rime/kinfx_quick.dict.yaml", encoding: .utf8))
precondition(q.table.count == 697 && q.table.values.reduce(0) { $0 + $1.count } == 26317)
for scalar in "abcdefghijklmnopqrstuvwxyz" {
  let code = String(scalar)
  q.add(code)
  let chinese = q.table[code] ?? []
  precondition(q.visible == chinese + [code, code.uppercased()], "Single letter candidates")
  precondition(q.take(chinese.count) == code && q.idle)
}
for _ in 0..<1000 {
  q.add("v")
  q.add("d")
  precondition(q.visible.first == "好" && q.visible.count == 9)
  q.turn(1)
  precondition(q.take(0) == "嫻")
  q.add("v")
  q.add("d")
  q.turn(-1)
  q.turn(1)
  precondition(q.take(0) == "好")
  q.add("a")
  q.add("b")
  q.add("c")
  precondition(q.flush() == "abc")
}
print("697 codes / 26317 entries / 1000 cycles passed")
let assoc = try Data(contentsOf: URL(fileURLWithPath: "../engine/rime/kinfx_assoc.dict.yaml"))
q.loadAssociations(assoc)
q.associate("好")
precondition(q.pages == 6 && q.visible.first == "似")
q.turn(-1)
precondition(q.visible.count == 9)
q.add("v")
precondition(q.raw == "v" && !q.suggesting)
q.flush()
var expected = [UInt32: [String]]()
for row in String(decoding: assoc, as: UTF8.self).split(separator: "\n") {
  let p = row.split(separator: "\t")
  if p.count != 3 { continue }
  let key = p[1].utf8.reduce(UInt32(0)) { $0 * 16 + UInt32($1 - 97) }
  expected[key, default: []].append(String(p[0]))
}
for (k, list) in expected {
  q.associate(String(Unicode.Scalar(k)!))
  precondition(q.all == list)
}
precondition(expected.count == 6727 && expected.values.reduce(0) { $0 + $1.count } == 137999)
print("All 137999 association suffixes match in order")
