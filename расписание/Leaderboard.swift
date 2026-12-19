import SwiftUI
import Combine
import FirebaseCore

struct LeaderboardEntry: Identifiable {
    let id: String
    let nickname: String
    let score: Int
}

@MainActor
final class LeaderboardService: ObservableObject {
    static let shared = LeaderboardService()

    @Published private(set) var entries: [LeaderboardEntry] = []
    @Published private(set) var allEntries: [String: [LeaderboardEntry]] = [:]
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private let projectId = "schedule-a4ad6"
    private let userDefaults = UserDefaults.standard

    private var uid: String? {
        get { userDefaults.string(forKey: "firebaseLeaderboardUID") }
        set { userDefaults.set(newValue, forKey: "firebaseLeaderboardUID") }
    }
    private var idToken: String? {
        get { userDefaults.string(forKey: "firebaseLeaderboardToken") }
        set { userDefaults.set(newValue, forKey: "firebaseLeaderboardToken") }
    }
    private var refreshToken: String? {
        get { userDefaults.string(forKey: "firebaseLeaderboardRefreshToken") }
        set { userDefaults.set(newValue, forKey: "firebaseLeaderboardRefreshToken") }
    }

    func submit(game: String = "tetris", nickname: String, score: Int) async throws {
        let nickname = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ["2048", "snake", "mahjong", "tetris"].contains(game) else {
            throw leaderboardError("Неизвестная игра")
        }
        guard nickname.count >= 2, nickname.count <= 20 else {
            throw leaderboardError("Ник должен содержать от 2 до 20 символов")
        }
        guard score >= 0, score <= 2_147_483_647 else {
            throw leaderboardError("Некорректный счёт")
        }

        let uid = try await ensureAuthenticated()
        let documentName = "projects/\(projectId)/databases/(default)/documents/leaderboards/\(game)/scores/\(uid)"
        let documentURL = URL(string: "https://firestore.googleapis.com/v1/\(documentName)")!
        var request = try await authorizedRequest(url: documentURL, method: "GET")
        var existingScore = 0
        var (getData, getResponse) = try await perform(request)
        if let http = getResponse as? HTTPURLResponse, http.statusCode == 401,
           let refreshed = try? await refreshAccessToken(),
           refreshed {
            request = try await authorizedRequest(url: documentURL, method: "GET")
            (getData, getResponse) = try await perform(request)
        }
        guard let getHTTP = getResponse as? HTTPURLResponse else {
            throw leaderboardError("Firebase вернул неожиданный ответ")
        }
        if getHTTP.statusCode == 200 {
            guard let getData,
                  let object = try? JSONSerialization.jsonObject(with: getData) as? [String: Any],
                  let integer = (object["fields"] as? [String: Any])?["score"] as? [String: Any],
                  let value = integer["integerValue"] as? String,
                  let parsed = Int(value) else {
                throw leaderboardError("Не удалось прочитать текущий рекорд из Firebase")
            }
            existingScore = parsed
        } else if getHTTP.statusCode != 404 {
            throw firebaseError(data: getData, response: getResponse, fallback: "Не удалось проверить текущий рекорд")
        }
        guard score >= existingScore else { return }

        let commitURL = URL(string: "https://firestore.googleapis.com/v1/projects/\(projectId)/databases/(default)/documents:commit")!
        let body: [String: Any] = [
            "writes": [[
                "update": [
                    "name": documentName,
                    "fields": [
                        "uid": ["stringValue": uid],
                        "nickname": ["stringValue": nickname],
                        "score": ["integerValue": String(score)]
                    ]
                ],
                "updateMask": [
                    "fieldPaths": ["uid", "nickname", "score"]
                ],
                "updateTransforms": [[
                    "fieldPath": "updatedAt",
                    "setToServerValue": "REQUEST_TIME"
                ]]
            ]
            ]
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: body)
        request = try await authorizedRequest(url: commitURL, method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = bodyData
        var (responseData, response) = try await perform(request)
        if let http = response as? HTTPURLResponse, http.statusCode == 401,
           let refreshed = try? await refreshAccessToken(),
           refreshed {
            request = try await authorizedRequest(url: commitURL, method: "POST")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = bodyData
            (responseData, response) = try await perform(request)
        }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw firebaseError(data: responseData, response: response, fallback: "Не удалось сохранить рекорд")
        }
    }

    private func leaderboardError(_ message: String) -> NSError {
        NSError(domain: "Leaderboard", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private func firebaseError(data: Data?, response: URLResponse?, fallback: String) -> NSError {
        if let data,
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let error = object["error"] as? [String: Any],
           let message = error["message"] as? String {
            return leaderboardError(message)
        }
        let status = (response as? HTTPURLResponse)?.statusCode
        return leaderboardError(status.map { "\(fallback) (HTTP \($0))" } ?? fallback)
    }

    func fetch(game: String = "tetris") async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        guard let url = URL(string: "https://firestore.googleapis.com/v1/projects/\(projectId)/databases/(default)/documents/leaderboards/\(game)/scores?pageSize=100") else { return }
        do {
            var request = try await authorizedRequest(url: url, method: "GET")
            var (data, response) = try await perform(request)
            if let http = response as? HTTPURLResponse, http.statusCode == 401,
               let fresh = try? await refreshAccessToken(),
               fresh {
                idToken = freshToken
                request = try await authorizedRequest(url: url, method: "GET")
                (data, response) = try await perform(request)
            }

            guard let http = response as? HTTPURLResponse else {
                throw NSError(domain: "Leaderboard", code: 3, userInfo: [NSLocalizedDescriptionKey: "Не удалось загрузить таблицу лидеров"])
            }
            guard (200..<300).contains(http.statusCode) else {
                throw firebaseError(data: data, response: response, fallback: "Не удалось загрузить таблицу лидеров")
            }
            guard let data,
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw NSError(domain: "Leaderboard", code: 3, userInfo: [NSLocalizedDescriptionKey: "Не удалось прочитать таблицу лидеров"])
            }
            let documents = object["documents"] as? [[String: Any]] ?? []

            var loaded: [LeaderboardEntry] = []
            for document in documents {
                guard let name = document["name"] as? String,
                      let fields = document["fields"] as? [String: Any],
                      let nickname = (fields["nickname"] as? [String: Any])?["stringValue"] as? String,
                      let scoreText = (fields["score"] as? [String: Any])?["integerValue"] as? String,
                      let score = Int(scoreText) else { continue }
                loaded.append(LeaderboardEntry(id: name, nickname: nickname, score: score))
            }
            entries = loaded.sorted { $0.score > $1.score }
        } catch {
            if !Task.isCancelled, (error as? URLError)?.code != .cancelled, !(error is CancellationError) {
                errorMessage = error.localizedDescription
            }
        }
    }

    func fetchAll() async {
        isLoading = true
        errorMessage = nil
        var loaded: [String: [LeaderboardEntry]] = [:]
        for game in ["tetris", "2048", "snake", "mahjong"] {
            await fetch(game: game)
            loaded[game] = entries
        }
        allEntries = loaded
        isLoading = false
    }

    private var freshToken: String?

    private func ensureAuthenticated() async throws -> String {
        if let refreshToken,
           refreshToken.isEmpty == false,
           let refreshed = try? await exchangeRefreshToken(refreshToken) {
            uid = refreshed.uid
            idToken = refreshed.idToken
            self.refreshToken = refreshed.refreshToken
            return refreshed.uid
        }
        if let uid, let idToken, !uid.isEmpty, !idToken.isEmpty { return uid }

        let apiKey = try firebaseAPIKey()
        let url = URL(string: "https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=\(apiKey)")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["returnSecureToken": true])
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = object["idToken"] as? String,
              let userId = object["localId"] as? String,
              let refresh = object["refreshToken"] as? String else {
            throw NSError(domain: "Leaderboard", code: 4, userInfo: [NSLocalizedDescriptionKey: "Не удалось войти в Firebase"])
        }
        idToken = token
        uid = userId
        refreshToken = refresh
        return userId
    }

    private func authorizedRequest(url: URL, method: String) async throws -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let idToken { request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization") }
        return request
    }

    private func firebaseAPIKey() throws -> String {
        guard let apiKey = FirebaseApp.app()?.options.apiKey, !apiKey.isEmpty else {
            throw leaderboardError("Не найден Firebase API key. Добавьте GoogleService-Info.plist в проект.")
        }
        return apiKey
    }

    private func perform(_ request: URLRequest) async throws -> (Data?, URLResponse?) {
        try await URLSession.shared.data(for: request)
    }

    @discardableResult
    private func refreshAccessToken() async throws -> Bool {
        guard let refreshToken else { return false }
        let refreshed = try await exchangeRefreshToken(refreshToken)
        uid = refreshed.uid
        idToken = refreshed.idToken
        self.refreshToken = refreshed.refreshToken
        self.freshToken = refreshed.idToken
        return true
    }

    private func exchangeRefreshToken(_ token: String) async throws -> (uid: String, idToken: String, refreshToken: String) {
        let apiKey = try firebaseAPIKey()
        let url = URL(string: "https://securetoken.googleapis.com/v1/token?key=\(apiKey)")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = "grant_type=refresh_token&refresh_token=\(token.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? token)".data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let userId = object["user_id"] as? String,
              let accessToken = object["access_token"] as? String,
              let refresh = object["refresh_token"] as? String else {
            throw NSError(domain: "Leaderboard", code: 5)
        }
        return (userId, accessToken, refresh)
    }
}

struct AllLeaderboardsView: View {
    @StateObject private var leaderboard = LeaderboardService.shared
    @AppStorage("leaderboardNickname") private var nickname = ""
    @AppStorage("best2048") private var best2048 = 0
    @AppStorage("bestSnake") private var bestSnake = 0
    @AppStorage("bestTetris") private var bestTetris = 0
    @AppStorage("mahjongWins") private var mahjongWins = 0
    @AppStorage("tetrisNickname") private var legacyTetrisNickname = ""
    @State private var selectedGame = "2048"
    @State private var nicknameInput = ""
    @State private var showNickname = false
    @State private var nicknameError: String?
    @State private var syncError: String?

    private let games: [(key: String, title: String)] = [
        ("2048", "2048"),
        ("snake", "Змейка"),
        ("tetris", "Тетрис"),
        ("mahjong", "Маджонг")
    ]

    var body: some View {
        VStack(spacing: 12) {
            Button {
                nicknameInput = nickname
                nicknameError = nil
                showNickname = true
            } label: {
                Text("Никнейм: \(nickname.isEmpty ? "—" : nickname) · Изменить")
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(games, id: \.key) { game in
                        Button {
                            selectedGame = game.key
                        } label: {
                            Text(game.title)
                                .fontWeight(selectedGame == game.key ? .bold : .regular)
                                .foregroundStyle(selectedGame == game.key ? Color.accentColor : Color.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                        }
                    }
                }
            }

            Text(selectedGame == "mahjong" ? "Победы в Маджонге" : "Лучший результат")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let syncError {
                Text(syncError)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if leaderboard.isLoading {
                Spacer()
                ProgressView()
                Spacer()
            } else if let error = leaderboard.errorMessage {
                Spacer()
                Text(error).foregroundStyle(.red)
                Spacer()
            } else if leaderboard.entries.isEmpty {
                Spacer()
                Text("Записей пока нет")
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                List {
                    ForEach(leaderboard.entries) { entry in
                        let rank = (leaderboard.entries.firstIndex(where: { $0.id == entry.id }) ?? 0) + 1
                        HStack {
                            Text("\(rank).")
                                .font(.headline)
                                .foregroundStyle(.tint)
                                .frame(width: 40, alignment: .leading)
                            Text(entry.nickname)
                                .fontWeight(.medium)
                            Spacer()
                            Text("\(entry.score)")
                                .font(.headline)
                        }
                        .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
                    }
                }
                .listStyle(.plain)
            }
        }
        .padding(16)
        .background(Color.appBackground)
        .navigationTitle("Лидеры")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: nickname) {
            await loadSelectedGame()
        }
        .onChange(of: selectedGame) { game in
            Task {
                await leaderboard.fetch(game: game)
            }
        }
        .refreshable {
            await loadSelectedGame()
        }
        .sheet(isPresented: $showNickname) {
            NavigationStack {
                Form {
                    TextField("Никнейм", text: $nicknameInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if let nicknameError {
                        Text(nicknameError).foregroundStyle(.red)
                    }
                }
                .navigationTitle("Введите никнейм")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Сохранить") {
                            let value = nicknameInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !(2...20).contains(value.count) {
                                nicknameError = "Никнейм должен содержать от 2 до 20 символов"
                            } else {
                                nickname = value
                                nicknameError = nil
                                showNickname = false
                            }
                        }
                    }
                }
            }
            .interactiveDismissDisabled()
            .presentationDetents([.height(220)])
        }
        .onAppear {
            if nickname.isEmpty, !legacyTetrisNickname.isEmpty {
                nickname = legacyTetrisNickname
            }
        }
    }

    private func loadSelectedGame() async {
        syncError = nil
        if !nickname.isEmpty {
            do {
                try await syncAllLocalScores(nickname: nickname)
            } catch {
                if !Task.isCancelled, (error as? URLError)?.code != .cancelled, !(error is CancellationError) {
                    syncError = error.localizedDescription
                }
            }
        }
        await leaderboard.fetch(game: selectedGame)
    }

    private func syncAllLocalScores(nickname: String) async throws {
        let scores: [(game: String, score: Int)] = [
            ("2048", best2048),
            ("snake", bestSnake),
            ("tetris", bestTetris),
            ("mahjong", mahjongWins)
        ]
        var failures: [String] = []
        for item in scores where item.score > 0 {
            do {
                try await leaderboard.submit(game: item.game, nickname: nickname, score: item.score)
            } catch {
                failures.append("\(item.game): \(error.localizedDescription)")
            }
        }
        if !failures.isEmpty {
            throw NSError(
                domain: "Leaderboard",
                code: 6,
                userInfo: [NSLocalizedDescriptionKey: failures.joined(separator: "\n")]
            )
        }
    }
}

struct TetrisLeaderboardView: View {
    @StateObject private var leaderboard = LeaderboardService.shared

    var body: some View {
        List {
            if leaderboard.isLoading {
                ProgressView()
            } else if let message = leaderboard.errorMessage {
                Text(message).foregroundStyle(.secondary)
            } else if leaderboard.entries.isEmpty {
                Text("Пока нет рекордов").foregroundStyle(.secondary)
            } else {
                ForEach(leaderboard.entries) { entry in
                    HStack {
                        let rank = (leaderboard.entries.firstIndex(where: { $0.id == entry.id }) ?? 0) + 1
                        Text("\(rank)")
                            .font(.headline.monospacedDigit())
                            .frame(width: 32)
                        Text(entry.nickname)
                        Spacer()
                        Text("\(entry.score)")
                            .font(.headline.monospacedDigit())
                    }
                }
            }
        }
        .navigationTitle("Лидеры Тетриса")
        .task { await leaderboard.fetch(game: "tetris") }
        .refreshable { await leaderboard.fetch(game: "tetris") }
    }
}
