import SwiftUI

struct RearrangementBoard: View {
    @Binding var draft: RearrangementLayout
    @Binding var pickup: RearrangementLayout.Pickup
    @Binding var preview: RearrangementLayout.Card?
    let active: Bool

    @State private var band: CGRect?
    @State private var drag: Drag?
    @State private var floating: CGPoint?

    private struct Drag {
        let start: CGPoint
        let grip: CGSize?
    }

    var body: some View {
        GeometryReader { proxy in
            let layout = RearrangementGrid(width: proxy.size.width)
            let column = GridItem(.fixed(RearrangementGrid.card.width), spacing: layout.gap)
            let columns = Array(repeating: column, count: layout.count)
            let sections = pickup.preview(in: draft)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(sections) { section in
                        if section.id != sections.first?.id { divider(section.id) }
                        LazyVGrid(columns: columns, spacing: RearrangementGrid.rowGap) {
                            ForEach(section.cards) { card in
                                Group {
                                    if card.id == pickup.ids.first {
                                        stack(card).opacity(floating == nil ? 1 : 0)
                                    } else {
                                        cell(card, first: card.id == section.cards.first?.id)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, RearrangementGrid.rowGap)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: .top)
                .allowsHitTesting(pickup.ids.isEmpty)
                .overlay {
                    selectionOverlay(sections: sections, frames: layout.frames(for: sections))
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDisabled(!pickup.ids.isEmpty || band != nil)
            .onChange(of: pickup.ids.isEmpty) { if pickup.ids.isEmpty { resetDrag() } }
            .onChange(of: active) { if !active { endPickup(cancel: true) } }
        }
    }

    @ViewBuilder
    private func selectionOverlay(sections: [RearrangementLayout.Section], frames: [UUID: CGRect]) -> some View {
        if let band {
            RoundedRectangle(cornerRadius: 8)
                .fill(.white.opacity(0.22))
                .frame(width: band.width, height: band.height)
                .position(x: band.midX, y: band.midY)
                .allowsHitTesting(false)
        }
        if let floating, let first = pickup.ids.first,
           let card = sections.lazy.compactMap({ $0.cards.first { $0.id == first } }).first {
            stack(card).position(floating).allowsHitTesting(false)
        }
        RearrangementInput(active: active, frames: frames) { event in
            switch event {
            case .preview(let id):
                preview = sections.lazy.compactMap { $0.cards.first { $0.id == id } }.first
            case .lift(let id, let point):
                guard let frame = frames[id] else { return }
                let offset = CGSize(width: frame.midX - point.x, height: frame.midY - point.y)
                drag = Drag(start: point, grip: offset)
                withAnimation(Motion.reorder) { pickup.add([id], in: draft) }
            case .add(let id):
                guard drag != nil else { return }
                withAnimation(Motion.reorder) { pickup.add([id], in: draft) }
            case .down(let point):
                var grip: CGSize?
                if let first = pickup.ids.first, let frame = frames[first] {
                    let center = floating ?? CGPoint(x: frame.midX, y: frame.midY)
                    let delta = CGSize(width: center.x - point.x, height: center.y - point.y)
                    if abs(delta.width) <= frame.width / 2, abs(delta.height) <= frame.height / 2 { grip = delta }
                }
                drag = Drag(start: point, grip: grip)
            case .move(let point): track(point, frames: frames, sections: sections, ended: false)
            case .up(let point): track(point, frames: frames, sections: sections, ended: true)
            case .release: endPickup(cancel: false)
            case .cancel: endPickup(cancel: true)
            }
        }
    }

    private func track(_ point: CGPoint, frames: [UUID: CGRect], sections: [RearrangementLayout.Section], ended: Bool) {
        guard let drag else { return }
        defer { if ended { band = nil; self.drag = nil } }
        let delta = CGSize(width: point.x - drag.start.x, height: point.y - drag.start.y)
        let moved = hypot(delta.width, delta.height) >= 3
        if let grip = drag.grip {
            guard moved else { return }
            floating = CGPoint(x: point.x + grip.width, y: point.y + grip.height)
            place(at: point, frames: frames, sections: sections)
            return
        }

        let rect = CGRect(origin: drag.start, size: delta).standardized
        guard ended else { band = moved ? rect : nil; return }
        let selected = sections.flatMap { section in
            section.cards.compactMap { card -> UUID? in
                guard let frame = frames[card.id] else { return nil }
                return (moved ? rect.intersects(frame) : frame.contains(point)) ? card.id : nil
            }
        }
        withAnimation(Motion.reorder) { pickup.add(selected, in: draft) }
    }

    private func place(at point: CGPoint, frames: [UUID: CGRect], sections: [RearrangementLayout.Section]) {
        if let target = frames.first(where: { $0.value.contains(point) })?.key {
            guard target != pickup.ids.first else { return }
            for section in sections {
                if let index = section.cards.firstIndex(where: { $0.id == target }) {
                    withAnimation(Motion.reorder) { pickup.place(in: section.id, at: index) }
                    return
                }
            }
        } else if let last = sections.last, let id = last.cards.last?.id, id != pickup.ids.first,
                  let frame = frames[id],
                  point.y > frame.maxY || (point.y >= frame.minY && point.x > frame.maxX) {
            withAnimation(Motion.reorder) { pickup.place(in: last.id, at: last.cards.count) }
        }
    }

    private func resetDrag() {
        drag = nil
        band = nil
        floating = nil
    }

    private func endPickup(cancel: Bool) {
        withAnimation(Motion.reorder) {
            resetDrag()
            if cancel { pickup = .init() }
            else { pickup.commit(to: &draft) }
        }
    }

    private func stack(_ card: RearrangementLayout.Card) -> some View {
        let size = RearrangementGrid.card
        let edge = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return numberedPage(card, lifted: true)
            .background(Theme.page.paper)
            .clipShape(edge)
            .background {
                if pickup.ids.count > 1 {
                    edge.fill(Theme.shadow.opacity(0.35)).rotationEffect(.degrees(5))
                    edge.fill(Theme.page.paper).rotationEffect(.degrees(-4))
                }
            }
            .scaleEffect(1.08)
            .overlay(alignment: .topLeading) {
                if pickup.ids.count > 1 {
                    Text("\(pickup.ids.count)").font(.system(size: 16))
                        .foregroundStyle(.white).frame(minWidth: 24, minHeight: 24)
                        .background(Theme.panel.annotationAccent, in: Circle())
                        .offset(x: -24, y: -16)
                }
            }
            .frame(width: size.width, height: size.height)
    }

    private func divider(_ sectionID: UUID) -> some View {
        HStack(spacing: 0) {
            Rectangle().fill(Theme.panel.separator).frame(height: 1)
            Button {
                withAnimation(Motion.reorder) { draft.join(sectionID) }
            } label: {
                Image(systemName: "xmark.circle")
                    .font(.system(size: 23))
                    .frame(width: 44, height: 44)
                    .foregroundStyle(Theme.panel.primaryText)
            }
            .accessibilityLabel("Join sections")
        }
        .padding(.leading, 14).padding(.trailing, 4)
        .frame(height: RearrangementGrid.dividerHeight)
    }

    private func numberedPage(_ card: RearrangementLayout.Card, lifted: Bool) -> some View {
        let size = RearrangementGrid.card
        let buttons = RearrangementGrid.toolbarHeight
        return RearrangementThumbnail(card: card, size: size, enlarged: false)
            .frame(width: size.width, height: lifted ? size.height : size.height - buttons, alignment: .top)
            .clipped()
            .overlay {
                if case .score(let score, let page) = card.source {
                    VStack(spacing: 0) {
                        if card.inserted {
                            Text(score.title).font(.system(size: 11, weight: .semibold))
                                .lineLimit(1).foregroundStyle(.black)
                                .frame(maxWidth: .infinity)
                        }
                        Spacer()
                        Text("\(page + 1)").font(.system(size: 48, weight: .regular))
                            .foregroundStyle(Theme.panel.annotationAccent.opacity(0.8))
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .padding(.horizontal, 10).padding(.bottom, lifted ? buttons + 4 : 4)
                }
            }
    }

    private func cell(_ card: RearrangementLayout.Card, first: Bool) -> some View {
        let size = RearrangementGrid.card
        return VStack(spacing: 0) {
            numberedPage(card, lifted: false)
                .contentShape(Rectangle())
                .accessibilityAction { preview = card }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(pageLabel(card))
                .accessibilityAddTraits(.isButton)
                .accessibilityAdjustableAction { direction in
                    guard let section = draft.sections.first(where: { $0.cards.contains { $0.id == card.id } }),
                          let index = section.cards.firstIndex(where: { $0.id == card.id }) else { return }
                    let next = index + (direction == .increment ? 1 : -1)
                    if section.cards.indices.contains(next) {
                        draft.move([card.id], onto: section.cards[next].id)
                    }
                }
            HStack(spacing: 0) {
                tool("xmark.circle", "Remove") { draft.remove(card.id) }
                tool("arrow.clockwise.circle", "Rotate") { draft.rotate(card.id) }
                tool("slash.circle", "Start new section", enabled: !first) { draft.split(before: card.id) }
                tool("plus.circle", "Duplicate") { draft.duplicate(card.id) }
            }
            .frame(width: size.width, height: RearrangementGrid.toolbarHeight)
            .background(Theme.page.paper.overlay(Theme.shadow.opacity(0.025)))
            .overlay(alignment: .top) { Theme.shadow.opacity(0.15).frame(height: 0.5) }
        }
        .background(Theme.page.paper)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func pageLabel(_ card: RearrangementLayout.Card) -> String {
        switch card.source {
        case .score(let score, let page): "\(score.title), page \(page + 1)"
        case .template: "Template page"
        }
    }

    private func tool(_ symbol: String, _ label: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button { withAnimation(Motion.reorder) { action() } } label: {
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Theme.panel.annotationAccent)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}
