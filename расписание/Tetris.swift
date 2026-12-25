import SwiftUI
import Combine

struct TetrisPoint: Hashable {
    var x: Int
    var y: Int
}

@MainActor
final class TetrisModel: ObservableObject {
    enum State { case ready, running, over }

    struct Piece {
        let kind: Int
        var rotation = 0
        var x: Int
        var y: Int
    }

    static let columns = 10
    static let rows = 20

    private let shapes: [[TetrisPoint]] = [
        [TetrisPoint(x: -1,y: 0),TetrisPoint(x: 0,y: 0),TetrisPoint(x: 1,y: 0),TetrisPoint(x: 2,y: 0)],
        [TetrisPoint(x: -1,y: 0),TetrisPoint(x: -1,y: 1),TetrisPoint(x: 0,y: 1),TetrisPoint(x: 1,y: 1)],
        [TetrisPoint(x: 1,y: 0),TetrisPoint(x: -1,y: 1),TetrisPoint(x: 0,y: 1),TetrisPoint(x: 1,y: 1)],
        [TetrisPoint(x: 0,y: 0),TetrisPoint(x: 1,y: 0),TetrisPoint(x: 0,y: 1),TetrisPoint(x: 1,y: 1)],
        [TetrisPoint(x: 0,y: 0),TetrisPoint(x: -1,y: 1),TetrisPoint(x: 0,y: 1),TetrisPoint(x: 1,y: 1)],
        [TetrisPoint(x: 0,y: 0),TetrisPoint(x: 1,y: 0),TetrisPoint(x: -1,y: 1),TetrisPoint(x: 0,y: 1)],
        [TetrisPoint(x: -1,y: 0),TetrisPoint(x: 0,y: 0),TetrisPoint(x: 0,y: 1),TetrisPoint(x: 1,y: 1)]
    ]

    @Published private(set) var board: [[Int]] = Array(repeating: Array(repeating: -1, count: columns), count: rows)
    @Published private(set) var piece: Piece?
    @Published private(set) var score = 0
    @Published private(set) var lines = 0
    @Published private(set) var level = 1
    @Published private(set) var state: State = .ready

    private var pieceBag: [Int] = []

    init() {}

    func reset() {
        board = Array(repeating: Array(repeating: -1, count: Self.columns), count: Self.rows)
        score = 0
        lines = 0
        level = 1
        state = .ready
        piece = nil
        pieceBag.removeAll()
    }

    func start() {
        reset()
        state = .running
        spawn()
    }

    func move(_ dx: Int) {
        guard state == .running, var p = piece else { return }
        p.x += dx
        if canPlace(p) { piece = p }
    }

    func softDrop() {
        guard state == .running, var p = piece else { return }
        p.y += 1
        if canPlace(p) {
            piece = p
        } else {
            lock()
        }
    }

    func tick() { softDrop() }

    func hardDrop() {
        guard state == .running, var p = piece else { return }
        repeat { p.y += 1 } while canPlace(p)
        p.y -= 1
        piece = p
        lock()
    }

    func rotate() {
        guard state == .running, var p = piece else { return }
        p.rotation = (p.rotation + 1) % 4
        for offset in [0, -1, 1, -2, 2] {
            var kicked = p
            kicked.x += offset
            if canPlace(kicked) {
                piece = kicked
                Haptics.tap(.light)
                return
            }
        }
    }

    var dropInterval: UInt64 {
        UInt64(max(120, 700 - (level - 1) * 55)) * 1_000_000
    }

    func cells(of p: Piece) -> [TetrisPoint] {
        var points = shapes[p.kind]
        if p.kind != 3 {
            for _ in 0..<p.rotation {
                points = points.map { TetrisPoint(x: -$0.y, y: $0.x) }
            }
        }
        let minX = points.map(\.x).min() ?? 0
        let minY = points.map(\.y).min() ?? 0
        return points.map {
            TetrisPoint(x: p.x + $0.x - minX, y: p.y + $0.y - minY)
        }
    }

    var ghostPiece: Piece? {
        guard var ghost = piece else { return nil }
        repeat {
            ghost.y += 1
        } while canPlace(ghost)
        ghost.y -= 1
        return ghost
    }

    private func spawn() {
        if pieceBag.isEmpty {
            pieceBag = Array(shapes.indices).shuffled()
        }
        let kind = pieceBag.removeFirst()
        let p = Piece(kind: kind, rotation: 0, x: 3, y: 0)
        if canPlace(p) {
            piece = p
        } else {
            piece = nil
            state = .over
            Haptics.notify(.error)
        }
    }

    private func canPlace(_ p: Piece) -> Bool {
        for point in cells(of: p) {
            if point.x < 0 || point.x >= Self.columns || point.y < 0 || point.y >= Self.rows { return false }
            if board[point.y][point.x] >= 0 { return false }
        }
        return true
    }

    private func lock() {
        guard let p = piece else { return }
        for point in cells(of: p) where point.y >= 0 && point.y < Self.rows {
            board[point.y][point.x] = p.kind
        }
        clearLines()
        Haptics.tap(.light)
        spawn()
    }

    private func clearLines() {
        var cleared = 0
        for y in (0..<Self.rows).reversed() where board[y].allSatisfy({ $0 >= 0 }) {
            board.remove(at: y)
            board.insert(Array(repeating: -1, count: Self.columns), at: 0)
            cleared += 1
        }
        guard cleared > 0 else { return }
        lines += cleared
        let points = [0, 100, 300, 500, 800]
        score += points[min(cleared, 4)] * level
        level = min(20, lines / 10 + 1)
        if cleared == 4 { Haptics.notify(.success) }
    }

    func color(for kind: Int) -> Color {
        let colors: [Color] = [
            .cyan, .blue, .orange, .yellow, .purple, .green, .red
        ]
        return colors[min(max(kind, 0), colors.count - 1)]
    }
}

struct TetrisView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = TetrisModel()
    @StateObject private var leaderboard = LeaderboardService.shared
    @AppStorage("bestTetris") private var best = 0
    @AppStorage("leaderboardNickname") private var nickname = ""
    @State private var nicknameText = ""
    @State private var showNickname = false
    @State private var submissionMessage: String?

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.09, green: 0.11, blue: 0.22), Color(red: 0.03, green: 0.06, blue: 0.13)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    GameChip(title: "Счёт", value: "\(model.score)", onDark: true)
                    GameChip(title: "Рекорд", value: "\(best)", onDark: true)
                    GameChip(title: "Линии", value: "\(model.lines)", onDark: true)
                }

                board

                Text("Тап — повернуть · Свайп в сторону — сдвинуть · Вниз — сбросить")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.65))
                    .multilineTextAlignment(.center)

                if model.state == .ready {
                    Button("Начать") { model.start() }
                        .buttonStyle(.borderedProminent).tint(.blue)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)

            if model.state == .over {
                VStack(spacing: 12) {
                    Text("Игра окончена").font(.title.bold())
                    Text("Счёт: \(model.score)").foregroundStyle(.secondary)
                    HStack {
                        Button("Ещё раз") { model.start() }
                            .buttonStyle(.borderedProminent)
                        Button("В таблицу") {
                            nicknameText = nickname
                            showNickname = true
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(24)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
                .padding(30)
            }
        }
        .task(id: model.state == .running) {
            guard model.state == .running else { return }
            while !Task.isCancelled && model.state == .running {
                try? await Task.sleep(nanoseconds: model.dropInterval)
                model.tick()
            }
        }
        .onChange(of: model.score) { value in
            if value > best {
                best = value
                if !nickname.isEmpty {
                    let name = nickname
                    Task {
                        try? await leaderboard.submit(
                            game: "tetris",
                            nickname: name,
                            score: value,
                            isNewRecord: true
                        )
                    }
                }
            }
        }
        .sheet(isPresented: $showNickname) {
            NavigationStack {
                Form {
                    TextField("Никнейм", text: $nicknameText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if let submissionMessage {
                        Text(submissionMessage)
                    }
                }
                .navigationTitle("Рекорд")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Сохранить") { submitScore() }
                    }
                }
            }
            .presentationDetents([.height(220)])
        }
        .toolbar(.hidden, for: .tabBar)
        // A horizontal drag on the board can otherwise trigger NavigationStack's
        // interactive pop gesture and close the game before the move is handled.
        .navigationBarBackButtonHidden(true)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button { dismiss() } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Назад")
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { model.reset() } label: { Image(systemName: "arrow.counterclockwise") }
            }
        }
        .disableSwipeBack()
        .navigationTitle("Тетрис")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var board: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let cell = min(size.width / CGFloat(TetrisModel.columns),
                           size.height / CGFloat(TetrisModel.rows))
            let boardWidth = cell * CGFloat(TetrisModel.columns)
            let boardHeight = cell * CGFloat(TetrisModel.rows)
            ZStack {
                Canvas { context, canvasSize in
                    for y in 0..<TetrisModel.rows {
                        for x in 0..<TetrisModel.columns {
                            let rect = CGRect(x: CGFloat(x) * cell, y: CGFloat(y) * cell, width: cell, height: cell)
                            context.fill(Path(rect), with: .color(.white.opacity(0.035)))
                            context.stroke(Path(rect), with: .color(.white.opacity(0.035)), lineWidth: 0.5)
                        }
                    }
                    for y in 0..<TetrisModel.rows {
                        for x in 0..<TetrisModel.columns {
                            let kind = model.board[y][x]
                            if kind >= 0 {
                                let rect = CGRect(x: CGFloat(x) * cell + 1, y: CGFloat(y) * cell + 1,
                                                  width: cell - 2, height: cell - 2)
                                context.fill(Path(roundedRect: rect, cornerRadius: cell * 0.12),
                                             with: .color(model.color(for: kind)))
                            }
                        }
                    }
                    if let ghost = model.ghostPiece, model.state == .running {
                        for point in model.cells(of: ghost) where point.y >= 0 {
                            let rect = CGRect(x: CGFloat(point.x) * cell + 2, y: CGFloat(point.y) * cell + 2,
                                              width: cell - 4, height: cell - 4)
                            context.stroke(
                                Path(roundedRect: rect, cornerRadius: cell * 0.12),
                                with: .color(model.color(for: ghost.kind).opacity(0.45)),
                                lineWidth: max(1, cell * 0.06)
                            )
                        }
                    }
                    if let piece = model.piece {
                        for point in model.cells(of: piece) where point.y >= 0 {
                            let rect = CGRect(x: CGFloat(point.x) * cell + 1, y: CGFloat(point.y) * cell + 1,
                                              width: cell - 2, height: cell - 2)
                            context.fill(Path(roundedRect: rect, cornerRadius: cell * 0.12),
                                         with: .color(model.color(for: piece.kind)))
                        }
                    }
                }
                .frame(width: boardWidth, height: boardHeight)
            }
            .frame(width: size.width, height: size.height)
            .onTapGesture {
                model.rotate()
            }
            .gesture(
                DragGesture(minimumDistance: 20).onEnded { value in
                    if abs(value.translation.height) > abs(value.translation.width) {
                        if value.translation.height > 60 {
                            model.hardDrop()
                        } else if value.translation.height < -20 {
                            model.rotate()
                        }
                    } else {
                        let step = max(8, boardWidth / CGFloat(TetrisModel.columns))
                        let steps = min(4, max(1, Int(abs(value.translation.width) / step)))
                        for _ in 0..<steps {
                            model.move(value.translation.width > 0 ? 1 : -1)
                        }
                    }
                }
            )
        }
        .aspectRatio(CGFloat(TetrisModel.columns) / CGFloat(TetrisModel.rows), contentMode: .fit)
        .frame(maxWidth: 380)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.12)))
    }

    private func submitScore() {
        let name = nicknameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.count >= 2, name.count <= 20 else {
            submissionMessage = "Ник должен содержать от 2 до 20 символов"
            return
        }
        nickname = name
        Task {
            do {
                try await leaderboard.submit(
                    game: "tetris",
                    nickname: name,
                    score: model.score,
                    isNewRecord: true
                )
                submissionMessage = "Рекорд сохранён"
                try? await Task.sleep(nanoseconds: 500_000_000)
                showNickname = false
            } catch {
                submissionMessage = error.localizedDescription
            }
        }
    }
}
