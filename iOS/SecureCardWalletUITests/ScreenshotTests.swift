import XCTest

/// Generates App Store screenshots into ~/SCWBuild/shots (run explicitly with -only-testing).
final class ScreenshotTests: XCTestCase {
    func testCaptureStoreScreens() throws {
        let dir = "/Users/ismailahmed/SCWBuild/shots"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let prefix = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        let screens: [(String, [String])] = [
            ("1-welcome", ["-signedOut"]),
            ("2-cards", ["-skipLock", "-tab", "0"]),
            ("3-detail", ["-skipLock", "-tab", "0", "-openFirst"]),
            ("4-loyalty", ["-skipLock", "-tab", "0", "-segment", "discount"]),
            ("5-passwords", ["-skipLock", "-tab", "1"]),
            ("6-settings", ["-skipLock", "-tab", "3"]),
            ("7-lock", ["-resetPIN"]),
        ]
        for (name, args) in screens {
            let app = XCUIApplication()
            app.launchArguments = ["-uitest"] + args
            app.launch()
            sleep(4)
            let png = XCUIScreen.main.screenshot().pngRepresentation
            FileManager.default.createFile(atPath: "\(dir)/\(prefix)-\(name).png", contents: png)
            app.terminate()
        }
    }
}
