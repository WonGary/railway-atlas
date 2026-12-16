import Foundation

/// Convert typed SSE events to the same response shape as the JSON transport.
struct AssistantEventStream {
    private var lines=[String]()
    private var event="",text="",finish=""
    private var completed:[String:Any]?
    private var blocks=[Int:[String:Any]](),inputs=[Int:String]()
    private(set) var finished=false
    mutating func consume(_ line:String)throws -> String {
        guard !finished else{return ""}
        if line.hasPrefix("event:"){event=line.dropFirst(6).trimmingCharacters(in:.whitespaces);return ""}
        if line.hasPrefix("data:") {
            let value=line.dropFirst(5)
            lines.append(String(value.first==" " ? value.dropFirst():value))
            return ""
        }
        guard line.isEmpty else{return ""}
        let payload=lines.joined(separator:"\n"),name=event
        lines.removeAll(keepingCapacity:true);event=""
        if payload.isEmpty {return ""}
        if payload=="[DONE]" {finished=true;return ""}
        guard let obj=try? JSONSerialization.jsonObject(with:Data(payload.utf8)) as? [String:Any] else{
            throw DataError.invalid("流式响应格式异常，可关闭流式输出后重试。")
        }
        let type=obj["type"] as? String ?? name
        if type=="error" || type=="response.failed" || (obj["error"] != nil && !(obj["error"] is NSNull)) {
            let error=obj["error"] as? [String:Any]
            switch (error?["type"] ?? error?["code"]) as? String {
            case "authentication_error","invalid_api_key":throw DataError.invalid("密钥认证失败，请检查 API Key。")
            case "timeout","timeout_error":throw DataError.invalid("服务端超时，请重试。")
            default:throw DataError.invalid("服务端在生成过程中返回错误，可重新发送。")
            }
        }
        var piece=""
        if let choice=(obj["choices"] as? [[String:Any]])?.first {
            piece=(choice["delta"] as? [String:Any])?["content"] as? String ?? ""
            if let reason=choice["finish_reason"] as? String {finish=reason}
        }
        let index=obj["index"] as? Int ?? 0
        let delta=obj["delta"] as? [String:Any] ?? [:]
        switch type {
        case "response.output_text.delta","response.refusal.delta":piece=obj["delta"] as? String ?? ""
        case "response.completed","response.incomplete":
            completed=obj["response"] as? [String:Any];finished=true
            if type=="response.incomplete" {throw DataError.invalid("回答未完成，请检查输出上限。")}
        case "content_block_start":
            if let b=obj["content_block"] as? [String:Any] {
                blocks[index]=b
                if b["type"] as? String=="text"{piece=b["text"] as? String ?? ""}
            }
        case "content_block_delta":
            var block=blocks[index] ?? ["type":"text"]
            switch delta["type"] as? String {
            case "text_delta":
                piece=delta["text"] as? String ?? ""
                block["text"]=(block["text"] as? String ?? "")+piece
            case "citations_delta":
                if let c=delta["citation"] {block["citations"]=(block["citations"] as? [Any] ?? [])+[c]}
            case "input_json_delta":inputs[index,default:""]+=delta["partial_json"] as? String ?? ""
            case "thinking_delta":block["thinking"]=(block["thinking"] as? String ?? "")+(delta["thinking"] as? String ?? "")
            case "signature_delta":block["signature"]=delta["signature"]
            default:break
            }
            blocks[index]=block
        case "message_delta":finish=delta["stop_reason"] as? String ?? finish
        case "message_stop":finished=true
        default:break
        }
        text+=piece
        return piece
    }
    func result(_ proto:AssistantProtocol)throws ->Data {
        guard finished || (proto == .chat && !finish.isEmpty) else{throw DataError.invalid("流式连接提前中断，请重新发送。")}
        var result:[String:Any]
        switch proto {
        case .responses:
            result=completed ?? [:]
            if result["output"]==nil && result["output_text"]==nil {result["output_text"]=text}
        case .chat:result=["choices":[["message":["content":text],"finish_reason":finish] as [String:Any]]]
        case .messages:
            var content=[[String:Any]]()
            for i in blocks.keys.sorted() {
                var block=blocks[i]!
                if let raw=inputs[i],!raw.isEmpty {block["input"]=try JSONSerialization.jsonObject(with:Data(raw.utf8))}
                content.append(block)
            }
            result=["content":content,"stop_reason":finish]
        }
        return try JSONSerialization.data(withJSONObject:result)
    }
}
