import SwiftUI

struct StudioTheme {
    static let canvasBg = Color(red: 11/255, green: 15/255, blue: 23/255)
    static let panelBg = Color(red: 18/255, green: 24/255, blue: 36/255)
    static let elevatedBg = Color(red: 25/255, green: 34/255, blue: 51/255)
    static let borderSubtle = Color.white.opacity(0.12)
    static let accentPrimary = Color(red: 56/255, green: 189/255, blue: 248/255)
    static let accentCyan = Color(red: 103/255, green: 232/255, blue: 249/255)
    static let statusHealthy = Color(red: 34/255, green: 197/255, blue: 94/255)
    static let statusWarning = Color(red: 245/255, green: 158/255, blue: 11/255)
    static let statusCritical = Color(red: 239/255, green: 68/255, blue: 68/255)
    static let statusInfo = Color(red: 96/255, green: 165/255, blue: 250/255)
    static let textPrimary = Color(red: 248/255, green: 250/255, blue: 252/255)
    static let textSecondary = Color(red: 148/255, green: 163/255, blue: 184/255)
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
