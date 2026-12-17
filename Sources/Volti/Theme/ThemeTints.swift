import Foundation

struct ThemeTintPreset: Identifiable, Equatable, Sendable {
    let name: String
    let light: String
    let dark: String
    var id: String { name }
}

/// Eight sRGB hex digits (RRGGBBAA). The setting.* namespace participates in
/// profile snapshots and reset. Only seek tint permits non-opaque colours.
enum ThemeTints {
    static let lightKey = "setting.theme.light"
    static let darkKey = "setting.theme.dark"
    static let seekKey = "setting.theme.seek"
    static let defaultLight = "009ECBFF"
    static let defaultDark = "1AB7E4FF"
    static let defaultSeek = "FFFFFFFF"

    static let presets: [ThemeTintPreset] = [
        .init(name: "Default", light: defaultLight, dark: defaultDark),
        .init(name: "Purple", light: "463879FF", dark: "ABACCAFF"),
        .init(name: "Red", light: "B72C31FF", dark: "EEB0B9FF"),
        .init(name: "Orange", light: "E36942FF", dark: "E9AA95FF"),
        .init(name: "Yellow", light: "D48207FF", dark: "EACA96FF"),
        .init(name: "Green", light: "628817FF", dark: "BDCE9EFF"),
        .init(name: "Teal", light: "106463FF", dark: "A4BEB2FF"),
        .init(name: "Blue", light: "254C76FF", dark: "A8BED2FF")
    ]

    static var light: String { read(lightKey, fallback: defaultLight) }
    static var dark: String { read(darkKey, fallback: defaultDark) }
    static var seek: String { read(seekKey, fallback: defaultSeek) }

    private static func read(_ key: String, fallback: String) -> String {
        guard let value = UserDefaults.standard.string(forKey: key), value.utf8.count == 8,
              value.allSatisfy(\.isHexDigit), key == seekKey || value.uppercased().hasSuffix("FF")
        else { return fallback }
        return value.uppercased()
    }

    static func encode(red: Double, green: Double, blue: Double, alpha: Double) -> String {
        [red, green, blue, alpha].map { component in
            let clamped = component.isFinite ? min(1, max(0, component)) : 0
            return String(format: "%02X", Int((clamped * 255).rounded()))
        }.joined()
    }
}

#if canImport(UIKit)
import SwiftUI
import UIKit

extension ThemeTints {
    static func uiColor(_ hex: String) -> UIColor {
        let value = UInt32(hex, radix: 16) ?? 0xFFFFFFFF
        func component(_ shift: Int) -> CGFloat {
            CGFloat((value >> shift) & 255) / 255
        }
        return UIColor(red: component(24), green: component(16), blue: component(8), alpha: component(0))
    }

    static func color(_ hex: String) -> Color { Color(uiColor: uiColor(hex)) }

    @MainActor
    static func hex(_ color: Color, opacity: Bool = false) -> String {
        // Color.Resolved exposes extended sRGB even for Display P3 picker selections.
        let components = color.resolve(in: EnvironmentValues())
        return encode(red: Double(components.red), green: Double(components.green),
                      blue: Double(components.blue), alpha: opacity ? Double(components.opacity) : 1)
    }
}
#endif
