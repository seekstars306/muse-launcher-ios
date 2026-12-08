import SwiftUI
import MuseCore

/// Renders an account's avatar (uploaded PNG from `AvatarStore` or adaptive 1-2 char / Emoji tile)
/// with an optional login status dot (`hatch_sess` active).
struct AccountAvatarView: View {
    let account: Account
    let avatarStore: AvatarStore
    let palette: ThemePalette
    var size: CGFloat = 38
    var isActive: Bool = false
    var showLoginDot: Bool = true

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if account.hasImage, let uiImg = avatarStore.loadImage(for: account.id) {
                    Image(uiImage: uiImg)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        palette.tileBg
                        Text(displayGlyph)
                            .font(.system(size: glyphFontSize, weight: .semibold, design: .rounded))
                            .foregroundStyle(isActive ? palette.blue : palette.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                    }
                }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .strokeBorder(isActive ? palette.blue : palette.line, lineWidth: isActive ? 2 : 0.8)
            )

            if showLoginDot {
                Circle()
                    .fill(account.logged ? palette.green : palette.dotOff)
                    .frame(width: max(8, size * 0.24), height: max(8, size * 0.24))
                    .overlay(
                        Circle().stroke(palette.railBg, lineWidth: 1.5)
                    )
                    .offset(x: 2, y: 2)
            }
        }
    }

    private var displayGlyph: String {
        let trimmed = account.avatar.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return String(trimmed.prefix(2))
        }
        return String(account.name.prefix(1)).isEmpty ? "m" : String(account.name.prefix(1))
    }

    private var glyphFontSize: CGFloat {
        displayGlyph.count >= 2 ? size * 0.38 : size * 0.48
    }
}
