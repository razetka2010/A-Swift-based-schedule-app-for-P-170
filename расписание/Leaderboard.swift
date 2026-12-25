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

    func submit(
        game: String = "tetris",
        nickname: String,
        score: Int,
        isNewRecord: Bool = false
    ) async throws {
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
        if isNewRecord {
            clearDeleted(game: game, uid: uid)
            try await clearServerDeleted(game: game, uid: uid)
        } else {
            guard !isDeleted(game: game, uid: uid) else { return }
            let serverDeleted = await isServerDeleted(game: game, uid: uid)
            guard !serverDeleted else {
                markDeleted(game: game, uid: uid)
                return
            }
        }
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

    func reset(entry: LeaderboardEntry, game: String) async throws {
        try await setScore(entry: entry, game: game, score: 0)
        markDeleted(game: game, uid: entry.id.components(separatedBy: "/").last ?? entry.id)
    }

    func setScore(entry: LeaderboardEntry, game: String, score: Int) async throws {
        guard ["2048", "snake", "mahjong", "tetris"].contains(game) else {
            throw leaderboardError("Неизвестная игра")
        }
        guard (0...2_147_483_647).contains(score) else { throw leaderboardError("Некорректный счёт") }
        let path = entry.id.hasPrefix("projects/") ? entry.id : "projects/\(projectId)/databases/(default)/documents/leaderboards/\(game)/scores/\(entry.id)"
        guard let url = URL(string: "https://firestore.googleapis.com/v1/\(path)") else {
            throw leaderboardError("Неверный адрес записи")
        }
        var request = try await authorizedRequest(url: url, method: "PATCH")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["fields": ["score": ["integerValue": String(score)]]])
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "updateMask.fieldPaths", value: "score")]
        request.url = components.url
        var (data, response) = try await perform(request)
        if let http = response as? HTTPURLResponse, http.statusCode == 401,
           let refreshed = try? await refreshAccessToken(), refreshed {
            request = try await authorizedRequest(url: components.url!, method: "PATCH")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["fields": ["score": ["integerValue": String(score)]]])
            (data, response) = try await perform(request)
        }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw firebaseError(data: data, response: response, fallback: "Не удалось обнулить пользователя")
        }
        if score == 0 {
            markDeleted(game: game, uid: entry.id.components(separatedBy: "/").last ?? entry.id)
            try? await markServerDeleted(game: game, uid: entry.id.components(separatedBy: "/").last ?? entry.id)
        } else {
            clearDeleted(game: game, uid: entry.id.components(separatedBy: "/").last ?? entry.id)
            try? await clearServerDeleted(game: game, uid: entry.id.components(separatedBy: "/").last ?? entry.id)
        }
    }

    func deleteEntry(_ entry: LeaderboardEntry, game: String) async throws {
        guard ["2048", "snake", "mahjong", "tetris"].contains(game) else {
            throw leaderboardError("Неизвестная игра")
        }
        let documentName = entry.id.hasPrefix("projects/")
            ? entry.id
            : "projects/\(projectId)/databases/(default)/documents/leaderboards/\(game)/scores/\(entry.id)"
        let commitURL = URL(string: "https://firestore.googleapis.com/v1/projects/\(projectId)/databases/(default)/documents:commit")!
        let body: [String: Any] = [
            "writes": [[
                "delete": documentName
            ]]
        ]
        var request = try await authorizedRequest(url: commitURL, method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        var (data, response) = try await perform(request)
        if let http = response as? HTTPURLResponse, http.statusCode == 401,
           let refreshed = try? await refreshAccessToken(), refreshed {
            request = try await authorizedRequest(url: commitURL, method: "POST")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            (data, response) = try await perform(request)
        }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw firebaseError(data: data, response: response, fallback: "Не удалось удалить запись")
        }
        markDeleted(game: game, uid: entry.id.components(separatedBy: "/").last ?? entry.id)
        try? await markServerDeleted(game: game, uid: entry.id.components(separatedBy: "/").last ?? entry.id)
    }

    private func deletionKey(game: String, uid: String) -> String {
        "deletedLeaderboard:\(game):\(uid)"
    }

    private func isDeleted(game: String, uid: String) -> Bool {
        userDefaults.bool(forKey: deletionKey(game: game, uid: uid))
    }

    private func markDeleted(game: String, uid: String) {
        userDefaults.set(true, forKey: deletionKey(game: game, uid: uid))
    }

    private func clearDeleted(game: String, uid: String) {
        userDefaults.removeObject(forKey: deletionKey(game: game, uid: uid))
    }

    private func isServerDeleted(game: String, uid: String) async -> Bool {
        let name = "projects/\(projectId)/databases/(default)/documents/leaderboards/\(game)/deletedScores/\(uid)"
        guard let url = URL(string: "https://firestore.googleapis.com/v1/\(name)") else { return false }
        do {
            let request = try await authorizedRequest(url: url, method: "GET")
            let (data, response) = try await perform(request)
            if let http = response as? HTTPURLResponse, http.statusCode == 200 {
                return data != nil
            }
        } catch {}
        return false
    }

    private func markServerDeleted(game: String, uid: String) async throws {
        let name = "projects/\(projectId)/databases/(default)/documents/leaderboards/\(game)/deletedScores/\(uid)"
        guard let url = URL(string: "https://firestore.googleapis.com/v1/\(name)") else {
            throw leaderboardError("Неверный адрес метки удаления")
        }
        var request = try await authorizedRequest(url: url, method: "PATCH")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "fields": [
                "uid": ["stringValue": uid],
                "game": ["stringValue": game]
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await perform(request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw firebaseError(data: data, response: response, fallback: "Не удалось сохранить метку удаления")
        }
    }

    private func clearServerDeleted(game: String, uid: String) async throws {
        let name = "projects/\(projectId)/databases/(default)/documents/leaderboards/\(game)/deletedScores/\(uid)"
        guard let url = URL(string: "https://firestore.googleapis.com/v1/\(name)") else {
            throw leaderboardError("Неверный адрес метки удаления")
        }
        var request = try await authorizedRequest(url: url, method: "DELETE")
        let (data, response) = try await perform(request)
        if let http = response as? HTTPURLResponse, http.statusCode == 404 { return }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw firebaseError(data: data, response: response, fallback: "Не удалось снять метку удаления")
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

private struct LeaderboardActionButton: View {
    let icon: String
    let title: String
    let value: String
    let actionTitle: String
    let action: () -> Void
    var isActive = false
    var isDestructive = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(isActive ? Color.white : Color.accentColor)
                    .frame(width: 36, height: 36)
                    .background(
                        (isActive ? Color.accentColor : Color.accentColor.opacity(0.12)),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(value)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isDestructive ? Color.red : Color.primary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Text(actionTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isDestructive ? Color.red : Color.accentColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        (isDestructive ? Color.red.opacity(0.10) : Color.accentColor.opacity(0.12)),
                        in: Capsule()
                    )
            }
            .frame(maxWidth: .infinity)
            .padding(12)
            .background(Color.appCard)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06))
            )
        }
        .buttonStyle(.plain)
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
    @State private var playerToReset: LeaderboardEntry?
    @State private var playerToEdit: LeaderboardEntry?
    @State private var scoreInput = ""
    @State private var showAdminLogin = false
    @State private var adminPassword = ""
    @State private var isAdmin = false
    @State private var playerToDelete: LeaderboardEntry?

    private let games: [(key: String, title: String)] = [
        ("2048", "2048"),
        ("snake", "Змейка"),
        ("tetris", "Тетрис"),
        ("mahjong", "Маджонг")
    ]

    var body: some View {
        VStack(spacing: 12) {
            LeaderboardActionButton(
                icon: "person.crop.circle.fill",
                title: "Никнейм",
                value: nickname.isEmpty ? "Не задан" : nickname,
                actionTitle: "Изменить",
                action: {
                    nicknameInput = nickname
                    nicknameError = nil
                    showNickname = true
                }
            )

            LeaderboardActionButton(
                icon: isAdmin ? "checkmark.shield.fill" : "lock.shield",
                title: "Администратор",
                value: isAdmin ? "Вход выполнен" : "Не авторизован",
                actionTitle: isAdmin ? "Выйти" : "Войти",
                action: {
                    if isAdmin {
                        isAdmin = false
                    } else {
                        showAdminLogin = true
                    }
                },
                isActive: isAdmin,
                isDestructive: isAdmin
            )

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
                        .contentShape(Rectangle())
                        .contextMenu {
                            if isAdmin {
                                Button("Изменить счёт") {
                                    playerToEdit = entry
                                    scoreInput = String(entry.score)
                                }
                                Button("Удалить из таблицы", role: .destructive) {
                                    playerToDelete = entry
                                }
                                Button("Обнулить пользователя", role: .destructive) {
                                    playerToReset = entry
                                }
                            }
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
        .alert("Вход администратора", isPresented: $showAdminLogin) {
            SecureField("Пароль", text: $adminPassword)
            Button("Войти") {
                Task {
                    do {
                        try await APIService.shared.adminLogin(password: adminPassword)
                        isAdmin = true
                        syncError = nil
                    } catch { syncError = error.localizedDescription }
                    adminPassword = ""
                }
            }
            Button("Отмена", role: .cancel) { adminPassword = "" }
        }
        .confirmationDialog("Удалить \(playerToDelete?.nickname ?? "") из таблицы \(selectedGame)?", isPresented: Binding(get: { playerToDelete != nil }, set: { if !$0 { playerToDelete = nil } }), titleVisibility: .visible) {
            Button("Удалить запись", role: .destructive) {
                guard let entry = playerToDelete else { return }
                Task {
                    do {
                        try await APIService.shared.adminDeleteScore(
                            game: selectedGame,
                            uid: entry.id.components(separatedBy: "/").last ?? entry.id
                        )
                        await leaderboard.fetch(game: selectedGame)
                    } catch { syncError = error.localizedDescription }
                    playerToDelete = nil
                }
            }
            Button("Отмена", role: .cancel) { playerToDelete = nil }
        }
        .confirmationDialog(
            "Обнулить счёт пользователя \(playerToReset?.nickname ?? "") в игре \(selectedGame)?",
            isPresented: Binding(get: { playerToReset != nil }, set: { if !$0 { playerToReset = nil } }),
            titleVisibility: .visible
        ) {
            Button("Обнулить", role: .destructive) {
                guard let entry = playerToReset else { return }
                Task {
                    do {
                        try await APIService.shared.adminSetScore(
                            game: selectedGame,
                            uid: entry.id.components(separatedBy: "/").last ?? entry.id,
                            score: 0
                        )
                        await leaderboard.fetch(game: selectedGame)
                    } catch {
                        syncError = error.localizedDescription
                    }
                    playerToReset = nil
                }
            }
            Button("Отмена", role: .cancel) { playerToReset = nil }
        }
        .alert("Счёт: \(playerToEdit?.nickname ?? "")", isPresented: Binding(get: { playerToEdit != nil }, set: { if !$0 { playerToEdit = nil } })) {
            TextField("Новое значение", text: $scoreInput).keyboardType(.numberPad)
            Button("Сохранить") {
                guard let entry = playerToEdit, let value = Int(scoreInput) else {
                    syncError = "Введите целое число от 0 до 2147483647"
                    playerToEdit = nil
                    return
                }
                Task {
                    do {
                        try await APIService.shared.adminSetScore(
                            game: selectedGame,
                            uid: entry.id.components(separatedBy: "/").last ?? entry.id,
                            score: value
                        )
                        await leaderboard.fetch(game: selectedGame)
                    } catch { syncError = error.localizedDescription }
                    playerToEdit = nil
                }
            }
            Button("Отмена", role: .cancel) { playerToEdit = nil }
        } message: {
            Text("Введите целое значение от 0 до 2147483647.")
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
