import Foundation

/// 给用户看的错误，文字会直接显示在页面上
struct LedgerError: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}
