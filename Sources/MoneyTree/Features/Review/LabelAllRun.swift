import Combine
import Foundation
import MoneyCore

/// One go at labelling every merchant: the list, the model's answers as they come, and what Apply did.
/// Held in memory only, and dropped on locking.
@MainActor final class LabelAllRun: ObservableObject {
    @Published private(set) var list: LabelList?
    @Published private(set) var preparing = false
    /// The model is still being asked.
    @Published private(set) var running = false
    @Published private(set) var asked = 0
    @Published private(set) var toAsk = 0
    /// The model is off or not on this Mac.
    @Published private(set) var withoutModel = false
    @Published private var applied: (outcome: LabelOutcome, source: () -> Derived?)?
    private var task: Task<Void, Never>?
    private var lock: AnyCancellable?

    /// What Apply did, for as long as the data is still as it left it.
    func outcome(_ store: Store) -> LabelOutcome? {
        guard let applied, applied.source() === store.derived else { return nil }
        return applied.outcome
    }

    func start(_ store: Store, model: any LocalModel) {
        drop()
        guard store.phase == .open else { return }
        watchLock(store)
        preparing = true
        withoutModel = store.data.modelIsOff || !model.isAvailable
        let asking = !withoutModel
        // A copy of a value that nothing changes, so another thread can have it.
        nonisolated(unsafe) let data = store.data
        task = Task { [weak self] in
            let plan = await Task.detached(priority: .userInitiated) { data.labelPlan(asking: asking) }.value
            guard !Task.isCancelled else { return }
            self?.begin(plan)
            for (id, question) in plan.questions {
                guard !Task.isCancelled, !store.data.modelIsOff, let list = self?.list else { break }
                if list.needsAnswer(id) {
                    let label = await question.label(from: model)
                    // Stopped or locked while the model was thinking: the answer is not used.
                    guard !Task.isCancelled else { return }
                    self?.list?.answer(label, for: id)
                }
                self?.asked += 1
            }
            guard !Task.isCancelled else { return }
            self?.finish()
        }
    }

    private func watchLock(_ store: Store) {
        lock = store.$lockCount.dropFirst().sink { [weak self] _ in MainActor.assumeIsolated { self?.drop() } }
    }

    private func begin(_ plan: LabelPlan) {
        list = plan.list
        preparing = false
        toAsk = plan.questions.count
        running = toAsk > 0
    }

    private func finish() {
        running = false
        preparing = false
        list?.moveEmptyToEnd()
    }

    /// No further answer is used, and the list stays.
    func stop() {
        task?.cancel()
        task = nil
        finish()
    }

    /// Forgets everything, as on leaving the screen and on locking.
    func drop() {
        task?.cancel()
        task = nil
        list = nil
        applied = nil
        preparing = false
        running = false
        asked = 0
        toAsk = 0
    }

    func edit(_ change: (inout LabelList) -> Void) {
        guard var new = list else { return }
        change(&new)
        list = new
    }

    func apply(_ store: Store) {
        guard let list, store.phase == .open else { return }
        task?.cancel()
        task = nil
        let outcome = store.applyLabels(list)
        self.list = nil
        preparing = false
        running = false
        applied = (outcome, { [weak source = store.derived] in source })
    }

    /// For the pictures: a list made beforehand.
    func show(_ prepared: LabelList, _ store: Store) {
        drop()
        watchLock(store)
        list = prepared
    }
}
