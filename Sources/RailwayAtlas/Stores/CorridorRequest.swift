import Foundation
import RailwayCore

// Network transport only. Dates, stops and station order are verified by
// the same reader used for the shipped supplement and portable app.
private final class CorridorTransport: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct CorridorRequest: Decodable, Sendable {
    let station, day, train, time, result: String?
    private static let session: URLSession = {
        let config=URLSessionConfiguration.ephemeral
        config.httpCookieStorage=nil
        config.urlCredentialStorage=nil
        config.urlCache=nil
        config.timeoutIntervalForRequest=12
        config.timeoutIntervalForResource=16
        config.httpMaximumConnectionsPerHost=2
        return URLSession(configuration:config,delegate:CorridorTransport(),delegateQueue:nil)
    }()

    func read() async throws -> String {
        guard let station,let day,station.range(of:"^[0-9]{7}$",options:.regularExpression) != nil,
              day.range(of:"^20[0-9]{2}-[0-9]{2}-[0-9]{2}$",options:.regularExpression) != nil else{
            throw DataError.invalid("站码或日期无效")
        }
        let root="https://bilet.railways.kz"
        var request:URLRequest
        if let train,let time {
            guard train.range(of:"^[0-9]{3,4}[А-ЯЁ]$",options:.regularExpression) != nil,
                  time.range(of:"^([01][0-9]|2[0-3]):[0-5][0-9]:00$",options:.regularExpression) != nil else{
                throw DataError.invalid("车号或时刻无效")
            }
            request=URLRequest(url:URL(string:root+"/api/v1/ktj/train/route/html")!)
            request.httpMethod="POST"
            request.setValue("application/x-www-form-urlencoded",forHTTPHeaderField:"Content-Type")
            var form=URLComponents()
            form.queryItems=[URLQueryItem(name:"trainNumber",value:train),URLQueryItem(name:"date",value:day+" "+time),
                             URLQueryItem(name:"station",value:station)]
            request.httpBody=form.percentEncodedQuery?.data(using:.utf8)
        }else{
            var query=URLComponents(string:root+"/sale/default/station/schedule")!
            query.queryItems=[URLQueryItem(name:"station_schedule_form[station]",value:station),
                              URLQueryItem(name:"station_schedule_form[date]",value:day.split(separator:"-").reversed().joined(separator:"-"))]
            guard let url=query.url else{throw DataError.invalid("站牌地址无效")}
            request=URLRequest(url:url)
        }
        request.setValue("RailwayAtlas/1.1.4 (https://github.com/WonGary/railway-atlas)",forHTTPHeaderField:"User-Agent")
        let (bytes,response)=try await Self.session.bytes(for:request)
        guard let http=response as? HTTPURLResponse,http.statusCode==200,response.expectedContentLength<=1_500_000 else{
            throw DataError.invalid("站牌暂不接受查询，请稍后再试。")
        }
        var data=Data()
        for try await byte in bytes {
            if data.count>=1_500_000{throw DataError.invalid("站牌超出读取范围")}
            data.append(byte)
        }
        guard let text=String(data:data,encoding:.utf8) else{throw DataError.invalid("无法读取站牌文字")}
        return text
    }
}
