import Foundation

/// Compile with TicketPassengerVault.swift. Every invocation is confined to a synthetic service.
@main
enum TicketVaultCheck {
    static func main() throws {
        guard CommandLine.arguments.count == 3, let id = UUID(uuidString:CommandLine.arguments[2]) else { exit(2) }
        let vault = TicketKeychainStore(service:"app.railwayatlas.qa.vault."+id.uuidString)
        let first = try TicketPassengerIdentity(name:"合成甲",number:"TEST-VAULT-001",document:"other")
        let second = try TicketPassengerIdentity(name:"合成乙",number:"TEST-VAULT-002",document:"HZ")
        switch CommandLine.arguments[1] {
        case "save":
            guard try vault.read() == nil else { exit(3) }
            try vault.save(first)
        case "reopen":
            guard try vault.read() == first else { exit(4) }
            try vault.save(second)
        case "remove":
            guard try vault.read() == second else { exit(5) }
            try vault.remove()
            guard try vault.read() == nil else { exit(6) }
            try vault.remove()
        case "cleanup": try vault.remove()
        default: exit(2)
        }
        print("PASS:",CommandLine.arguments[1])
    }
}
