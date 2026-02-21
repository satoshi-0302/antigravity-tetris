import Foundation

enum ControlScheme: String, Codable {
    case wasd
    case arrows
    
    var menuLabel: String {
        switch self {
        case .wasd: return "WASD"
        case .arrows: return "Arrows"
        }
    }
}
