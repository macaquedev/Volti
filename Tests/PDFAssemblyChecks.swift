import Foundation

@main
struct PDFAssemblyChecks {
    static func main() throws {
        let urls = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
        let first = try PDFFile(url: urls[0])
        let second = try PDFFile(url: urls[1])
        precondition(!first.usesXRefStreams && second.usesXRefStreams)
        precondition(second.entries.values.contains { if case .compressed = $0 { true } else { false } })
        let originals = [first.bytes, second.bytes]

        func rejects(_ operation: () throws -> Void) {
            do { try operation() } catch { return }
            preconditionFailure("Invalid assembly accepted")
        }
        var output = PDFPageAssembly()
        rejects { _ = try output.document() }
        for invalid in [-1..<1, 0..<5, 4..<5, 2..<2] {
            rejects { try output.append(file: first, pages: invalid) }
        }
        try output.append(file: first, pages: 1..<3)
        try output.document().write(to: urls[2], options: .withoutOverwriting)
        try output.append(file: second, pages: 2..<3)
        try output.append(file: first, pages: 1..<3)
        try output.document().write(to: urls[3], options: .withoutOverwriting)
        precondition(first.bytes == originals[0] && second.bytes == originals[1])
    }
}
