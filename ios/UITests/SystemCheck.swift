import XCTest

final class SystemCheck: XCTestCase {
  func testExtension() throws {
    guard ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil else {
      throw XCTSkip("Simulator only")
    }
    let app = XCUIApplication()
    app.launch()
    app.buttons["切換系統鍵盤"].firstMatch.tap()
    for _ in 0..<9 {
      if app.buttons["slot0"].waitForExistence(timeout: 0.75) { break }
      let globe = app.buttons["Next keyboard"].firstMatch
      if !globe.waitForExistence(timeout: 1) { break }
      globe.tap()
    }
    func k(_ id: String) -> XCUIElement { app.buttons[id].firstMatch }
    XCTAssertTrue(k("settings").exists)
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
  }
}
