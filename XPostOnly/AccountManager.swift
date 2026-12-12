import Foundation
import WebKit

// MARK: - アカウント

struct Account: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    /// nil は WKWebsiteDataStore.default()（旧バージョンからの引き継ぎ用）
    var storeIdentifier: String?

    init(id: UUID = UUID(), name: String, storeIdentifier: String?) {
        self.id = id
        self.name = name
        self.storeIdentifier = storeIdentifier
    }
}

// MARK: - アカウント管理

@MainActor
final class AccountManager: ObservableObject {
    @Published private(set) var accounts: [Account]
    @Published private(set) var activeAccount: Account
    @Published private(set) var controller: PosterWebController

    private static let accountsKey = "xpostonly.accounts.v1"
    private static let activeAccountKey = "xpostonly.activeAccount.v1"

    init() {
        var loaded = Self.loadAccounts()
        if loaded.isEmpty {
            // 旧バージョンの WKWebsiteDataStore.default() のログインをそのまま引き継ぐ
            loaded = [Account(name: "アカウント 1", storeIdentifier: nil)]
        }

        let storedActive = UserDefaults.standard.string(forKey: Self.activeAccountKey)
            .flatMap(UUID.init(uuidString:))
        let active = loaded.first(where: { $0.id == storedActive }) ?? loaded[0]

        accounts = loaded
        activeAccount = active
        controller = PosterWebController(dataStore: Self.dataStore(for: active))

        save()
    }

    // MARK: - 操作

    var activeIndex: Int {
        accounts.firstIndex(where: { $0.id == activeAccount.id }) ?? 0
    }

    /// アカウントを切り替える（Cookie が独立しているため、ログイン状態も切り替わる）
    func select(_ account: Account) {
        guard account.id != activeAccount.id,
              let target = accounts.first(where: { $0.id == account.id }) else { return }
        activeAccount = target
        controller = PosterWebController(dataStore: Self.dataStore(for: target))
        save()
    }

    /// 新しいアカウント枠を追加して、そのアカウントに切り替える
    @discardableResult
    func addAccount() -> Account {
        let account = Account(name: nextDefaultName(), storeIdentifier: UUID().uuidString)
        accounts.append(account)
        activeAccount = account
        controller = PosterWebController(dataStore: Self.dataStore(for: account))
        save()
        return account
    }

    func rename(_ account: Account, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = accounts.firstIndex(where: { $0.id == account.id }) else { return }
        accounts[index].name = trimmed
        if activeAccount.id == accounts[index].id {
            activeAccount = accounts[index]
        }
        save()
    }

    /// アカウントを削除する。Cookie などの保存データも消去する
    func delete(_ account: Account) {
        guard let index = accounts.firstIndex(where: { $0.id == account.id }) else { return }
        let wasActive = account.id == activeAccount.id

        accounts.remove(at: index)

        if accounts.isEmpty {
            let fresh = Account(name: "アカウント 1", storeIdentifier: UUID().uuidString)
            accounts = [fresh]
            activeAccount = fresh
            controller = PosterWebController(dataStore: Self.dataStore(for: fresh))
        } else if wasActive {
            let next = accounts[min(index, accounts.count - 1)]
            activeAccount = next
            controller = PosterWebController(dataStore: Self.dataStore(for: next))
        }

        save()
        scheduleDataRemoval(for: account)
    }

    // MARK: - 永続化

    private func save() {
        let defaults = UserDefaults.standard
        if let data = try? JSONEncoder().encode(accounts) {
            defaults.set(data, forKey: Self.accountsKey)
        }
        defaults.set(activeAccount.id.uuidString, forKey: Self.activeAccountKey)
    }

    private static func loadAccounts() -> [Account] {
        guard let data = UserDefaults.standard.data(forKey: accountsKey),
              let accounts = try? JSONDecoder().decode([Account].self, from: data),
              !accounts.isEmpty else { return [] }
        return accounts
    }

    private func nextDefaultName() -> String {
        let names = Set(accounts.map(\.name))
        var number = 1
        while names.contains("アカウント \(number)") { number += 1 }
        return "アカウント \(number)"
    }

    // MARK: - データストア

    private static func dataStore(for account: Account) -> WKWebsiteDataStore {
        if let raw = account.storeIdentifier,
           let identifier = UUID(uuidString: raw) {
            return WKWebsiteDataStore(forIdentifier: identifier)
        }
        return .default()
    }

    private func scheduleDataRemoval(for account: Account) {
        // 使用中だった WKWebView の解放を待ってからデータを削除する
        Task { @MainActor [account] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            Self.removeData(for: account)
        }
    }

    private static func removeData(for account: Account) {
        if let raw = account.storeIdentifier, let identifier = UUID(uuidString: raw) {
            WKWebsiteDataStore.remove(forIdentifier: identifier) { _ in }
        } else {
            let store = WKWebsiteDataStore.default()
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                             modifiedSince: .distantPast) { }
        }
    }
}