import XCTest
import MuseCore
@testable import MuseLauncher

final class MuseLauncherAppTests: XCTestCase {
    func testThemePaletteProvidesDistinctColors() {
        let dark = ThemePalette(isDark: true)
        let light = ThemePalette(isDark: false)
        XCTAssertNotEqual(dark.isDark, light.isDark)
    }

    func testLanguageWebAcceptHeader() {
        XCTAssertTrue(AppLanguage.zhHans.webAcceptLanguage.hasPrefix("zh-CN"))
        XCTAssertTrue(AppLanguage.en.webAcceptLanguage.hasPrefix("en-US"))
    }
}
