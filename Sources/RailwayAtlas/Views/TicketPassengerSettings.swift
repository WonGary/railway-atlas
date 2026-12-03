import SwiftUI

/// 设置页“票面”里的本人信息：和明信片编辑器里同一行，同一个保存入口。
struct TicketPassengerSettings: View {
    @AppStorage(TicketPassengerVault.defaultKey) private var enabled = false
    @AppStorage(TicketPassengerVault.revisionKey) private var revision = 0
    @State private var profile: TicketPassengerIdentity?
    @State private var notice: String?

    var body: some View {
        PostcardIdentityRow(enabled: $enabled, profile: profile, notice: notice, overridden: false, named: true)
            .onChange(of: "\(enabled):\(revision)", initial: true) { _, _ in
                profile = nil; notice = nil
                guard enabled else { return }
                do {
                    profile = try TicketPassengerVault.current.readForReceipt()
                    if profile == nil { notice = "还没有保存本人信息" }
                } catch { notice = error.localizedDescription }
            }
    }
}
