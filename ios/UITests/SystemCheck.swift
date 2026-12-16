import XCTest

final class SystemCheck: XCTestCase {
  func testSettingsHost() throws {
    guard ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil else {
      throw XCTSkip("Simulator only")
    }
    let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
    settings.terminate()
    settings.launch()
    defer { settings.terminate() }
    let field = settings.searchFields.firstMatch
    if !field.waitForExistence(timeout: 2) { settings.swipeDown() }
    guard field.waitForExistence(timeout: 2) else { throw XCTSkip("No settings search field") }
    field.tap()
    for _ in 0..<9 {
      if settings.buttons["settings"].waitForExistence(timeout: 0.75) { break }
      let globe = settings.buttons["Next keyboard"].firstMatch
      guard globe.exists else { break }
      globe.tap()
    }
    XCTAssertTrue(settings.buttons["settings"].exists)
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = "SettingsHost"
    shot.lifetime = .keepAlways
    add(shot)
  }
  func testExtension() throws {
    guard ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil else {
      throw XCTSkip("Simulator only")
    }
    let app = XCUIApplication()
    app.launch()
    app.buttons["切換系統鍵盤"].firstMatch.tap()
    for _ in 0..<9 {
      if app.buttons["settings"].waitForExistence(timeout: 0.75) { break }
      let globe = app.buttons["Next keyboard"].firstMatch
      if !globe.waitForExistence(timeout: 1) { break }
      globe.tap()
    }
    func k(_ id: String) -> XCUIElement { app.buttons[id].firstMatch }
    XCTAssertTrue(k("settings").exists)
    k("settings").tap()
    guard k("置左").exists else { return XCTFail("Missing placement control") }
    k("置左").tap()
    k("done").tap()
    XCTAssertLessThan(k("dismiss").frame.midX, k("settings").frame.midX)
    XCTAssertLessThan(k("settings").frame.midX, k("slot2").frame.midX)
    let left = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    left.name = "LeftTools"; left.lifetime = .keepAlways; add(left)
    k("v").tap()
    XCTAssertFalse(k("settings").exists)
    XCTAssertEqual(k("slot0").label, "女")
    k("del").tap()
    k("settings").tap()
    XCTAssertTrue(k("置左").isSelected)
    k("置右").tap()
    k("done").tap()
    XCTAssertLessThan(k("settings").frame.midX, k("dismiss").frame.midX)
    k("settings").tap()
    let previous = (0..<9).first { k("theme\($0)").isSelected } ?? 0
    for i in [6, 7, 8, 0] {
      k("theme\(i)").tap()
      k("done").tap()
      XCTAssertTrue(k("space").waitForExistence(timeout: 2))
      let preview = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
      preview.name = "Extension-\(i)"
      preview.lifetime = .keepAlways
      add(preview)
      k("settings").tap()
    }
    k("theme\(previous)").tap()
    k("done").tap()
    let original = k("q").frame
    k("settings").tap()
    app.switches["digits"].firstMatch.tap()
    k("done").tap()
    XCTAssertTrue(k("1").exists)
    XCTAssertEqual(k("q").frame, original)
    k("settings").tap()
    app.switches["digits"].firstMatch.tap()
    k("done").tap()
    XCTAssertTrue(app.buttons["slot0"].exists)
    app.buttons["v"].tap()
    app.buttons["d"].tap()
    app.buttons["slot0"].tap()
    XCTAssertEqual(app.textViews.firstMatch.value as? String, "好")
    XCTAssertEqual(k("slot0").label, "似")
    k("v").tap()
    k("slot1").tap()
    k("v").tap()
    k("slot2").tap()
    XCTAssertEqual(app.textViews.firstMatch.value as? String, "好vV")
    k("v").tap()
    k("d").tap()
    XCTAssertEqual(k("enter").label, "輸入 vd")
    let rawPreview = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    rawPreview.name = "RawReturn"
    rawPreview.lifetime = .keepAlways
    add(rawPreview)
    k("enter").tap()
    XCTAssertEqual(app.textViews.firstMatch.value as? String, "好vVvd")
    let space = k("space").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    func slide(_ x: CGFloat) {
      space.press(forDuration: 0.55, thenDragTo: space.withOffset(CGVector(dx: x, dy: 0)))
    }
    slide(-135)
    k("v").tap(); k("slot1").tap()
    XCTAssertEqual(app.textViews.firstMatch.value as? String, "v好vVvd")
    slide(135)
    k("v").tap(); k("d").tap()
    XCTAssertEqual(k("slot0").label, "好")
    slide(135)
    XCTAssertTrue(k("space").exists)
    XCTAssertEqual(k("slot0").label, "好", "Rightward overscroll at document end lost composition")
    k("slot0").tap()
    XCTAssertEqual(app.textViews.firstMatch.value as? String, "v好vVvd好")
  }
}
