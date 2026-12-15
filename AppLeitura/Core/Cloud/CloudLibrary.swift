import CloudKit
import Foundation
import Observation
import UIKit

@Observable final class CloudLibrary {
    private(set) var catalog: [CloudBook] = []
    private(set) var busy = false
    private(set) var checking = false
    private(set) var message: String?
    private(set) var lastSync: Date?
    private(set) var automatic: Bool
    private let backend: (any CloudBackend)?
    private let defaults: UserDefaults
    private(set) var account: String?
    let scores = ClubScores()
    private var syncedProfile: ReaderProfile?
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var flush: Task<Void, Never>?
    private var backgroundID = UIBackgroundTaskIdentifier.invalid
    private var processedRevision: Int?
    private var generation = 0
    private var nextAttempt = Date.distantPast
    private var cache: [UUID: (tag: String, fingerprint: Int)] = [:]
    private var retryDelay = 5.0
    var connected: Bool { account != nil }
    var configured: Bool { backend != nil }

    enum Action {
        case list, sync(UUID), download(String), remove(String), reconcile
    }

    init(backend: (any CloudBackend)? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        automatic = defaults.object(forKey: "cloud.automatic") as? Bool ?? true
        let identifier = Bundle.main.object(forInfoDictionaryKey: "CloudContainer") as? String
        if let backend { self.backend = backend }
        else if let identifier, identifier.hasPrefix("iCloud.") { self.backend = PrivateCloud(identifier: identifier) }
        else { self.backend = nil }
    }

    func setAutomatic(_ enabled: Bool) {
        automatic = enabled
        defaults.set(enabled, forKey: "cloud.automatic")
        if enabled, let account { defaults.set(account, forKey: "cloud.owner") }
        nextAttempt = .distantPast
        message = nil
    }

    func start(store: LibraryStore) {
        guard configured, worker == nil else { return }
        endFlush()
        worker = Task { await observe(store: store) }
    }

    func pause() {
        worker?.cancel()
        worker = nil
    }

    // Ao trocar de aparelho, tente concluir as últimas gravações antes da suspensão.
    // A próxima abertura sempre compara os dados novamente, mesmo se o prazo expirar.
    func enterBackground(store: LibraryStore) {
        pause()
        guard automatic, connected, flush == nil, nextAttempt <= .now else { return }
        backgroundID = UIApplication.shared.beginBackgroundTask(withName: "Salvar leitura") { [weak self] in
            self?.endFlush()
        }
        guard backgroundID != .invalid else { return }
        let token = backgroundID
        flush = Task {
            defer { if token == backgroundID { endFlush() } }
            await Task.yield()
            while busy || store.importing {
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            }
            guard !Task.isCancelled, processedRevision != store.revision else { return }
            await run(.reconcile, store: store, refreshCatalog: false)
        }
    }

    private func endFlush() {
        flush?.cancel()
        flush = nil
        if backgroundID != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundID)
            backgroundID = .invalid
        }
    }

    func disconnect() {
        pause()
        endFlush()
        processedRevision = nil
        generation &+= 1
        account = nil
        scores.reset()
        syncedProfile = nil
        cache.removeAll()
        catalog.removeAll()
        checking = false
        message = nil
        lastSync = nil
        nextAttempt = .distantPast
    }

    func connect() async {
        guard let backend, !checking, !connected else { return }
        let revision = generation
        checking = true
        defer { if revision == generation { checking = false } }
        do {
            let id = try await backend.accountID()
            guard revision == generation, !Task.isCancelled else { return }
            account = id
            message = nil
            if let previous = defaults.string(forKey: "cloud.owner"), previous != id {
                setAutomatic(false)
                message = "A conta do iCloud mudou. Ative a sincronização para compartilhar esta biblioteca com a nova conta."
            } else if automatic {
                defaults.set(id, forKey: "cloud.owner")
            }
        } catch {
            if revision == generation { message = "iCloud indisponível. Os dados locais serão mantidos." }
        }
    }

    // O índice SwiftData é a fonte persistente. Uma nova execução reconcilia
    // inclusive alterações salvas antes de uma interrupção ou enquanto offline.
    private func observe(store: LibraryStore) async {
        var wasEnabled = false
        var nextCatalog = Date.distantPast
        while !Task.isCancelled {
            if !connected {
                await connect()
                nextCatalog = .distantPast
            }
            if !automatic { wasEnabled = false }
            if connected, automatic, !busy, Date.now >= nextAttempt, !store.importing {
                if !wasEnabled { nextCatalog = .distantPast }
                wasEnabled = true
                let current = store.revision
                let refresh = Date.now >= nextCatalog
                if refresh || processedRevision != current {
                    await run(.reconcile, store: store, refreshCatalog: refresh)
                    if nextAttempt > .now { nextCatalog = nextAttempt }
                    else if refresh { nextCatalog = Date.now.addingTimeInterval(45) }
                }
            }
            if connected, !Task.isCancelled {
                await scores.update(store: store, account: account, now: .now) { member, minutes, now in
                    try await ClubService(account: member.account).publish(member.club.id,
                        alias: member.alias, minutes: minutes, now: now)
                }
            }
            do { try await Task.sleep(for: .seconds(connected ? 3 : 20)) }
            catch { return }
        }
    }

    private func validate(_ revision: Int) throws {
        guard generation == revision, connected, !Task.isCancelled else { throw CancellationError() }
    }

    private func receipt(_ digest: String) -> String {
        "cloud.seen.\(account ?? "").\(digest)"
    }

    func run(_ action: Action, store: LibraryStore, refreshCatalog: Bool = true) async {
        guard let backend, let account, !busy else { return }
        let revision = generation
        busy = true
        defer { busy = false }
        do {
            let current = try await backend.accountID()
            try validate(revision)
            guard current == account else {
                disconnect()
                setAutomatic(false)
                start(store: store)
                message = "A conta do iCloud mudou. Reconecte antes de sincronizar."
                return
            }
            switch action {
            case .list:
                let items = try await backend.catalog()
                try validate(revision)
                catalog = items
            case .sync(let id):
                try await sync(id, store: store, backend: backend, revision: revision, force: true)
            case .download(let digest):
                try await download(digest, store: store, backend: backend, revision: revision, force: true)
            case .remove(let digest):
                try await backend.remove(digest)
                try validate(revision)
                defaults.set(true, forKey: receipt(digest))
                catalog.removeAll { $0.id == digest }
            case .reconcile:
                let currentRevision = store.revision
                try await reconcile(store, backend, revision, refreshCatalog)
                try validate(revision)
                processedRevision = currentRevision
                if refreshCatalog { lastSync = .now }
                nextAttempt = .distantPast
                retryDelay = 5
            }
            message = nil
        } catch is CancellationError {
            return
        } catch {
            guard generation == revision else { return }
            let suggested = (error as? CKError)?.retryAfterSeconds ?? 0
            nextAttempt = Date.now.addingTimeInterval(max(suggested, retryDelay))
            retryDelay = min(120, retryDelay * 2)
            message = "Sincronização pendente. \(error.localizedDescription)" +
                (automatic ? " O app tentará novamente." : "")
        }
    }

    private func reconcile(_ store: LibraryStore, _ backend: any CloudBackend,
                           _ revision: Int, _ refresh: Bool) async throws {
        var failure: Error?
        if refresh {
            do {
                let items = try await backend.catalog()
                try validate(revision)
                catalog = items
            } catch {
                // O primeiro upload pode criar o tipo ainda ausente no ambiente de desenvolvimento.
                try validate(revision)
                if Self.shouldPause(error) { throw error }
                failure = error
            }
        }
        let ids = store.volumes.filter { !$0.pendingRemoval }.map(\.id)
        for id in ids {
            try validate(revision)
            do {
                try await sync(id, store: store, backend: backend, revision: revision, force: false)
            } catch {
                try validate(revision)
                if Self.shouldPause(error) { throw error }
                failure = error
            }
        }
        let existing = Set(store.volumes.compactMap(\.digest))
        for item in catalog where refresh && !existing.contains(item.id) && !store.excluded(item.id) {
            try validate(revision)
            do {
                try await download(item.id, store: store, backend: backend, revision: revision, force: false)
            } catch {
                try validate(revision)
                if Self.shouldPause(error) { throw error }
                failure = error
            }
        }
        try validate(revision)
        let local = store.profile.scoped(to: account)
        if refresh || syncedProfile != local {
            let result = try await backend.reconcileProfile(local)
            try validate(revision)
            store.applyProfile(result)
            syncedProfile = result
        }
        if let failure { throw failure }
    }

    private static func shouldPause(_ error: Error) -> Bool {
        guard let error = error as? CKError else { return false }
        return [.networkFailure, .networkUnavailable, .notAuthenticated, .serviceUnavailable,
                .requestRateLimited, .quotaExceeded].contains(error.code)
    }

    private func download(_ digest: String, store: LibraryStore, backend: any CloudBackend,
                          revision: Int, force: Bool) async throws {
        guard let copy = try await backend.fetch(digest, includeFile: true),
              let file = copy.file, try await BookFiles().hashIfPresent(at: file) == digest else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try validate(revision)
        try copy.state.validate()
        if !force && store.excluded(digest) { return }
        let books = store.books
        let result = try await EPUBReader().importBook(from: file, library: books) { next in
            try self.validate(revision)
            guard !store.importing, books == store.books else { throw LibraryError.changedIndex }
            try store.update(next)
        }
        try validate(revision)
        let id: UUID
        switch result {
        case .added(let loaded): id = loaded.book.id
        case .duplicate(let book): id = book.id
        }
        guard let row = store.volume(id) else { throw LibraryError.changedIndex }
        try store.apply(copy.state, to: row)
        defaults.set(true, forKey: receipt(digest))
        store.allowDownload(digest)
    }

    private func sync(_ id: UUID, store: LibraryStore, backend: any CloudBackend,
                      revision: Int, force: Bool) async throws {
        guard let row = store.volume(id), !row.pendingRemoval else { return }
        if row.digest == nil {
            guard let digest = try await BookFiles().hashIfPresent(at: row.book.file) else {
                throw CocoaError(.fileReadNoSuchFile)
            }
            try validate(revision)
            guard store.volume(id) === row, !row.pendingRemoval else { return }
            row.digest = digest
            try store.save(notify: false)
        }
        guard let digest = row.digest else { return }
        let listed = catalog.first { $0.id == digest }
        if !force, let tag = listed?.tag, let old = cache[id], old.tag == tag,
           old.fingerprint == (try store.snapshot(row)).hashValue { return }

        for attempt in 0...2 {
            let remote = try await backend.fetch(digest, includeFile: false)
            try validate(revision)
            guard store.volume(id) === row, !row.pendingRemoval else { return }
            if remote == nil {
                // Uma exclusão remota não deve apagar o livro local nem recriá-lo sozinha.
                if !force && defaults.bool(forKey: receipt(digest)) { return }
                guard try await BookFiles().hashIfPresent(at: row.book.file) == digest else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                try validate(revision)
                guard store.volume(id) === row, !row.pendingRemoval else { return }
            }
            let local = try store.snapshot(row)
            var merged = local
            if let remote { try merged.merge(remote.state) }
            var previous = remote?.state
            previous?.normalize()
            var summary = listed
            if previous != merged || remote?.needsMigration == true {
                do {
                    summary = try await backend.save(merged, book: row.book, digest: digest, previous: remote)
                } catch let conflict as CKError where conflict.code == .serverRecordChanged && attempt < 2 {
                    try validate(revision)
                    continue
                }
                try validate(revision)
                if let summary {
                    catalog.removeAll { $0.id == digest }
                    catalog.append(summary)
                }
            }
            defaults.set(true, forKey: receipt(digest))
            guard store.volume(id) === row, !row.pendingRemoval else { return }
            if merged != local {
                // O navegador em uso continua na página atual até fechar o livro.
                guard !store.activeReaders.contains(id) else { cache[id] = nil; return }
                try store.apply(merged, to: row)
            }
            if let tag = summary?.tag { cache[id] = (tag, merged.hashValue) }
            return
        }
    }
}
