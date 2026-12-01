import SwiftUI

struct TicketPassengerSettings: View {
    @AppStorage(TicketPassengerVault.defaultKey) private var useForReceipts = false
    @AppStorage(TicketPassengerVault.revisionKey) private var revision = 0
    @State private var name = ""
    @State private var number = ""
    @State private var document = "JM"
    @State private var notice = ""
    @State private var confirmDelete = false

    var body: some View {
        DisclosureGroup("报销凭证 · 本机乘车人密码本") {
            VStack(alignment:.leading, spacing:8) {
                Text("自愿保存，仅供本设备的实名报销凭证样式使用。导出图片和票面文字码会显示姓名及脱敏证件号。")
                    .font(.caption).foregroundStyle(.secondary)
                TextField("姓名",text:$name).textContentType(.name)
                Picker("证件类型",selection:$document) {
                    Text("居民身份证").tag("JM"); Text("护照").tag("HZ"); Text("其他证件").tag("other")
                }
                SecureField("证件号",text:$number).privacySensitive().autocorrectionDisabled()
                Button("存入本机钥匙串并用于报销凭证") {
                    do {
                        try TicketPassengerVault.save(.init(name:name, number:number, document:document))
                        name = ""; number = ""; useForReceipts = true; revision += 1
                        notice = "已保存。需要更换时，填写新资料后再保存。"
                    } catch { notice = error.localizedDescription }
                }.disabled(name.isEmpty || number.isEmpty)
                Toggle("制作报销凭证时使用密码本",isOn:$useForReceipts)
                Button("从本机钥匙串删除",role:.destructive) { confirmDelete = true }
                    .confirmationDialog("从本机删除乘车人资料？",isPresented:$confirmDelete) {
                        Button("删除乘车人资料",role:.destructive) {
                            do {
                                try TicketPassengerVault.remove()
                                name = ""; number = ""; useForReceipts = false; revision += 1
                                notice = "已从本机钥匙串删除。"
                            } catch { notice = error.localizedDescription }
                        }
                    }
                if !notice.isEmpty { Text(notice).font(.caption) }
            }.padding(.vertical,4)
        }.onDisappear { name = ""; number = "" }
    }
}
