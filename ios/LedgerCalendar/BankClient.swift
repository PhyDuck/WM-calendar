import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 向招行和中债的公开网页查产品、净值和收益率。不登录，发出去的只有产品代码和日期。
struct BankClient {
    static let cmb = "https://mobile.cmbchina.com/IEntrustFinance"
    static let bond = "https://yield.chinabond.com.cn/cbweb-pbc-web/pbc/historyQuery"

    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 25
        c.timeoutIntervalForResource = 40
        #if os(iOS)
        // 第一次打开时系统会问是否允许联网，等用户点完再发
        c.waitsForConnectivity = true
        #endif
        return URLSession(configuration: c)
    }()

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: "\\A(?:\(pattern))\\z", options: .regularExpression) != nil
    }

    static func navRequest(code: String, type: String) throws -> URLRequest {
        guard matches(type, "[AZ]") else { throw LedgerError("参数不对") }
        return try post("/product-statistics/net-value-chart", code: code, extra: ["datTyp": type])
    }

    static func infoRequest(code: String) throws -> URLRequest {
        try post("/sa-finance-detail/prd-info", code: code, extra: [:])
    }

    static func curvesRequest(from a: String, to b: String) throws -> URLRequest {
        guard matches(a, "\\d{4}-\\d\\d-\\d\\d"), matches(b, "\\d{4}-\\d\\d-\\d\\d"),
              let url = URL(string: "\(bond)?startDate=\(a)&endDate=\(b)&gjqx=0&qxId=ycqx&locale=cn_ZH") else { throw LedgerError("日期不对") }
        var r = URLRequest(url: url)
        r.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        return r
    }

    private static func post(_ path: String, code: String, extra: [String: String]) throws -> URLRequest {
        guard matches(code, "[A-Z0-9]{4,12}") else { throw LedgerError("代码格式不对") }
        guard let url = URL(string: cmb + path) else { throw LedgerError("地址不对") }
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        r.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["prdCode": code, "saCode": "D07"].merging(extra) { $1 }, options: [.sortedKeys])
        return r
    }

    func send(_ request: URLRequest, site: String) async throws -> Data {
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw LedgerError("连不上\(site)，请检查网络")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status), !data.isEmpty else { throw LedgerError("\(site)没有正常回应（\(status)）") }
        return data
    }
}
