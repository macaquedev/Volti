import Foundation

/// Annotation geometry is stored in page space: the page is `width` units wide, whatever its rendered size.
enum AnnotationSpace {
    static let width: CGFloat = 1000
    /// The standard page used by the reader, text sizing and PDF export.
    static let sheet = CGSize(width: 612, height: 800)
}
