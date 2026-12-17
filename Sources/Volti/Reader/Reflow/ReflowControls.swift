import Foundation

enum ReflowScale {
    static func adjust(_ zoom: Double, by steps: Int) -> Double {
        let value = (zoom * 100).rounded() + Double(steps) * 20
        return min(3, max(1, value / 100))
    }
}

// The seek thumb follows physical pages, even during multiple turns within a zone.
// At 1024 pt the four-page reference has three intervals of seven dots.
struct ReflowTrack {
    private let length: CGFloat
    private let intervals: Int
    private let subdivisions: Int
    let steps: Int

    init(width: CGFloat, count: Int) {
        length = max(1, width - 41)
        intervals = max(0, count - 1)
        let capacity = max(1, Int(length / 44))
        subdivisions = max(1, capacity / max(1, intervals))
        steps = min(capacity, intervals * subdivisions)
    }

    func isPage(_ step: Int) -> Bool { step.isMultiple(of: subdivisions) }
    func x(_ step: Int) -> CGFloat { 20.5 + length * CGFloat(step) / CGFloat(max(1, steps)) }
    func thumb(_ page: Int) -> CGFloat { 20.5 + length * CGFloat(page) / CGFloat(max(1, intervals)) }

    func page(at x: CGFloat) -> Int {
        let fraction = min(1, max(0, (x - 20.5) / length))
        return Int((fraction * CGFloat(intervals)).rounded())
    }
}

import SwiftUI
import UIKit

struct ReflowControls: View {
    @Binding var zoom: Double
    @Binding var speed: Double
    @Binding var scrolling: Bool
    let page: Int
    let count: Int
    let canEdit: Bool
    let edit: () -> Void
    let close: () -> Void
    let seek: (Int) -> Void
    @State private var showsSettings = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                button("rectangle.dashed", "Edit", action: edit)
                    .disabled(!canEdit)
                button("minus.magnifyingglass", "Zoom Out") {
                    zoom = ReflowScale.adjust(zoom, by: -1)
                }
                .disabled(zoom <= 1)
                button("plus.magnifyingglass", "Zoom In") {
                    zoom = ReflowScale.adjust(zoom, by: 1)
                }
                .disabled(zoom >= 3)
                button("slider.horizontal.3", "Reflow Settings") { showsSettings.toggle() }
                    .popover(isPresented: $showsSettings, arrowEdge: .top) { settings }
                Spacer(minLength: 0)
                button("xmark", "Close", action: close)
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)
            Spacer(minLength: 0)
            ReflowSeek(page: page, count: count, seek: seek)
                .offset(y: 1.5)
        }
    }

    private func button(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .light))
                .frame(width: 44, height: 44)
                .glassCircle()
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var settings: some View {
        VStack(spacing: 0) {
            Picker("Navigation", selection: $scrolling) {
                Text("Page").tag(false)
                Text("Scroll").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(height: 32)
            slider("Speed", value: $speed, range: 0...1, lower: "tortoise", upper: "hare")
                .disabled(!scrolling)
                .foregroundStyle(Color.primary.opacity(scrolling ? 1 : 0.5))
                .padding(.top, 19)
            slider("Zoom", value: $zoom, range: 1...3, lower: "minus.magnifyingglass", upper: "plus.magnifyingglass")
                .padding(.top, 20)
        }
        .labelsHidden()
        .tint(Theme.panel.accent)
        .padding(20)
        .padding(.bottom, 1)
        .frame(idealWidth: 600, maxWidth: 600)
        .background(ReflowPopoverInteraction(scrolling: scrolling).allowsHitTesting(false))
        .presentationCompactAdaptation(.popover)
    }

    private func slider(_ label: String, value: Binding<Double>, range: ClosedRange<Double>,
                        lower: String, upper: String) -> some View {
        // Both tracks share the same endpoints, independent of symbol widths.
        HStack(spacing: 11) {
            Image(systemName: lower).frame(width: 44).accessibilityHidden(true)
            Slider(value: value, in: range) { Text(label) }
            Image(systemName: upper).frame(width: 44).accessibilityHidden(true)
        }
        .font(.system(size: 18))
        .frame(height: 32)
    }
}

/// Scroll mode keeps the page interactive while its speed control is visible.
/// Scope passthrough to this popover's presenter, never another scene's window.
private struct ReflowPopoverInteraction: UIViewControllerRepresentable {
    let scrolling: Bool

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.scrolling = scrolling
    }

    final class Controller: UIViewController {
        var scrolling = false {
            didSet { if scrolling != oldValue { configure() } }
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            configure()
        }

        private func configure() {
            var owner = parent
            while let controller = owner {
                if let popover = controller.popoverPresentationController {
                    popover.popoverLayoutMargins.left = 8
                    popover.popoverLayoutMargins.right = 8
                    popover.passthroughViews = scrolling ? [popover.presentingViewController.view] : nil
                    return
                }
                owner = controller.parent
            }
        }
    }
}

private struct ReflowSeek: View {
    let page: Int
    let count: Int
    let seek: (Int) -> Void

    var body: some View {
        GeometryReader { proxy in
            let track = ReflowTrack(width: proxy.size.width, count: count)
            ZStack {
                ForEach(0...track.steps, id: \.self) { step in
                    Circle()
                        .fill(Color.primary.opacity(track.isPage(step) ? 1 : 0.30))
                        .frame(width: 4, height: 4)
                        .position(x: track.x(step), y: 22)
                }
                Circle()
                    .fill(Theme.chrome.seekThumb)
                    .frame(width: 27, height: 27)
                    .shadow(color: Theme.shadow.opacity(0.25), radius: 5, y: 4)
                    .position(x: track.thumb(page), y: 22)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                let target = track.page(at: event.location.x)
                if target != page { seek(target) }
            })
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityLabel("Page")
        .accessibilityValue("\(page + 1) of \(count)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: seek(min(count - 1, page + 1))
            case .decrement: seek(max(0, page - 1))
            @unknown default: break
            }
        }
    }
}
