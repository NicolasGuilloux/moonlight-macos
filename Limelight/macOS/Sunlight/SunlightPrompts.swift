//
//  SunlightPrompts.swift
//  Moonlight for macOS
//
//  The questions a provider asks during an operation (feature `prompts`), such as which library a Steam
//  game is installed into. On connect the open prompts are read (GET /v1/prompts), then `prompt.created`
//  and `prompt.closed` keep them up to date. The launcher shows the first one in a sheet; the user answers,
//  cancels the operation, or puts the question off and opens it again from the game's page. The first
//  device to answer wins: a prompt answered elsewhere closes here with a short note, and a 409 on our own
//  answer is handled the same way. Without the feature, nothing happens. Foundation only, so it's unit
//  tested; state changes on the main queue.
//

import Combine
import Foundation

/// Why a prompt closed without this Mac's answer, for a short note.
enum SunlightPromptNote: Equatable {
    /// Another device answered first.
    case answeredElsewhere(String)
    /// Cancelled on another device, so its operation was dropped.
    case cancelledElsewhere(String)
    /// Nobody answered in time, so its operation was dropped.
    case expired(String)
    /// Gone from the server without more detail.
    case closed(String)
}

/// What became of an answer or a cancel.
enum SunlightPromptOutcome: Equatable {
    case done
    /// The prompt had closed meanwhile (409 or 404): it's gone, with a note.
    case closed
    /// The option can't be chosen (disabled, unknown, or refused with 400): the prompt stays open.
    case invalidOption
    /// Not connected to a server with `prompts`, or the prompt isn't open here.
    case unavailable
    /// The request failed: the prompt stays open with the error.
    case failed(String)
}

final class SunlightPrompts: ObservableObject {
    static let feature = "prompts"

    /// The open prompts, oldest first.
    @Published private(set) var open: [SunlightPrompt] = []
    /// The prompt shown in the sheet, if any.
    @Published private(set) var presentedID: String?
    /// The prompt whose answer or cancel is on its way.
    @Published private(set) var busyID: String?
    /// The last error of a prompt's answer or cancel, shown in its sheet.
    @Published private(set) var errors: [String: String] = [:]

    /// A prompt closed without this Mac's answer.
    var onNote: ((SunlightPromptNote) -> Void)?
    /// A prompt arrived through the event stream (to notify the user when the app isn't in front).
    var onCreated: ((SunlightPrompt) -> Void)?

    private(set) var client: SunlightClient?
    /// Prompts put off by the user: not shown again until opened from the game's page.
    private var deferred: Set<String> = []
    /// Prompts this Mac answered or cancelled, whose `prompt.closed` needs no note.
    private var handled: Set<String> = []
    /// Changes when the server changes, so late answers are dropped.
    private var generation = 0

    var isEnabled: Bool {
        client != nil
    }

    var presented: SunlightPrompt? {
        presentedID.flatMap(prompt)
    }

    func prompt(_ id: String) -> SunlightPrompt? {
        open.first { $0.id == id }
    }

    /// The open prompt about a game, or the one its download waits on.
    func prompt(for key: SunlightGameKey, download: SunlightDownload? = nil) -> SunlightPrompt? {
        if let id = download?.promptId, let prompt = prompt(id) {
            return prompt
        }
        return open.first { $0.gameKey == key }
    }

    // MARK: Server

    /// Connected to a server: follows its prompts when it has the feature, and reads the open ones.
    /// Call on the main queue.
    func attach(_ client: SunlightClient, info: SunlightInfo) {
        detach()
        guard info.has(Self.feature) else { return }
        self.client = client
        reload()
    }

    /// Disconnected: forgets every prompt. Call on the main queue.
    func detach() {
        generation += 1
        client = nil
        deferred = []
        handled = []
        busyID = nil
        if !open.isEmpty {
            open = []
        }
        if !errors.isEmpty {
            errors = [:]
        }
        presentedID = nil
    }

    /// Reads the open prompts again, such as after the event stream reconnects.
    func reload() {
        guard let client else { return }
        let generation = generation
        Task { [weak self] in
            guard let list = try? await client.prompts() else { return }
            await MainActor.run { [weak self] in
                guard let self, self.generation == generation else { return }
                self.replaceAll(list)
            }
        }
    }

    /// Waits for `reload()`'s answer, for tests.
    func reloadNow() async {
        guard let client = await MainActor.run(body: { self.client }) else { return }
        let generation = await MainActor.run { self.generation }
        guard let list = try? await client.prompts() else { return }
        await MainActor.run {
            guard self.generation == generation else { return }
            self.replaceAll(list)
        }
    }

    /// The open prompts of GET /v1/prompts or the event stream's snapshot. Call on the main queue.
    func replaceAll(_ list: [SunlightPrompt]) {
        guard isEnabled else { return }
        let list = list.filter(\.isOpen).sorted { ($0.createdAt?.date ?? .distantPast) < ($1.createdAt?.date ?? .distantPast) }
        let ids = Set(list.map(\.id))
        deferred.formIntersection(ids)
        errors = errors.filter { ids.contains($0.key) }
        if list != open {
            open = list
        }
        updatePresented()
    }

    // MARK: Events

    /// `prompt.created`. Call on the main queue.
    func received(_ prompt: SunlightPrompt) {
        guard isEnabled, prompt.isOpen, !handled.contains(prompt.id) else { return }
        let isNew = self.prompt(prompt.id) == nil
        if let index = open.firstIndex(where: { $0.id == prompt.id }) {
            open[index] = prompt
        } else {
            open.append(prompt)
        }
        updatePresented()
        if isNew {
            onCreated?(prompt)
        }
    }

    /// `prompt.closed`: here or on another device. Call on the main queue.
    func closed(_ closure: SunlightPromptClosure) {
        guard isEnabled, let prompt = prompt(closure.id) else { return }
        remove(closure.id)
        if !handled.contains(closure.id) {
            onNote?(Self.note(state: closure.state, title: prompt.title))
        }
    }

    // MARK: Sheet

    /// Shows a prompt again, from the game's page or download.
    func present(_ id: String) {
        guard prompt(id) != nil else { return }
        deferred.remove(id)
        presentedID = id
    }

    /// Puts the shown prompt off: its operation keeps waiting, and the next prompt is shown.
    func later() {
        guard let id = presentedID else { return }
        deferred.insert(id)
        presentedID = nil
        updatePresented()
    }

    // MARK: Answers

    /// Answers with an option. A disabled or unknown option isn't sent.
    @discardableResult
    func answer(_ id: String, option: String) async -> SunlightPromptOutcome {
        enum Start { case go(Request), invalid, unavailable }
        let start: Start = await MainActor.run {
            guard let prompt = self.prompt(id) else { return .unavailable }
            guard let choice = prompt.option(option), !choice.isDisabled else { return .invalid }
            return self.begin(prompt).map(Start.go) ?? .unavailable
        }
        switch start {
        case .unavailable:
            return .unavailable
        case .invalid:
            return .invalidOption
        case .go(let request):
            do {
                try await request.client.answerPrompt(id, option: option)
                return await finish(request, outcome: .done)
            } catch {
                return await failed(request, error: error)
            }
        }
    }

    /// Cancels the prompt, which aborts the operation that asked (an install request is dropped).
    @discardableResult
    func cancel(_ id: String) async -> SunlightPromptOutcome {
        let start: Request? = await MainActor.run {
            self.prompt(id).flatMap(self.begin)
        }
        guard let request = start else { return .unavailable }
        do {
            try await request.client.cancelPrompt(id)
            return await finish(request, outcome: .done)
        } catch {
            return await failed(request, error: error)
        }
    }

    /// An answer or cancel on its way.
    private struct Request {
        let id: String
        let title: String
        let client: SunlightClient
        let generation: Int
    }

    /// Marks the prompt busy, unless another request is on its way. On the main queue.
    private func begin(_ prompt: SunlightPrompt) -> Request? {
        guard let client, busyID == nil else { return nil }
        handled.insert(prompt.id)
        busyID = prompt.id
        errors[prompt.id] = nil
        return Request(id: prompt.id, title: prompt.title, client: client, generation: generation)
    }

    private func finish(_ request: Request, outcome: SunlightPromptOutcome) async -> SunlightPromptOutcome {
        await MainActor.run {
            guard self.generation == request.generation else { return }
            self.busyID = nil
            self.remove(request.id)
        }
        return outcome
    }

    private func failed(_ request: Request, error: Error) async -> SunlightPromptOutcome {
        let id = request.id
        let sunlightError = error as? SunlightError
        switch (sunlightError?.status, sunlightError?.code) {
        case (409, _), (_, "prompt_closed"), (404, _), (_, "prompt_not_found"):
            // Answered on another device first, cancelled, or expired: say which when the server still knows.
            // Noted even when its prompt.closed already removed it, since that close wasn't this Mac's.
            let closed = try? await request.client.prompt(id)
            await MainActor.run {
                guard self.generation == request.generation else { return }
                self.busyID = nil
                self.remove(id)
                self.onNote?(Self.note(state: closed?.state, title: request.title))
            }
            return .closed
        case (400, _), (_, "invalid_option"):
            // The option can no longer be chosen (the disk filled up, say): read the prompt again.
            let fresh = try? await request.client.prompt(id)
            await MainActor.run {
                guard self.generation == request.generation else { return }
                self.busyID = nil
                self.handled.remove(id)
                self.errors[id] = sunlightError?.errorDescription ?? error.localizedDescription
                if let fresh, fresh.isOpen, let index = self.open.firstIndex(where: { $0.id == id }) {
                    self.open[index] = fresh
                }
            }
            return .invalidOption
        default:
            let message = error.localizedDescription
            await MainActor.run {
                guard self.generation == request.generation else { return }
                self.busyID = nil
                self.handled.remove(id)
                self.errors[id] = message
            }
            return .failed(message)
        }
    }

    // MARK: Helpers

    private func remove(_ id: String) {
        open.removeAll { $0.id == id }
        deferred.remove(id)
        errors[id] = nil
        if presentedID == id {
            presentedID = nil
        }
        updatePresented()
    }

    /// Shows the oldest open prompt that wasn't put off, when none is shown.
    private func updatePresented() {
        if let id = presentedID, prompt(id) != nil {
            return
        }
        presentedID = open.first { !deferred.contains($0.id) }?.id
    }

    private static func note(state: String?, title: String) -> SunlightPromptNote {
        switch state {
        case "answered": return .answeredElsewhere(title)
        case "cancelled": return .cancelledElsewhere(title)
        case "expired": return .expired(title)
        default: return .closed(title)
        }
    }
}
