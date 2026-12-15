import XCTest

final class Typing: XCTestCase {
  func testOptions() {
    let app = XCUIApplication()
    app.launch()
    let field = app.textViews.firstMatch
    func k(_ s: String) -> XCUIElement { app.buttons[s].firstMatch }
    XCTAssertTrue(k("settings").waitForExistence(timeout: 4))
    let baseline = k("q").frame
    let spacing = k("a").frame.minY - baseline.minY
    XCTAssertFalse(k("1").exists)
    k("settings").tap()
    app.switches["digits"].firstMatch.tap()
    k("done").tap()
    XCTAssertTrue(k("1").waitForExistence(timeout: 2))
    XCTAssertEqual(k("q").frame.size, baseline.size)
    XCTAssertEqual(k("a").frame.minY - k("q").frame.minY, spacing, accuracy: 0.5)
    XCTAssertEqual(k("q").frame.minY, baseline.minY, accuracy: 1)
    k("1").tap()
    k("0").tap()
    XCTAssertEqual(field.value as? String, "10")
    k("settings").tap()
    app.switches["digits"].firstMatch.tap()
    k("done").tap()
    XCTAssertFalse(k("1").exists)
    let sample = String(repeating: "a", count: 110)
    field.typeText(sample)
    let del = k("del")
    let start = del.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    let before = (field.value as! String).count
    start.press(
      forDuration: 0.45, thenDragTo: start.withOffset(CGVector(dx: -130, dy: 0)),
      withVelocity: .fast, thenHoldForDuration: 0.55)
    let after = (field.value as! String).count
    XCTAssertGreaterThan(before - after, 15)
    Thread.sleep(forTimeInterval: 0.25)
    XCTAssertEqual((field.value as! String).count, after)
  }
  func testAssociations() {
    let app = XCUIApplication()
    app.launch()
    func k(_ id: String) -> XCUIElement { app.buttons[id].firstMatch }
    XCTAssertTrue(k("dismiss").waitForExistence(timeout: 4))
    k("settings").tap()
    k("theme2").tap()
    k("done").tap()
    k("settings").tap()
    XCTAssertTrue(k("theme2").isSelected)
    k("theme0").tap()
    k("done").tap()
    k("v").tap()
    XCTAssertFalse(k("dismiss").exists)
    XCTAssertFalse(k("settings").exists)
    k("d").tap()
    k("slot0").coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(
      CGVector(dx: -1, dy: 0)
    ).tap()
    XCTAssertTrue(k("slot0").label == "似")
    XCTAssertFalse(k("settings").exists)
    XCTAssertFalse(k("dismiss").exists)
    k("slot4").swipeLeft()
    XCTAssertEqual(app.textViews.firstMatch.value as? String, "好")
    k("slot0").tap()
    XCTAssertEqual(app.textViews.firstMatch.value as? String, "好睇")
    XCTAssertTrue(k("dismiss").exists)
    k("dismiss").tap()
    XCTAssertFalse(k("v").waitForExistence(timeout: 0.6))
  }
  func testThemes() {
    let app = XCUIApplication()
    app.launch()
    func key(_ id: String) -> XCUIElement { app.buttons[id].firstMatch }
    func save(_ name: String) {
      let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
      a.name = name
      a.lifetime = .keepAlways
      add(a)
    }
    key("settings").tap()
    guard key("theme5").exists else {
      XCTFail("Missing dark preset")
      return
    }
    let ids = [0, 4, 5, 1, 2, 3]
    let frames = ids.map { key("theme\($0)").frame }
    for i in 0..<6 {
      XCTAssertEqual(frames[i].width, frames[0].width, accuracy: 1)
      XCTAssertEqual(frames[i].minX, frames[i % 3].minX, accuracy: 1)
      XCTAssertEqual(frames[i].minY, frames[(i / 3) * 3].minY, accuracy: 1)
    }
    for i in [4, 5, 0] {
      key("theme\(i)").tap()
      XCTAssertTrue(key("theme\(i)").isSelected)
      if i == 4 { save("AlignedSettings") }
      key("done").tap()
      XCTAssertTrue(key("q").exists)
      if i != 0 {
        save("Preset\(i)")
        key("settings").tap()
        XCTAssertTrue(key("theme\(i)").isSelected)
      }
    }
  }
  func testGap() {
    let app = XCUIApplication()
    app.launch()
    let field = app.textViews.firstMatch
    let v = app.buttons["v"].firstMatch
    let d = app.buttons["d"].firstMatch
    XCTAssertTrue(v.waitForExistence(timeout: 5))
    v.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: 1, dy: 0))
      .tap()
    d.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1)).withOffset(CGVector(dx: 0, dy: 1))
      .tap()
    app.buttons["slot0"].firstMatch.tap()
    XCTAssertEqual(field.value as? String, "好")
  }
  func testTyping() {
    let app = XCUIApplication()
    app.launch()
    let field = app.textViews.firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    func key(_ id: String) -> XCUIElement { app.buttons.matching(identifier: id).firstMatch }
    XCTAssertTrue(key("v").waitForExistence(timeout: 4))
    key("v").tap()
    key("d").tap()
    let shot = XCTAttachment(screenshot: app.screenshot())
    shot.name = "Candidates"
    shot.lifetime = .keepAlways
    add(shot)
    key("slot0").tap()
    key("v").tap()
    key("d").tap()
    key("space").tap()
    key("slot0").tap()
    key("v").tap()
    key("d").tap()
    key("slot5").swipeLeft()
    XCTAssertTrue(key("space").label.contains("2/"))
    key("slot5").swipeRight()
    XCTAssertTrue(key("space").label.contains("1/"))
    let start = key("slot4").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    start.press(forDuration: 0.06, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -85)))
    app.buttons["妹"].firstMatch.tap()
    XCTAssertEqual(field.value as? String, "好嫻妹")
    key("del").tap()
    key("del").tap()
    key("v").tap()
    key("d").tap()
    key("enter").tap()
    XCTAssertEqual(field.value as? String, "好嫻vd")
    key("del").tap()
    key("del").tap()
    key(",").tap()
    key(".").press(forDuration: 0.55)
    key("lang").press(forDuration: 0.55)
    app.buttons.matching(NSPredicate(format: "identifier == %@", "😀")).firstMatch.tap()
    key("back").tap()
    XCTAssertEqual(field.value as? String, "好嫻,。😀")
    key("?123").press(forDuration: 0.15, thenDragTo: key("q"))
    XCTAssertEqual(field.value as? String, "好嫻,。😀1")
    key("del").tap()
    key("lang").tap()
    key("shift").doubleTap()
    key("v").tap()
    key("d").tap()
    XCTAssertEqual(field.value as? String, "好嫻,。😀VD")
  }
}
