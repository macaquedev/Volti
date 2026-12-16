import SwiftUI

struct StampGlyph: View {
    let stamp: Stamp
    let colour: Color

    var body: some View {
        switch stamp.artwork {
        case .music(let glyph):
            Canvas { context, size in
                let path = StampGeometry.path(for: glyph, centre: CGPoint(x: size.width / 2, y: size.height / 2), box: min(size.width, size.height))
                context.fill(Path(path), with: .color(colour))
            }
        case .symbol(let name):
            Image(systemName: name).font(.system(size: 18)).foregroundStyle(colour)
        case .image(let url):
            if let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image).resizable().scaledToFit().frame(width: 30, height: 30)
            }
        }
    }
}
