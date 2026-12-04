import SwiftUI

struct StudioTheme {
    static let canvasBg = Color(red: 1.0, green: 1.0, blue: 1.0)
    static let panelBg = Color(red: 245/255, green: 245/255, blue: 245/255)
    static let elevatedBg = Color(red: 255/255, green: 255/255, blue: 255/255)
    static let borderSubtle = Color(red: 229/255, green: 229/255, blue: 229/255)
    static let accentPrimary = Color(red: 0/255, green: 122/255, blue: 255/255)
    static let accentCyan = Color(red: 0/255, green: 191/255, blue: 255/255)
    static let statusHealthy = Color(red: 76/255, green: 175/255, blue: 87/255)
    static let statusWarning = Color(red: 255/255, green: 152/255, blue: 0/255)
    static let statusCritical = Color(red: 244/255, green: 67/255, blue: 54/255)
    static let textPrimary = Color(red: 33/255, green: 33/255, blue: 33/255)
    static let textSecondary = Color(red: 140/255, green: 140/255, blue: 140/255)
}

extension View {
    func studioCard() -> some View {
        self
            .background(StudioTheme.elevatedBg)
            .cornerRadius(8)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(StudioTheme.borderSubtle, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.05), radius: 4, x: 0, y: 2)
    }
}
