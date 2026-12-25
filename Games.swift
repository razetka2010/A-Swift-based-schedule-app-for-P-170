import SwiftUI
import UIKit
import Combine

// MARK: - Общее

enum Haptics {
    static func tap(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    static func notify(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        UINotificationFeedbackGenerator().notificationOccurred(type)
    }
}

private final class SwipeBackView: UIView {
    private weak var navigationController: UINavigationController?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            var responder: UIResponder? = self
            while let next = responder?.next {
                if let controller = next as? UIViewController {
                    navigationController = controller.navigationController
                    break
                }
                responder = next
            }
            navigationController?.interactivePopGestureRecognizer?.isEnabled = false
        } else {
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
        }
    }
}

private struct SwipeBackDisabler: UIViewRepresentable {
    func makeUIView(context: Context) -> SwipeBackView {
        SwipeBackView(frame: .zero)
    }

    func updateUIView(_ uiView: SwipeBackView, context: Context) {}
}

extension View {
    func disableSwipeBack() -> some View {
        background(SwipeBackDisabler())
    }
}

private func swipeDirection(_ translation: CGSize) -> (horizontal: Bool, positive: Bool) {
    if abs(translation.width) > abs(translation.height) {
        return (true, translation.width > 0)
    }
    return (false, translation.height > 0)
}

struct GameChip: View {
    let title: String
    let value: String
    var onDark = false

    var body: some View {
        VStack(spacing: 1) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .textCase(.uppercase)
                .opacity(0.65)
            Text(value)
                .font(.title3.bold().monospacedDigit())
        }
        .foregroundStyle(onDark ? Color.white : Color.primary)
        .frame(minWidth: 78)
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(
            onDark ? Color.white.opacity(0.14) : Color.appCard,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
    }
}

// MARK: - Список игр

struct GamesView: View {
    @AppStorage("best2048") private var best2048 = 0
    @AppStorage("bestSnake") private var bestSnake = 0
    @AppStorage("bestTetris") private var bestTetris = 0

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                NavigationLink { MahjongView() } label: {
                    GameCard(
                        title: "Маджонг",
                        subtitle: "Убирай одинаковые плитки парами",
                        emoji: "🀄️",
                        colors: [Color(red: 0.1, green: 0.55, blue: 0.42), Color(red: 0.04, green: 0.3, blue: 0.25)],
                        detail: nil
                    )
                }
                NavigationLink { Game2048View() } label: {
                    GameCard(
                        title: "2048",
                        subtitle: "Объединяй плитки и дойди до 2048",
                        emoji: "🔢",
                        colors: [Color(red: 0.97, green: 0.62, blue: 0.25), Color(red: 0.93, green: 0.4, blue: 0.2)],
                        detail: best2048 > 0 ? "Рекорд: \(best2048)" : nil
                    )
                }
                NavigationLink { SnakeView() } label: {
                    GameCard(
                        title: "Змейка",
                        subtitle: "Собирай еду и не врезайся",
                        emoji: "🐍",
                        colors: [Color(red: 0.2, green: 0.7, blue: 0.45), Color(red: 0.05, green: 0.4, blue: 0.4)],
                        detail: bestSnake > 0 ? "Рекорд: \(bestSnake)" : nil
                    )
                }
                NavigationLink { TetrisView() } label: {
                    GameCard(
                        title: "Тетрис",
                        subtitle: "Собирай линии и набирай очки",
                        emoji: "🧱",
                        colors: [Color(red: 0.24, green: 0.48, blue: 0.93), Color(red: 0.33, green: 0.28, blue: 0.78)],
                        detail: bestTetris > 0 ? "Рекорд: \(bestTetris)" : nil
                    )
                }
                NavigationLink { AllLeaderboardsView() } label: {
                    GameCard(
                        title: "Лидеры",
                        subtitle: "Рекорды игроков во всех играх",
                        emoji: "🏆",
                        colors: [Color(red: 0.47, green: 0.34, blue: 0.71), Color(red: 0.32, green: 0.22, blue: 0.55)],
                        detail: nil
                    )
                }
            }
            .buttonStyle(.plain)
            .padding(16)
        }
        .background(Color.appBackground)
        .navigationTitle("Игры")
    }
}

private struct GameCard: View {
    let title: String
    let subtitle: String
    let emoji: String
    let colors: [Color]
    let detail: String?

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.title2.bold())
                Text(subtitle)
                    .font(.subheadline)
                    .opacity(0.85)
                    .multilineTextAlignment(.leading)
                if let detail {
                    Text(detail)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.22), in: Capsule())
                }
            }
            Spacer(minLength: 0)
            Text(emoji).font(.system(size: 56))
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 132, alignment: .leading)
        .background(
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
        .shadow(color: colors[0].opacity(0.35), radius: 10, x: 0, y: 6)
    }
}

// MARK: - 2048

struct Tile2048: Identifiable, Equatable {
    let id: Int
    var value: Int
    var row: Int
    var col: Int
    var merged = false
    var dying = false
}

@MainActor
final class Game2048Model: ObservableObject {
    enum Direction { case left, right, up, down }

    @Published private(set) var tiles: [Tile2048] = []
    @Published private(set) var score = 0
    @Published private(set) var isOver = false
    @Published private(set) var reached2048 = false

    private var nextID = 0

    init() { reset() }

    func reset() {
        tiles = []
        score = 0
        isOver = false
        reached2048 = false
        spawn()
        spawn()
    }

    func move(_ direction: Direction) {
        guard !isOver else { return }
        var work = tiles
        var changed = false
        var gained = 0
        var mergedIDs: [Int] = []
        var dyingIDs: [Int] = []

        for line in 0..<4 {
            let indices = work.indices
                .filter { !work[$0].dying && Self.coord(work[$0], direction).line == line }
                .sorted { Self.coord(work[$0], direction).order < Self.coord(work[$1], direction).order }
            var slot = 0
            var lastIndex: Int?
            var lastCanMerge = false
            for idx in indices {
                if let li = lastIndex, lastCanMerge, work[li].value == work[idx].value {
                    work[idx].row = work[li].row
                    work[idx].col = work[li].col
                    work[idx].dying = true
                    work[li].value *= 2
                    gained += work[li].value
                    mergedIDs.append(work[li].id)
                    dyingIDs.append(work[idx].id)
                    changed = true
                    lastCanMerge = false
                } else {
                    let p = Self.place(line, slot, direction)
                    if work[idx].row != p.row || work[idx].col != p.col { changed = true }
                    work[idx].row = p.row
                    work[idx].col = p.col
                    lastIndex = idx
                    lastCanMerge = true
                    slot += 1
                }
            }
        }
        guard changed else { return }

        tiles = work
        score += gained
        if work.contains(where: { $0.value >= 2048 }) { reached2048 = true }
        if gained > 0 { Haptics.tap(.light) }
        spawn()
        isOver = !canMove()
        if isOver { Haptics.notify(.error) }
        finishMove(dying: dyingIDs, merged: mergedIDs)
    }

    private func finishMove(dying: [Int], merged: [Int]) {
        Task {
            try? await Task.sleep(nanoseconds: 130_000_000)
            tiles.removeAll { dying.contains($0.id) }
            guard !merged.isEmpty else { return }
            withAnimation(.spring(response: 0.22, dampingFraction: 0.45)) {
                for i in tiles.indices where merged.contains(tiles[i].id) { tiles[i].merged = true }
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
            withAnimation(.spring(response: 0.22, dampingFraction: 0.6)) {
                for i in tiles.indices { tiles[i].merged = false }
            }
        }
    }

    private static func coord(_ t: Tile2048, _ d: Direction) -> (line: Int, order: Int) {
        switch d {
        case .left: return (t.row, t.col)
        case .right: return (t.row, 3 - t.col)
        case .up: return (t.col, t.row)
        case .down: return (t.col, 3 - t.row)
        }
    }

    private static func place(_ line: Int, _ slot: Int, _ d: Direction) -> (row: Int, col: Int) {
        switch d {
        case .left: return (line, slot)
        case .right: return (line, 3 - slot)
        case .up: return (slot, line)
        case .down: return (3 - slot, line)
        }
    }

    private func spawn() {
        var occupied = Set<Int>()
        for t in tiles where !t.dying { occupied.insert(t.row * 4 + t.col) }
        let empty = (0..<16).filter { !occupied.contains($0) }
        guard let cell = empty.randomElement() else { return }
        nextID += 1
        tiles.append(Tile2048(id: nextID, value: Int.random(in: 0..<10) == 0 ? 4 : 2, row: cell / 4, col: cell % 4))
    }

    private func canMove() -> Bool {
        var grid = Array(repeating: Array(repeating: 0, count: 4), count: 4)
        for t in tiles where !t.dying { grid[t.row][t.col] = t.value }
        for r in 0..<4 {
            for c in 0..<4 {
                if grid[r][c] == 0 { return true }
                if c < 3 && grid[r][c] == grid[r][c + 1] { return true }
                if r < 3 && grid[r][c] == grid[r + 1][c] { return true }
            }
        }
        return false
    }
}

struct Game2048View: View {
    @StateObject private var model = Game2048Model()
    @StateObject private var leaderboard = LeaderboardService.shared
    @AppStorage("best2048") private var best = 0
    @AppStorage("leaderboardNickname") private var nickname = ""

    var body: some View {
        VStack(spacing: 20) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("2048")
                        .font(.system(size: 44, weight: .heavy, design: .rounded))
                        .foregroundStyle(Color(red: 0.96, green: 0.55, blue: 0.2))
                    Text("Собери плитку 2048")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                GameChip(title: "Счёт", value: "\(model.score)")
                GameChip(title: "Рекорд", value: "\(best)")
            }

            board

            Text(model.reached2048
                 ? "Ты собрал 2048! Можно играть дальше."
                 : "Проведи пальцем по экрану, чтобы сдвинуть плитки")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.appBackground)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 20).onEnded { value in
                let d = swipeDirection(value.translation)
                let direction: Game2048Model.Direction = d.horizontal
                    ? (d.positive ? .right : .left)
                    : (d.positive ? .down : .up)
                withAnimation(.easeOut(duration: 0.13)) { model.move(direction) }
            }
        )
        .onChange(of: model.score) { newValue in
            if newValue > best {
                best = newValue
                if !nickname.isEmpty {
                    let name = nickname
                    Task {
                        try? await leaderboard.submit(
                            game: "2048",
                            nickname: name,
                            score: newValue,
                            isNewRecord: true
                        )
                    }
                }
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { model.reset() }
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
            }
        }
        .disableSwipeBack()
        .navigationTitle("2048")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var board: some View {
        GeometryReader { geo in
            let side = geo.size.width
            let gap: CGFloat = 8
            let cell = (side - gap * 5) / 4
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(uiColor: .systemGray4))
                ForEach(0..<16, id: \.self) { i in
                    RoundedRectangle(cornerRadius: cell * 0.12, style: .continuous)
                        .fill(Color.black.opacity(0.08))
                        .frame(width: cell, height: cell)
                        .offset(
                            x: gap + CGFloat(i % 4) * (cell + gap),
                            y: gap + CGFloat(i / 4) * (cell + gap)
                        )
                }
                ForEach(model.tiles) { tile in
                    tileView(tile, cell: cell)
                        .offset(
                            x: gap + CGFloat(tile.col) * (cell + gap),
                            y: gap + CGFloat(tile.row) * (cell + gap)
                        )
                        .zIndex(tile.dying ? 0 : (tile.merged ? 2 : 1))
                        .transition(
                            AnyTransition.scale(scale: 0.2)
                                .combined(with: .opacity)
                                .animation(.easeOut(duration: 0.18).delay(0.1))
                        )
                }
            }
            .frame(width: side, height: side)
            .overlay {
                if model.isOver {
                    VStack(spacing: 14) {
                        Text("Игра окончена").font(.title2.bold())
                        Text("Счёт: \(model.score)").foregroundStyle(.secondary)
                        Button("Ещё раз") {
                            withAnimation(.easeOut(duration: 0.2)) { model.reset() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.4, dampingFraction: 0.8), value: model.isOver)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func tileView(_ tile: Tile2048, cell: CGFloat) -> some View {
        let color = tileColor(tile.value)
        let digits = String(tile.value).count
        let scale: CGFloat = digits <= 2 ? 0.46 : (digits == 3 ? 0.38 : 0.3)
        return ZStack {
            RoundedRectangle(cornerRadius: cell * 0.12, style: .continuous).fill(color)
            Text("\(tile.value)")
                .font(.system(size: cell * scale, weight: .heavy, design: .rounded))
                .minimumScaleFactor(0.5)
                .foregroundStyle(tile.value <= 4 ? Color(red: 0.47, green: 0.43, blue: 0.4) : Color.white)
        }
        .frame(width: cell, height: cell)
        .shadow(color: tile.value >= 128 ? color.opacity(0.6) : .clear, radius: 8)
        .scaleEffect(tile.merged ? 1.14 : 1)
    }

    private func tileColor(_ value: Int) -> Color {
        switch value {
        case 2: return Color(red: 0.93, green: 0.89, blue: 0.85)
        case 4: return Color(red: 0.93, green: 0.88, blue: 0.78)
        case 8: return Color(red: 0.95, green: 0.69, blue: 0.47)
        case 16: return Color(red: 0.96, green: 0.58, blue: 0.39)
        case 32: return Color(red: 0.96, green: 0.49, blue: 0.37)
        case 64: return Color(red: 0.96, green: 0.37, blue: 0.23)
        case 128: return Color(red: 0.93, green: 0.81, blue: 0.45)
        case 256: return Color(red: 0.93, green: 0.78, blue: 0.31)
        case 512: return Color(red: 0.93, green: 0.76, blue: 0.2)
        case 1024: return Color(red: 0.93, green: 0.73, blue: 0.1)
        default: return Color(red: 0.24, green: 0.23, blue: 0.2)
        }
    }
}

// MARK: - Змейка

@MainActor
final class SnakeModel: ObservableObject {
    static let size = 16

    struct Cell: Hashable { var x: Int; var y: Int }

    enum Direction {
        case up, down, left, right

        var opposite: Direction {
            switch self {
            case .up: return .down
            case .down: return .up
            case .left: return .right
            case .right: return .left
            }
        }

        var delta: (dx: Int, dy: Int) {
            switch self {
            case .up: return (0, -1)
            case .down: return (0, 1)
            case .left: return (-1, 0)
            case .right: return (1, 0)
            }
        }
    }

    enum State { case ready, running, over }

    @Published private(set) var snake: [Cell] = []
    @Published private(set) var food = Cell(x: 0, y: 0)
    @Published private(set) var score = 0
    @Published private(set) var state: State = .ready

    private var direction: Direction = .right
    private var queued: [Direction] = []

    init() { reset() }

    var heading: Direction { direction }

    var tickNanos: UInt64 {
        let ms = max(70, 150 - (score / 3) * 6)
        return UInt64(ms) * 1_000_000
    }

    func reset() {
        snake = [Cell(x: 5, y: 8), Cell(x: 4, y: 8), Cell(x: 3, y: 8)]
        direction = .right
        queued = []
        score = 0
        state = .ready
        placeFood()
    }

    func turn(_ d: Direction) {
        if state == .over { return }
        if state == .ready { state = .running }
        let last = queued.last ?? direction
        if d != last && d != last.opposite && queued.count < 2 {
            queued.append(d)
        }
    }

    func tick() {
        guard state == .running else { return }
        if !queued.isEmpty { direction = queued.removeFirst() }
        let head = snake[0]
        let delta = direction.delta
        let next = Cell(x: head.x + delta.dx, y: head.y + delta.dy)
        guard next.x >= 0, next.x < Self.size, next.y >= 0, next.y < Self.size else {
            state = .over
            Haptics.notify(.error)
            return
        }
        let grows = next == food
        let body = grows ? snake : Array(snake.dropLast())
        if body.contains(next) {
            state = .over
            Haptics.notify(.error)
            return
        }
        snake.insert(next, at: 0)
        if grows {
            score += 1
            Haptics.tap(.soft)
            placeFood()
        } else {
            snake.removeLast()
        }
    }

    private func placeFood() {
        var free: [Cell] = []
        for y in 0..<Self.size {
            for x in 0..<Self.size {
                let c = Cell(x: x, y: y)
                if !snake.contains(c) { free.append(c) }
            }
        }
        if let c = free.randomElement() { food = c }
    }
}

struct SnakeView: View {
    @StateObject private var model = SnakeModel()
    @StateObject private var leaderboard = LeaderboardService.shared
    @AppStorage("bestSnake") private var best = 0
    @AppStorage("leaderboardNickname") private var nickname = ""

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.05, green: 0.16, blue: 0.14), Color(red: 0.02, green: 0.08, blue: 0.1)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 18) {
                HStack(spacing: 10) {
                    GameChip(title: "Счёт", value: "\(model.score)", onDark: true)
                    GameChip(title: "Рекорд", value: "\(best)", onDark: true)
                }
                board
                Text("Проведи пальцем по экрану, чтобы повернуть")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.6))
                Spacer(minLength: 0)
            }
            .padding(16)
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 12).onEnded { value in
                let d = swipeDirection(value.translation)
                if d.horizontal {
                    model.turn(d.positive ? .right : .left)
                } else {
                    model.turn(d.positive ? .down : .up)
                }
            }
        )
        .task(id: model.state == .running) {
            guard model.state == .running else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: model.tickNanos)
                if Task.isCancelled { break }
                model.tick()
            }
        }
        .onChange(of: model.score) { newValue in
            if newValue > best {
                best = newValue
                if !nickname.isEmpty {
                    let name = nickname
                    Task {
                        try? await leaderboard.submit(
                            game: "snake",
                            nickname: name,
                            score: newValue,
                            isNewRecord: true
                        )
                    }
                }
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { model.reset() } label: { Image(systemName: "arrow.counterclockwise") }
            }
        }
        .disableSwipeBack()
        .navigationTitle("Змейка")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var board: some View {
        let snake = model.snake
        let food = model.food
        let heading = model.heading.delta
        let n = SnakeModel.size
        return Canvas { ctx, size in
            let cs = size.width / CGFloat(n)

            for y in 0..<n {
                for x in 0..<n {
                    let rect = CGRect(x: CGFloat(x) * cs, y: CGFloat(y) * cs, width: cs, height: cs)
                    let even = (x + y) % 2 == 0
                    let color = even
                        ? Color(red: 0.09, green: 0.21, blue: 0.18)
                        : Color(red: 0.11, green: 0.25, blue: 0.21)
                    ctx.fill(Path(rect), with: .color(color))
                }
            }

            // Яблоко
            let fr = CGRect(x: CGFloat(food.x) * cs, y: CGFloat(food.y) * cs, width: cs, height: cs)
            ctx.fill(Path(ellipseIn: fr.insetBy(dx: cs * 0.14, dy: cs * 0.18).offsetBy(dx: 0, dy: cs * 0.04)),
                     with: .color(Color(red: 0.95, green: 0.25, blue: 0.3)))
            ctx.fill(Path(ellipseIn: CGRect(x: fr.minX + cs * 0.3, y: fr.minY + cs * 0.3, width: cs * 0.16, height: cs * 0.16)),
                     with: .color(Color.white.opacity(0.55)))
            ctx.fill(Path(ellipseIn: CGRect(x: fr.midX, y: fr.minY + cs * 0.06, width: cs * 0.28, height: cs * 0.16)),
                     with: .color(Color(red: 0.35, green: 0.85, blue: 0.4)))

            // Змейка: от хвоста к голове
            let count = snake.count
            for (i, c) in snake.enumerated().reversed() {
                let t = Double(i) / Double(max(count - 1, 1))
                let color = Color(red: 0.25, green: 0.9 - 0.35 * t, blue: 0.45 - 0.1 * t)
                let inset: CGFloat = i == 0 ? 0.5 : 1.5
                let rect = CGRect(x: CGFloat(c.x) * cs, y: CGFloat(c.y) * cs, width: cs, height: cs)
                    .insetBy(dx: inset, dy: inset)
                ctx.fill(Path(roundedRect: rect, cornerRadius: cs * 0.36), with: .color(color))
            }

            // Глаза
            if let head = snake.first {
                let cx = (CGFloat(head.x) + 0.5) * cs
                let cy = (CGFloat(head.y) + 0.5) * cs
                let dx = CGFloat(heading.dx)
                let dy = CGFloat(heading.dy)
                for side: CGFloat in [-1, 1] {
                    let ex = cx + dx * cs * 0.16 + (-dy) * side * cs * 0.2
                    let ey = cy + dy * cs * 0.16 + dx * side * cs * 0.2
                    ctx.fill(Path(ellipseIn: CGRect(x: ex - cs * 0.12, y: ey - cs * 0.12, width: cs * 0.24, height: cs * 0.24)),
                             with: .color(.white))
                    ctx.fill(Path(ellipseIn: CGRect(x: ex + dx * cs * 0.04 - cs * 0.06, y: ey + dy * cs * 0.04 - cs * 0.06, width: cs * 0.12, height: cs * 0.12)),
                             with: .color(.black))
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        )
        .overlay {
            if model.state == .ready {
                Text("Проведи пальцем, чтобы начать")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.black.opacity(0.45), in: Capsule())
            } else if model.state == .over {
                VStack(spacing: 12) {
                    Text("Конец игры").font(.title2.bold())
                    Text("Счёт: \(model.score)").foregroundStyle(.secondary)
                    Button("Играть снова") { model.reset() }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                }
                .padding(24)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .environment(\.colorScheme, .dark)
            }
        }
    }
}

// MARK: - Маджонг

struct MahjongPos: Hashable {
    let x: Int
    let y: Int
    let z: Int
}

struct MahjongTile: Identifiable {
    let id: Int
    let pos: MahjongPos
    var face: Int
    var removed = false
}

@MainActor
final class MahjongModel: ObservableObject {
    static let faces: [String] = [
        "🌸", "🍎", "🍋", "🍇", "🍓", "🍒", "🥝", "🍑", "🌽", "🥕", "🍄", "🌻",
        "🐟", "🐞", "🦋", "⭐️", "🔔", "🎲", "🍀", "🌙", "🍩", "🎈", "🧩", "🔑"
    ]

    static func accent(_ face: Int) -> Color {
        Color(hue: Double(face % faces.count) / Double(faces.count), saturation: 0.7, brightness: 0.78)
    }

    // Слои раскладки: «1» — плитка. Верхние слои лежат точно над нижними.
    private static let layers: [[String]] = [
        ["..1111..",
         ".111111.",
         "11111111",
         "11111111",
         "11111111",
         "11111111",
         "11111111",
         "11111111",
         ".111111.",
         "..1111.."],
        ["........",
         "..1111..",
         ".111111.",
         ".111111.",
         ".111111.",
         ".111111.",
         ".111111.",
         ".111111.",
         "..1111..",
         "........"],
        ["........",
         "........",
         "........",
         "..1111..",
         "..1111..",
         "..1111..",
         "..1111..",
         "........",
         "........",
         "........"],
        ["........",
         "........",
         "........",
         "........",
         "...11...",
         "...11...",
         "........",
         "........",
         "........",
         "........"]
    ]

    static let columns = 8
    static let rowCount = 10

    @Published private(set) var tiles: [MahjongTile] = []
    @Published private(set) var selected: Int?
    @Published private(set) var hint: [Int] = []
    @Published private(set) var moves = 0
    @Published private(set) var dealt = false
    @Published private(set) var freeIDs: Set<Int> = []
    @Published private(set) var hasMoves = true

    private var alive: Set<MahjongPos> = []

    init() { newGame() }

    var remaining: Int { alive.count }
    var isWon: Bool { alive.isEmpty }

    func newGame() {
        var positions: [MahjongPos] = []
        for (z, layer) in Self.layers.enumerated() {
            for (y, row) in layer.enumerated() {
                for (x, ch) in row.enumerated() where ch == "1" {
                    positions.append(MahjongPos(x: x, y: y, z: z))
                }
            }
        }
        positions.sort { ($0.z, $0.y, $0.x) < ($1.z, $1.y, $1.x) }
        let pairs = (0..<(positions.count / 2)).map { $0 % Self.faces.count }
        let assignment = Self.deal(positions, pairs: pairs)
        dealt = false
        tiles = positions.enumerated().map { index, pos in
            MahjongTile(id: index, pos: pos, face: assignment[pos] ?? 0)
        }
        alive = Set(positions)
        selected = nil
        hint = []
        moves = 0
        refreshState()
        Task {
            try? await Task.sleep(nanoseconds: 80_000_000)
            dealt = true
        }
    }

    func isFree(_ tile: MahjongTile) -> Bool {
        freeIDs.contains(tile.id)
    }

    /// Пересчитывается только после хода, а не при каждой перерисовке.
    private func refreshState() {
        let free = tiles.filter { !$0.removed && Self.isFree($0.pos, in: alive) }
        freeIDs = Set(free.map { $0.id })
        let groups = Dictionary(grouping: free, by: { $0.face })
        hasMoves = groups.values.contains { $0.count >= 2 }
    }

    func tap(_ tile: MahjongTile) {
        guard !tile.removed, isFree(tile) else { return }
        hint = []
        guard let first = selected else {
            selected = tile.id
            Haptics.tap(.light)
            return
        }
        if first == tile.id {
            selected = nil
            return
        }
        if tiles[first].face == tile.face {
            remove(first)
            remove(tile.id)
            selected = nil
            moves += 1
            refreshState()
            if alive.isEmpty {
                Haptics.notify(.success)
            } else {
                Haptics.tap(.medium)
            }
        } else {
            selected = tile.id
            Haptics.tap(.light)
        }
    }

    func showHint() {
        selected = nil
        if let pair = availablePair() {
            hint = [pair[0].id, pair[1].id]
        }
    }

    func shuffleRemaining() {
        let rest = tiles.filter { !$0.removed }
        let faces = rest.map { $0.face }.sorted()
        let pairs = stride(from: 0, to: faces.count - 1, by: 2).map { faces[$0] }
        let assignment = Self.deal(rest.map { $0.pos }, pairs: pairs)
        for t in rest {
            tiles[t.id].face = assignment[t.pos] ?? t.face
        }
        selected = nil
        hint = []
        refreshState()
    }

    private func remove(_ id: Int) {
        tiles[id].removed = true
        alive.remove(tiles[id].pos)
    }

    private func availablePair() -> [MahjongTile]? {
        let free = tiles.filter { freeIDs.contains($0.id) }
        let groups = Dictionary(grouping: free, by: { $0.face })
        return groups.values.first { $0.count >= 2 }
    }

    private static func isFree(_ p: MahjongPos, in set: Set<MahjongPos>) -> Bool {
        if set.contains(MahjongPos(x: p.x, y: p.y, z: p.z + 1)) { return false }
        let left = set.contains(MahjongPos(x: p.x - 1, y: p.y, z: p.z))
        let right = set.contains(MahjongPos(x: p.x + 1, y: p.y, z: p.z))
        return !left || !right
    }

    /// Раздаёт картинки так, чтобы партия гарантированно решалась:
    /// пары «снимаются» в случайном порядке только со свободных плиток.
    private static func deal(_ positions: [MahjongPos], pairs: [Int]) -> [MahjongPos: Int] {
        for _ in 0..<80 {
            var left = Set(positions)
            var queue = pairs.shuffled()
            var result: [MahjongPos: Int] = [:]
            var ok = true
            while !left.isEmpty {
                let free = left.filter { isFree($0, in: left) }
                guard free.count >= 2, let face = queue.popLast() else {
                    ok = false
                    break
                }
                for p in free.shuffled().prefix(2) {
                    result[p] = face
                    left.remove(p)
                }
            }
            if ok { return result }
        }
        let faces = pairs.flatMap { [$0, $0] }.shuffled()
        var result: [MahjongPos: Int] = [:]
        for (p, f) in zip(positions, faces) { result[p] = f }
        return result
    }
}

/// Неподвижная картинка плитки. Рисуется один раз и кэшируется (drawingGroup).
private struct MahjongTileFace: View {
    let face: Int
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        let radius = width * 0.17
        let depth = max(3, width * 0.09)
        let accent = MahjongModel.accent(face)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        return ZStack(alignment: .topLeading) {
            // Тень
            shape
                .fill(Color.black.opacity(0.28))
                .frame(width: width, height: height)
                .offset(x: depth * 0.7 + 1.5, y: depth + 2)

            // Боковая грань: толщина плитки
            shape
                .fill(LinearGradient(
                    colors: [Color(red: 0.2, green: 0.62, blue: 0.48), Color(red: 0.06, green: 0.3, blue: 0.24)],
                    startPoint: .top, endPoint: .bottom))
                .frame(width: width, height: height)
                .offset(x: depth * 0.7, y: depth)

            // Лицевая сторона
            ZStack {
                shape
                    .fill(LinearGradient(
                        colors: [Color.white, Color(red: 0.95, green: 0.91, blue: 0.8)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))

                RoundedRectangle(cornerRadius: radius * 0.6, style: .continuous)
                    .strokeBorder(accent.opacity(0.55), lineWidth: 1.3)
                    .padding(width * 0.1)

                Text(MahjongModel.faces[face % MahjongModel.faces.count])
                    .font(.system(size: width * 0.5))

                Circle().fill(accent)
                    .frame(width: width * 0.11, height: width * 0.11)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(width * 0.15)
                Circle().fill(accent)
                    .frame(width: width * 0.11, height: width * 0.11)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(width * 0.15)

                shape
                    .fill(LinearGradient(
                        colors: [Color.white.opacity(0.6), Color.white.opacity(0)],
                        startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.45)))
            }
            .frame(width: width, height: height)
        }
        .frame(width: width + depth + 3, height: height + depth + 3, alignment: .topLeading)
        .drawingGroup()
        .frame(width: width, height: height, alignment: .topLeading)
    }
}

private struct MahjongTileView: View {
    let face: Int
    let free: Bool
    let selected: Bool
    let hinted: Bool
    let dealt: Bool
    let index: Int
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: width * 0.17, style: .continuous)

        return ZStack {
            MahjongTileFace(face: face, width: width, height: height)

            // Затемнение, если плитка заблокирована
            shape
                .fill(Color.black.opacity(0.36))
                .opacity(free ? 0 : 1)
                .allowsHitTesting(false)

            if selected {
                shape.fill(Color.yellow.opacity(0.22))
                shape.strokeBorder(Color.yellow, lineWidth: 3)
            }
            if hinted {
                shape.strokeBorder(Color.orange, lineWidth: 3)
            }
        }
        .frame(width: width, height: height)
        .scaleEffect(selected ? 1.08 : (hinted ? 1.05 : 1))
        .offset(y: selected ? -5 : 0)
        .animation(.spring(response: 0.28, dampingFraction: 0.62), value: selected)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: hinted)
        .animation(.easeInOut(duration: 0.2), value: free)
        .scaleEffect(dealt ? 1 : 0.5)
        .opacity(dealt ? 1 : 0)
        .offset(y: dealt ? 0 : -30)
        .animation(
            dealt ? Animation.spring(response: 0.45, dampingFraction: 0.72).delay(Double(index) * 0.004) : nil,
            value: dealt
        )
        .contentShape(Rectangle())
    }
}

struct MahjongView: View {
    @StateObject private var model = MahjongModel()
    @StateObject private var leaderboard = LeaderboardService.shared
    @AppStorage("mahjongWins") private var mahjongWins = 0
    @AppStorage("leaderboardNickname") private var nickname = ""

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.07, green: 0.4, blue: 0.3), Color(red: 0.02, green: 0.2, blue: 0.16)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 6) {
                HStack(spacing: 10) {
                    GameChip(title: "Плиток", value: "\(model.remaining)", onDark: true)
                    GameChip(title: "Ходы", value: "\(model.moves)", onDark: true)
                }
                GeometryReader { geo in
                    boardContent(geo.size)
                }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 6)
        }
        .overlay(alignment: .bottom) {
            if !model.isWon && !model.hasMoves {
                Button {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { model.shuffleRemaining() }
                } label: {
                    Label("Ходов нет. Перемешать", systemImage: "shuffle")
                        .font(.headline)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .background(.regularMaterial, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.bottom, 24)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .overlay {
            if model.isWon {
                VStack(spacing: 12) {
                    Text("🎉").font(.system(size: 54))
                    Text("Победа!").font(.title.bold())
                    Text("Ходов: \(model.moves)").foregroundStyle(.secondary)
                    Button("Новая игра") { model.newGame() }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                }
                .padding(28)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .environment(\.colorScheme, .dark)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: model.isWon)
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: model.hasMoves)
        .onChange(of: model.isWon) { won in
            if won {
                mahjongWins += 1
                if !nickname.isEmpty {
                    let name = nickname
                    let wins = mahjongWins
                    Task {
                        try? await leaderboard.submit(
                            game: "mahjong",
                            nickname: name,
                            score: wins,
                            isNewRecord: true
                        )
                    }
                }
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button { model.showHint() } label: { Image(systemName: "lightbulb") }
                Button {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { model.shuffleRemaining() }
                } label: { Image(systemName: "shuffle") }
                Button { model.newGame() } label: { Image(systemName: "arrow.counterclockwise") }
            }
        }
        .disableSwipeBack()
        .navigationTitle("Маджонг")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func boardContent(_ size: CGSize) -> some View {
        let cols = CGFloat(MahjongModel.columns)
        let rows = CGFloat(MahjongModel.rowCount)
        let ratio: CGFloat = 1.28
        let tw = max(10, min((size.width - 14) / cols, (size.height - 14) / (rows * ratio), 66))
        let th = tw * ratio
        let depth = max(3, tw * 0.09)
        let originX = (size.width - tw * cols) / 2
        let originY = (size.height - th * rows) / 2

        return ZStack {
            ForEach(model.tiles) { tile in
                if !tile.removed {
                    MahjongTileView(
                        face: tile.face,
                        free: model.isFree(tile),
                        selected: model.selected == tile.id,
                        hinted: model.hint.contains(tile.id),
                        dealt: model.dealt,
                        index: tile.id,
                        width: tw,
                        height: th
                    )
                    .onTapGesture {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.72)) { model.tap(tile) }
                    }
                    .position(
                        x: originX + CGFloat(tile.pos.x) * tw + tw / 2 - CGFloat(tile.pos.z) * depth * 0.7,
                        y: originY + CGFloat(tile.pos.y) * th + th / 2 - CGFloat(tile.pos.z) * depth * 1.1
                    )
                    .zIndex(model.selected == tile.id ? 1 : 0)
                    .transition(.asymmetric(
                        insertion: .identity,
                        removal: .scale(scale: 1.3).combined(with: .opacity)
                    ))
                }
            }
        }
        .frame(width: size.width, height: size.height)
    }
}
