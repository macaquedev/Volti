import SwiftUI

/// Transparency behind brush previews, stamp drawings and layer thumbnails.
struct Checkerboard: View {
    let cell: CGFloat
    var tint: Color = Theme.page.transparencyChecker

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.page.paper))
            for row in 0..<Int(ceil(size.height / cell)) {
                for column in stride(from: row % 2, to: Int(ceil(size.width / cell)), by: 2) {
                    let rect = CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell)
                    context.fill(Path(rect), with: .color(tint))
                }
            }
        }
    }
}
