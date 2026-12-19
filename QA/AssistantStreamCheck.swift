import Foundation
import RailwayCore
actor Trace {
    var first:Date?
    var text=""
    func add(_ s:String){if !s.isEmpty && first==nil{first=Date()};text+=s}
}
@main struct StreamCheck {
    static func main() async throws {
        let legacy=try JSONDecoder().decode(AssistantSettings.self,from:Data("{}".utf8))
        precondition(legacy.streaming && legacy.idleSeconds==600 && legacy.totalSeconds==1800)
        for (provider,model) in [(AssistantProvider.gpt,"gpt"),(.claude,"claude"),(.deepseek,"deepseek"),(.doubao,"doubao"),(.deepseek,"off"),(.deepseek,"fallback"),(.gpt,"idle"),(.gpt,"total"),(.gpt,"401"),(.gpt,"504"),(.gpt,"broken")] {
            var s=legacy.selecting(provider)
            let url="http://127.0.0.1:18239/v1"
            switch provider {
            case .gpt:s.endpoint=url
            case .claude:s.claude.endpoint=url
            default:s.compatibleProfile.endpoint=url
            }
            s.selectedModel=model;s.streaming=model != "off"
            s.idleSeconds=model=="idle" ? 1:5;s.totalSeconds=model=="total" ? 1:5
            let trace=Trace()
            let expected=["idle":"等待响应超时","total":"整体请求超时","401":"认证失败","504":"服务端","broken":"中断"][model]
            let start=Date()
            do {
                let result=try await AtlasAssistantClient.send(settings:s,key:"local-fixture",context:"",turns:[.init(role:"user",text:"测试")]) { piece in await trace.add(piece) }
                guard expected==nil,result.text=="你好" else{print("FAIL",model,result.text);exit(1)}
                if !["off","fallback"].contains(model) {
                    guard let first=await trace.first,Date().timeIntervalSince(first)>0.2,await trace.text=="你好" else{print("FAIL early display",model);exit(1)}
                }
            } catch {
                guard let expected,error.localizedDescription.contains(expected) else{print("FAIL",model,error.localizedDescription);exit(1)}
            }
            print("PASS",model,Date().timeIntervalSince(start))
        }
    }
}
