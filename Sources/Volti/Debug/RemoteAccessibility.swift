#if VOLTI_REMOTE
import UIKit

struct AccessibilityNode {
    let object: NSObject
    let label: String
    let identifier: String
    let value: String
    let traits: UIAccessibilityTraits
    let frame: CGRect
    let depth: Int

    var isInteractive: Bool {
        object is UIControl || traits.contains(.button) || traits.contains(.link) || traits.contains(.adjustable)
    }

    @MainActor var json: [String: Any] {
        var entry: [String: Any] = ["frame": frame.jsonValue, "traits": traits.names]
        if !label.isEmpty { entry["label"] = label }
        if !identifier.isEmpty { entry["identifier"] = identifier }
        if !value.isEmpty { entry["value"] = value }
        if let actions = object.accessibilityCustomActions, !actions.isEmpty {
            entry["actions"] = actions.map(\.name)
        }
        if object is UIControl { entry["control"] = true }
        entry["type"] = String(describing: type(of: object))
        return entry
    }
}

/// Flattens the visible UIKit and SwiftUI accessibility hierarchy in window coordinates.
@MainActor
enum RemoteAccessibility {
    private static let maximumDepth = 40

    static func nodes(in window: UIWindow) -> [AccessibilityNode] {
        var found: [AccessibilityNode] = []
        walk(window, window: window, depth: 0, into: &found)
        return found
    }

    static func nodes(in window: UIWindow, label: String?, identifier: String?) -> [AccessibilityNode] {
        nodes(in: window).filter { node in
            (label.map { node.label == $0 } ?? true) && (identifier.map { node.identifier == $0 } ?? true)
        }
    }

    /// Smallest interactive node containing the point, falling back to any labelled node.
    static func node(at point: CGPoint, in window: UIWindow) -> AccessibilityNode? {
        let containing = nodes(in: window).filter { $0.frame.contains(point) }
        let area: (AccessibilityNode) -> CGFloat = { $0.frame.width * $0.frame.height }
        return containing.filter(\.isInteractive).min { area($0) < area($1) }
    }

    private static func walk(_ object: NSObject, window: UIWindow, depth: Int, into found: inout [AccessibilityNode]) {
        guard depth < maximumDepth else { return }
        let view = object as? UIView
        if let view, view.isHidden || view.alpha < 0.01 { return }
        if object.isAccessibilityElement {
            found.append(makeNode(object, window: window, depth: depth))
            return
        }
        let children = accessibilityChildren(of: object)
        if !children.isEmpty {
            for child in children { walk(child, window: window, depth: depth + 1, into: &found) }
        } else if let view {
            for subview in view.subviews { walk(subview, window: window, depth: depth + 1, into: &found) }
        }
    }

    private static func accessibilityChildren(of object: NSObject) -> [NSObject] {
        if let elements = object.accessibilityElements, !elements.isEmpty {
            return elements.compactMap { $0 as? NSObject }
        }
        let count = object.accessibilityElementCount()
        guard count != NSNotFound, count > 0 else { return [] }
        return (0..<count).compactMap { object.accessibilityElement(at: $0) as? NSObject }
    }

    private static func identifier(of object: NSObject) -> String {
        let selector = NSSelectorFromString("accessibilityIdentifier")
        guard object.responds(to: selector) else { return "" }
        return object.value(forKey: "accessibilityIdentifier") as? String ?? ""
    }

    private static func makeNode(_ object: NSObject, window: UIWindow, depth: Int) -> AccessibilityNode {
        let frame = (object as? UIView).map { $0.convert($0.bounds, to: window) }
            ?? window.convert(object.accessibilityFrame, from: nil)
        return AccessibilityNode(
            object: object,
            label: object.accessibilityLabel ?? "",
            identifier: identifier(of: object),
            value: object.accessibilityValue ?? "",
            traits: object.accessibilityTraits,
            frame: frame,
            depth: depth)
    }
}

extension CGRect {
    var jsonValue: [String: Double] {
        let rounded = { (value: CGFloat) in (Double(value) * 10).rounded() / 10 }
        return ["x": rounded(minX), "y": rounded(minY), "w": rounded(width), "h": rounded(height)]
    }
}

extension UIAccessibilityTraits {
    private static let named: [(String, UIAccessibilityTraits)] = [
        ("button", .button), ("link", .link), ("header", .header), ("image", .image),
        ("selected", .selected), ("staticText", .staticText), ("searchField", .searchField),
        ("adjustable", .adjustable), ("notEnabled", .notEnabled), ("tabBar", .tabBar),
        ("updatesFrequently", .updatesFrequently), ("keyboardKey", .keyboardKey),
    ]

    var names: [String] { Self.named.filter { contains($0.1) }.map(\.0) }
}
#endif
