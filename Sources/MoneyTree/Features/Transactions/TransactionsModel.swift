import Foundation
import MoneyCore

extension Store {
    func setCategory(_ ids: Set<UUID>, _ category: UUID?, always: Bool) {
        change { $0.assign(ids, to: category, always: always) }
    }
}
