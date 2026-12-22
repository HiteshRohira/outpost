import SwiftUI

struct ShakeEffect: GeometryEffect {
    var travel: CGFloat = 9
    var animatableData: CGFloat
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: travel * sin(animatableData * .pi * 6), y: 0))
    }
}

/// Fades or scales back and forth for as long as it's on screen.
/// Only this view is animated. A `withAnimation` that repeats forever would also catch whatever else
/// moves at that moment, like the toolbar buttons of a screen that's just opening.
private struct Pulsing: ViewModifier {
    var opacity: ClosedRange<Double> = 1...1
    var scale: ClosedRange<Double> = 1...1
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                $0.opacity(on ? opacity.upperBound : opacity.lowerBound)
                    .scaleEffect(on ? scale.upperBound : scale.lowerBound)
            }
            .onAppear { on = true }
    }
}

struct BoardView: View {
    @ObservedObject var model: BoardModel
    var showCoordinates = true
    @ObservedObject private var appearance = Appearance.shared

    @State private var dragFrom: Square?
    @State private var dragLocation: CGPoint?
    @State private var pressStart: Square?
    @State private var wasSelected = false

    var body: some View {
        GeometryReader { geo in
            // Coordinates get their own margin on the left and below, so they never hide behind a piece.
            let full = min(geo.size.width, geo.size.height)
            let margin: CGFloat = showCoordinates ? 14 : 0
            let size = full - margin
            let sq = size / 8
            ZStack(alignment: .topLeading) {
                squaresLayer(sq: sq)
                markersLayer(sq: sq)
                piecesLayer(sq: sq)
                starsLayer(sq: sq)
                arrowsLayer(sq: sq)
                    .allowsHitTesting(false)
                if let from = dragFrom, let loc = dragLocation, let p = model.position[from] {
                    appearance.image(p.assetName)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: sq * 1.2, height: sq * 1.2)
                        .shadow(color: .black.opacity(0.3), radius: 6, y: 4)
                        .position(x: loc.x, y: loc.y - sq * 0.35)
                        .allowsHitTesting(false)
                }
                if let promo = model.pendingPromotion {
                    promotionPicker(from: promo.from, to: promo.to, sq: sq, size: size)
                }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: Theme.boardRadius, style: .continuous))
            .contentShape(Rectangle())
            .gesture(boardGesture(sq: sq))
            .onChange(of: model.interactive) { _, on in
                if !on { dragFrom = nil; dragLocation = nil; pressStart = nil }
            }
            .modifier(ShakeEffect(animatableData: CGFloat(model.shakeCount)))
            .overlay(RoundedRectangle(cornerRadius: Theme.boardRadius, style: .continuous).strokeBorder(Color.black.opacity(0.18), lineWidth: 0.5).allowsHitTesting(false))
            .padding(.leading, margin)
            .padding(.bottom, margin)
            .overlay(alignment: .topLeading) { if showCoordinates { coordinates(sq: sq, margin: margin) } }
            .frame(width: full, height: full)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Chess board")
    }

    // MARK: Geometry

    private func origin(_ s: Square, sq: CGFloat) -> CGPoint {
        let col = model.orientation == .white ? s.file : 7 - s.file
        let row = model.orientation == .white ? 7 - s.rank : s.rank
        return CGPoint(x: CGFloat(col) * sq, y: CGFloat(row) * sq)
    }

    private func center(_ s: Square, sq: CGFloat) -> CGPoint {
        let o = origin(s, sq: sq)
        return CGPoint(x: o.x + sq / 2, y: o.y + sq / 2)
    }

    private func square(at p: CGPoint, sq: CGFloat) -> Square? {
        let col = Int(floor(p.x / sq)), row = Int(floor(p.y / sq))
        guard (0..<8).contains(col), (0..<8).contains(row) else { return nil }
        let file = model.orientation == .white ? col : 7 - col
        let rank = model.orientation == .white ? 7 - row : row
        return Square(file: file, rank: rank)
    }

    // MARK: Layers

    private func squaresLayer(sq: CGFloat) -> some View {
        let last = model.lastMove
        let selected = model.selected
        let highlights = model.highlights
        let orientation = model.orientation
        let checkSq: Square? = model.showCheck && model.position.isInCheck ? model.position.kingSquare(model.position.turn) : nil
        let theme = appearance.board
        let light = theme.lightColor, dark = theme.darkColor
        let lastLight = theme.lastMoveColor(light: true), lastDark = theme.lastMoveColor(light: false)
        return Canvas { ctx, _ in
            for s in Square.all {
                let col = orientation == .white ? s.file : 7 - s.file
                let row = orientation == .white ? 7 - s.rank : s.rank
                let rect = CGRect(x: CGFloat(col) * sq, y: CGFloat(row) * sq, width: sq + 0.5, height: sq + 0.5)
                ctx.fill(Path(rect), with: .color(s.isLight ? light : dark))
                if let last, s == last.from || s == last.to {
                    ctx.fill(Path(rect), with: .color(s.isLight ? lastLight : lastDark))
                }
                if s == selected {
                    ctx.fill(Path(rect), with: .color(Theme.selected))
                }
                if let c = highlights[s] {
                    ctx.fill(Path(rect), with: .color(c))
                }
                if s == checkSq {
                    let g = Gradient(colors: [Color.red.opacity(0.9), Color.red.opacity(0.35), .clear])
                    ctx.fill(Path(rect), with: .radialGradient(g, center: CGPoint(x: rect.midX, y: rect.midY), startRadius: 0, endRadius: sq * 0.62))
                }
            }
        }
    }

    private func coordinates(sq: CGFloat, margin: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<8, id: \.self) { i in
                Text(Square(file: model.orientation == .white ? i : 7 - i, rank: 0)!.fileName)
                    .position(x: margin + (CGFloat(i) + 0.5) * sq, y: 8 * sq + margin * 0.55)
                Text("\(model.orientation == .white ? 8 - i : i + 1)")
                    .position(x: margin * 0.4, y: (CGFloat(i) + 0.5) * sq)
            }
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(Theme.quiet)
        .allowsHitTesting(false)
    }

    private func markersLayer(sq: CGFloat) -> some View {
        let targets = model.targets
        return ZStack(alignment: .topLeading) {
            if let p = model.pulseSquare {
                RoundedRectangle(cornerRadius: 3)
                    .stroke(Theme.hint, lineWidth: sq * 0.07)
                    .frame(width: sq * 0.92, height: sq * 0.92)
                    .modifier(Pulsing(opacity: 0.35...1))
                    .position(center(p, sq: sq))
            }
            ForEach(Array(targets), id: \.self) { s in
                if model.position[s] != nil {
                    Circle()
                        .strokeBorder(Color.black.opacity(0.22), lineWidth: sq * 0.085)
                        .frame(width: sq * 0.96, height: sq * 0.96)
                        .position(center(s, sq: sq))
                } else {
                    Circle()
                        .fill(Color.black.opacity(0.2))
                        .frame(width: sq * 0.32, height: sq * 0.32)
                        .position(center(s, sq: sq))
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func starsLayer(sq: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(model.stars), id: \.self) { s in
                let occupied = model.position[s] != nil
                let c = center(s, sq: sq)
                Image(systemName: "star.fill")
                    .font(.system(size: sq * (occupied ? 0.3 : 0.5)))
                    .foregroundStyle(Theme.gold)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .modifier(Pulsing(scale: 0.92...1.06))
                    .position(occupied ? CGPoint(x: c.x + sq * 0.3, y: c.y - sq * 0.3) : c)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .allowsHitTesting(false)
    }

    private func piecesLayer(sq: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(model.pieces) { placed in
                appearance.image(placed.piece.assetName)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: sq, height: sq)
                    .opacity(dragFrom == placed.square ? 0.25 : 1)
                    .position(center(placed.square, sq: sq))
                    .transition(.opacity.combined(with: .scale(scale: 0.7)))
            }
        }
        .allowsHitTesting(false)
    }

    private func arrowsLayer(sq: CGFloat) -> some View {
        Canvas { ctx, _ in
            for a in model.arrows {
                let p1 = center(a.from, sq: sq), p2 = center(a.to, sq: sq)
                let dx = p2.x - p1.x, dy = p2.y - p1.y
                let len = max(1, sqrt(dx * dx + dy * dy))
                let ux = dx / len, uy = dy / len
                let head = sq * 0.38, width = sq * 0.13
                let start = CGPoint(x: p1.x + ux * sq * 0.18, y: p1.y + uy * sq * 0.18)
                let end = CGPoint(x: p2.x - ux * sq * 0.12, y: p2.y - uy * sq * 0.12)
                let base = CGPoint(x: end.x - ux * head, y: end.y - uy * head)
                var shaft = Path()
                shaft.move(to: start)
                shaft.addLine(to: base)
                var tri = Path()
                tri.move(to: end)
                tri.addLine(to: CGPoint(x: base.x - uy * head * 0.62, y: base.y + ux * head * 0.62))
                tri.addLine(to: CGPoint(x: base.x + uy * head * 0.62, y: base.y - ux * head * 0.62))
                tri.closeSubpath()
                // A pale outline keeps the arrow readable over any square or piece.
                let pale = GraphicsContext.Shading.color(Color(red: 0.96, green: 0.98, blue: 1.0).opacity(0.9 * a.strength))
                ctx.stroke(shaft, with: pale, style: StrokeStyle(lineWidth: width + sq * 0.09, lineCap: .round))
                ctx.stroke(tri, with: pale, style: StrokeStyle(lineWidth: sq * 0.09, lineJoin: .round))
                ctx.stroke(shaft, with: .color(a.color.opacity(a.strength)), style: StrokeStyle(lineWidth: width, lineCap: .round))
                ctx.fill(tri, with: .color(a.color.opacity(a.strength)))
            }
        }
    }

    private func promotionPicker(from: Square, to: Square, sq: CGFloat, size: CGFloat) -> some View {
        let color = model.position[from]?.color ?? .white
        let kinds: [PieceKind] = [.queen, .knight, .rook, .bishop]
        let o = origin(to, sq: sq)
        let downward = o.y < size / 2
        return ZStack(alignment: .topLeading) {
            Color.black.opacity(0.35)
                .onTapGesture { model.choosePromotion(nil) }
            VStack(spacing: 0) {
                ForEach(downward ? kinds : kinds.reversed(), id: \.self) { k in
                    Button {
                        Haptics.tap()
                        model.choosePromotion(k)
                    } label: {
                        appearance.image(Piece(color: color, kind: k).assetName)
                            .resizable()
                            .frame(width: sq * 0.92, height: sq * 0.92)
                            .frame(width: sq, height: sq)
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.96)).shadow(radius: 8))
            .offset(x: o.x, y: downward ? o.y : o.y - 3 * sq)
        }
        .frame(width: size, height: size, alignment: .topLeading)
        .transition(.opacity)
    }

    // MARK: Gesture

    private func boardGesture(sq: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                guard model.interactive, model.pendingPromotion == nil else { return }
                if pressStart == nil {
                    let s = square(at: v.startLocation, sq: sq)
                    pressStart = s
                    wasSelected = s != nil && model.selected == s
                    if let s, model.canSelect(s), model.selected != s,
                       !(model.selected.map { model.targets.contains(s) && $0 != s } ?? false) {
                        model.selected = s
                        Haptics.tap()
                    }
                }
                let dist = hypot(v.translation.width, v.translation.height)
                if let s = pressStart, dragFrom == nil, dist > 8, model.canSelect(s) {
                    dragFrom = s
                    model.selected = s
                }
                if dragFrom != nil { dragLocation = v.location }
            }
            .onEnded { v in
                defer { dragFrom = nil; dragLocation = nil; pressStart = nil }
                guard model.interactive, model.pendingPromotion == nil else { return }
                if let from = dragFrom {
                    // Drop where the lifted piece is drawn, not under the fingertip.
                    let drop = CGPoint(x: v.location.x, y: v.location.y - sq * 0.35)
                    if let to = square(at: drop, sq: sq), to != from, model.attempt(from: from, to: to, dragged: true) {
                        // moved
                    } else if square(at: drop, sq: sq) != from {
                        model.selected = nil
                    }
                } else if let s = square(at: v.location, sq: sq) {
                    model.tap(s, wasSelected: wasSelected)
                }
            }
    }
}

/// A small, non-interactive board for cards and lists.
struct MiniBoard: View {
    let position: Position
    let orientation: PieceColor
    let lastMove: Move?
    let arrows: [BoardArrow]
    let highlights: [Square: Color]

    @StateObject private var model: BoardModel

    init(position: Position, orientation: PieceColor = .white, lastMove: Move? = nil,
         arrows: [BoardArrow] = [], highlights: [Square: Color] = [:]) {
        self.position = position
        self.orientation = orientation
        self.lastMove = lastMove
        self.arrows = arrows
        self.highlights = highlights
        // Start at the real position so nothing animates in from the opening setup.
        _model = StateObject(wrappedValue: {
            let m = BoardModel()
            m.interactive = false
            m.orientation = orientation
            m.setPosition(position, lastMove: lastMove)
            m.arrows = arrows
            m.highlights = highlights
            return m
        }())
    }

    var body: some View {
        BoardView(model: model, showCoordinates: false)
            .allowsHitTesting(false)
            .onAppear(perform: sync)
            .onChange(of: position) { _, _ in sync() }
            .onChange(of: orientation) { _, _ in sync() }
            .onChange(of: lastMove) { _, _ in sync() }
            .onChange(of: highlights) { _, _ in model.highlights = highlights }
            .onChange(of: arrows) { _, _ in model.arrows = arrows }
    }

    private func sync() {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            model.interactive = false
            model.orientation = orientation
            model.setPosition(position, lastMove: lastMove)
            model.arrows = arrows
            model.highlights = highlights
        }
    }
}
