import SwiftUI

enum Brand {
    static let ink = Color(red: 0.045, green: 0.31, blue: 0.31)
    static let title = Font.system(.title2, design: .serif, weight: .bold)
    static let headline = Font.system(.headline, design: .serif, weight: .semibold)
    static let covers: [Color] = [ink, Color(red: 0.60, green: 0.26, blue: 0.18),
                                 Color(red: 0.18, green: 0.29, blue: 0.40),
                                 Color(red: 0.39, green: 0.24, blue: 0.34)]
}
