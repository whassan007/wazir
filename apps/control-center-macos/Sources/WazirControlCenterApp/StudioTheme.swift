import AppKit
import SwiftUI

struct StudioTheme {
    private static func adaptive(dark: (CGFloat, CGFloat, CGFloat), light: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = isDark ? dark : light
            return NSColor(red: c.0 / 255.0, green: c.1 / 255.0, blue: c.2 / 255.0, alpha: 1.0)
        })
    }

    static let canvasBg = adaptive(dark: (8, 13, 21), light: (244, 246, 250))
    static let panelBg = adaptive(dark: (17, 24, 39), light: (255, 255, 255))
    static let elevatedBg = adaptive(dark: (23, 32, 51), light: (248, 250, 252))
    static let borderSubtle = adaptive(dark: (37, 50, 71), light: (218, 224, 234))
    static let textPrimary = adaptive(dark: (230, 237, 247), light: (15, 23, 42))
    static let textSecondary = adaptive(dark: (148, 163, 184), light: (71, 85, 105))

    static let accentPrimary = Color(red: 56 / 255, green: 189 / 255, blue: 248 / 255)
    static let accentCyan = Color(red: 34 / 255, green: 211 / 255, blue: 238 / 255)
    static let accentViolet = Color(red: 167 / 255, green: 139 / 255, blue: 250 / 255)
    static let statusHealthy = Color(red: 16 / 255, green: 185 / 255, blue: 129 / 255)
    static let statusWarning = Color(red: 245 / 255, green: 158 / 255, blue: 11 / 255)
    static let statusCritical = Color(red: 239 / 255, green: 68 / 255, blue: 68 / 255)
    static let statusInfo = Color(red: 59 / 255, green: 130 / 255, blue: 246 / 255)
    static let statusNeutral = Color(red: 100 / 255, green: 116 / 255, blue: 139 / 255)
}

extension View {
    func studioCard() -> some View {
        self
            .padding(12)
            .background(StudioTheme.elevatedBg)
            .cornerRadius(10)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(StudioTheme.borderSubtle, lineWidth: 1)
            )
    }
}
