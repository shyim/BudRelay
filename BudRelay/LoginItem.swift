import Combine
import Foundation
import ServiceManagement

// Read the system's registration every time Settings regains focus. A user
// can revoke approval in System Settings while BudRelay is running.
@MainActor
final class LoginItem: ObservableObject {
    @Published private(set) var status: SMAppService.Status
    @Published private(set) var error: String?
    private let readStatus: () -> SMAppService.Status
    private let register: () throws -> Void
    private let unregister: () throws -> Void

    init(readStatus: @escaping () -> SMAppService.Status = { SMAppService.mainApp.status },
         register: @escaping () throws -> Void = { try SMAppService.mainApp.register() },
         unregister: @escaping () throws -> Void = { try SMAppService.mainApp.unregister() }) {
        self.readStatus = readStatus
        self.register = register
        self.unregister = unregister
        status = readStatus()
    }

    var registered: Bool { status == .enabled || status == .requiresApproval }

    func refresh() {
        let current = readStatus()
        if current != status { error = nil; status = current }
    }

    func setEnabled(_ enabled: Bool) {
        refresh()
        guard enabled != registered else { return }
        error = nil
        do {
            if enabled { try register() } else { try unregister() }
            refresh()
        } catch {
            refresh()
            if enabled != registered { self.error = error.localizedDescription }
        }
    }
}
