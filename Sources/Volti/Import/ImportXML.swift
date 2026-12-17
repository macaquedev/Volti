import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

enum ImportXML {
    /// Reject declarations and malformed input before any format-specific repair.
    static func parser(_ data: Data, delegate: any XMLParserDelegate,
                       normalize: ((String) -> String)? = nil) -> XMLParser? {
        guard !data.contains(0), data.range(of: Data("<!".utf8)) == nil,
              let text = String(data: data, encoding: .utf8) else { return nil }
        let parser = XMLParser(data: normalize.map { Data($0(text).utf8) } ?? data)
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = delegate
        return parser
    }
}
