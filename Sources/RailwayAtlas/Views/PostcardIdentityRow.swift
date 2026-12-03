import SwiftUI

/// The one place a ticket gets the traveller’s own name: a compact row in the postcard editor.
/// The profile itself lives in the device keychain (TicketPassengerVault) and is applied
/// only when the ticket is printed; drafts, albums and backups never hold the full number.
struct PostcardIdentityRow: View {
    @Binding var enabled: Bool
    let profile: TicketPassengerIdentity?
    let notice: String?
    let overridden: Bool
    let named: Bool
    @State private var editing = false

    private var summary: String {
        guard named else { return "非实名票不印乘车人" }
        guard enabled else { return "未使用" }
        if overridden { return "本张已手填，手填优先" }
        if let profile {
            return "\(profile.name)　\(TicketText.maskedIdentityNumber(profile.number, placeholder: "", document: profile.document))"
        }
        return notice ?? "还没有保存本人信息"
    }

    var body: some View {
        HStack(spacing: AtlasMetrics.s) {
            Image(systemName: "person.crop.circle").foregroundStyle(.secondary)
            Text("本人信息").fontWeight(.medium)
            Text(summary).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: AtlasMetrics.s)
            Toggle("自动填入", isOn: $enabled).toggleStyle(.switch).labelsHidden()
                .accessibilityLabel("自动填入本人信息")
            Button(profile == nil && enabled ? "保存…" : "管理…") { editing = true }
        }
        .font(.subheadline)
        .sheet(isPresented: $editing) {
            TicketIdentityEditor(saved: profile != nil || !enabled) { editing = false }
        }
    }
}

/// Save, replace or delete the stored profile. Fields are cleared when the sheet closes.
struct TicketIdentityEditor: View {
    let saved: Bool
    let done: () -> Void
    @State private var name = ""
    @State private var number = ""
    @State private var document = "JM"
    @State private var message = ""
    @State private var confirmDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasMetrics.l) {
            HStack {
                Text(saved ? "更换本人信息" : "保存本人信息").font(.title3.weight(.semibold))
                HelpBubble(text: "只存入本机钥匙串，不随护照备份、设置导出或明信片合集保存。票面显示姓名和脱敏证件号。手填姓名或证件号时以手填为准。")
                Spacer()
            }
            Form {
                TextField("姓名", text: $name).textContentType(.name)
                Picker("证件", selection: $document) {
                    Text("居民身份证").tag("JM"); Text("护照").tag("HZ"); Text("其他").tag("other")
                }
                SecureField("证件号", text: $number).privacySensitive().autocorrectionDisabled()
            }
            .formStyle(.grouped)
            if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.secondary) }
            HStack {
                if saved {
                    Button("删除", role: .destructive) { confirmDelete = true }
                        .confirmationDialog("从本机删除本人信息？", isPresented: $confirmDelete) {
                            Button("删除", role: .destructive) {
                                do { try TicketPassengerVault.current.remove(); done() }
                                catch { message = error.localizedDescription }
                            }
                        }
                }
                Spacer()
                Button("取消", role: .cancel) { done() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    do {
                        try TicketPassengerVault.current.saveAndEnable(.init(name: name, number: number, document: document))
                        done()
                    } catch { message = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || number.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(AtlasMetrics.xl)
        #if os(macOS)
        .frame(minWidth: 380)
        #endif
        .onDisappear { name = ""; number = "" }
    }
}
