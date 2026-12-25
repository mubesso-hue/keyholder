import Foundation

/// How a block decides what to shield.
enum BlockMode: String, Codable {
    /// Block only the apps and categories the user picked.
    case selected
    /// Block everything except the apps the user keeps open (Phone, Messages,
    /// Maps, banking...). Apps installed later are blocked too.
    case allExcept = "all_except"
}
