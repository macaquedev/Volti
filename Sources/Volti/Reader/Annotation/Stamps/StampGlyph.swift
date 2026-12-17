import SwiftUI

struct StampGlyph: View {
    let stamp: Stamp
    let tint: Color?
    var fallback: Color = .primary
    var inPicker = false

    private var colour: Color { tint ?? fallback }

    var body: some View {
        switch stamp.artwork {
        case .music(let glyph):
            Canvas { context, size in
                let path = StampGeometry.path(for: glyph, centre: CGPoint(x: size.width / 2, y: size.height / 2), box: min(size.width, size.height))
                context.fill(Path(path), with: .color(colour))
            }
            .scaleEffect(inPicker ? thumbnailScale(for: glyph) : 1)
        case .symbol(let name):
            Image(systemName: name)
                .font(.system(size: inPicker ? 22.5 : 18))
                .symbolRenderingMode(inPicker ? .hierarchical : .monochrome)
                .foregroundStyle(colour)
        case .image(let url):
            if let image = UIImage(contentsOfFile: url.path) {
                let side: CGFloat = inPicker ? 38 : 34
                Image(uiImage: image)
                    .renderingMode(tint == nil ? .original : .template)
                    .resizable().scaledToFit()
                    .foregroundStyle(colour)
                    .frame(width: side, height: side)
            }
        }
    }

    // Picker thumbnails have a different optical scale from the placed artwork.
    private func thumbnailScale(for glyph: MusicGlyph) -> CGFloat {
        if glyph.font == .timeSignature { return 1.6 }
        if glyph.font == .sans, glyph.text.first?.isNumber == true { return 0.7 }
        switch stamp.id {
        case "music.half", "music.cClef": return 0.7
        case "music.fClef": return 0.62
        case "music.coda": return 0.82
        case "music.dc", "music.ds": return 1.55
        case "music.cresc": return 1.45
        case "music.dim", "music.rall": return 1.2
        case "music.segno", "music.gClef", "music.codaText": return 1.13
        default: return 1
        }
    }
}
