import Foundation
// Linux Foundation has no String(localized:); return the English text as is.
extension String {
    nonisolated init(localized value: String, table: String? = nil, comment: String = "") { self = value }
}
