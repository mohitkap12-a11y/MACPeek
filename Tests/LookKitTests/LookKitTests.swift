import XCTest
@testable import LookKit

final class LookKitTests: XCTestCase {
    func testDefaultsAndDarkSwap() {
        var look = LookSettings()
        XCTAssertEqual(look.theme, .glass)
        XCTAssertEqual(look.accent.color, "#3478f6")
        XCTAssertEqual(look.effectiveTheme(systemIsDark: true), .glass)
        look.darkTheme = .aurora
        XCTAssertEqual(look.effectiveTheme(systemIsDark: true), .aurora)
        XCTAssertEqual(look.effectiveTheme(systemIsDark: false), .glass)
        look.mode = .dark
        XCTAssertEqual(look.effectiveTheme(systemIsDark: false), .aurora)
        look.theme = .graphite
        XCTAssertTrue(look.isDark(systemIsDark: false))
    }

    func testAccentsArePerTheme() throws {
        var look = LookSettings()
        try look.setAccent("teal")
        look.theme = .bento
        XCTAssertEqual(look.accent.id, "sky")
        XCTAssertThrowsError(try look.setAccent("lagoon"))
        try look.setAccent("peach")
        look.theme = .glass
        XCTAssertEqual(look.accent.id, "teal")
        XCTAssertEqual(ThemeID.bento.accent("peach").tile, "#fde3c8")
    }

    func testDecodingIsForgiving() throws {
        let look = try JSONDecoder().decode(LookSettings.self, from: Data(#"{"theme":"neon","transparency":7,"menuBarLook":"glow"}"#.utf8))
        XCTAssertEqual(look.theme, .glass)
        XCTAssertEqual(look.transparency, 1)
        XCTAssertEqual(look.menuBarLook, .glow)
        XCTAssertEqual(try JSONDecoder().decode(LookSettings.self, from: JSONEncoder().encode(look)), look)
    }

    func testTextIsReadableOnEveryThemeGround() {
        for theme in ThemeID.allCases {
            for dark in [false, true] {
                let palette = theme.palette(dark: dark)
                // Translucent grounds: check against the solid colour they are tinted towards.
                let ground = HexColor(String(palette.ground.hex.prefix(7)))
                XCTAssertGreaterThanOrEqual(palette.text.contrast(with: ground), 7, "\(theme) dark=\(dark)")
                XCTAssertGreaterThanOrEqual(palette.secondaryText.contrast(with: ground), 4.5, "\(theme) dark=\(dark) secondary")
            }
        }
    }

    func testStatusPalettesDiffer() {
        XCTAssertNotEqual(StatusPalette.standard.good, StatusPalette.colorBlindSafe.good)
        XCTAssertEqual(HexColor("#ffffff").contrast(with: "#000000"), 21, accuracy: 0.01)
        XCTAssertEqual(HexColor("#ff000080").rgba.alpha, 128.0 / 255, accuracy: 0.001)
    }
}
