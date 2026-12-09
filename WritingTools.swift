import SwiftUI
#if os(iOS)
import PencilKit
#endif

enum WritingStyle: String, Codable, CaseIterable {
    case pen, pencil, highlighter
    var title: String {
        switch self { case .pen: "Pen"; case .pencil: "Pencil"; case .highlighter: "Highlighter" }
    }
    var icon: String {
        switch self { case .pen: "pencil.tip"; case .pencil: "pencil"; case .highlighter: "highlighter" }
    }
    var defaultWidth: Double {
        switch self { case .pen: 3; case .pencil: 2; case .highlighter: 18 }
    }
    var widthRange: ClosedRange<Double> { self == .highlighter ? 8...36 : 1...12 }
    var opacity: Double {
        switch self { case .pen: 1; case .pencil: 0.65; case .highlighter: 0.3 }
    }
}

enum WritingColor: String, Codable, CaseIterable {
    case brown, black, blue, red, green, yellow
    var title: String { rawValue.capitalized }
    var color: Color { TrailPalette.writing(self) }

}

struct InkAppearance: Codable, Equatable {
    var style: WritingStyle = .pen
    var color: WritingColor = .brown
    var width: Double = 3

    #if os(iOS)
    var pencilTool: PKInkingTool {
        let type: PKInkingTool.InkType
        switch style {
        case .pen: type = .pen
        case .pencil: type = .pencil
        case .highlighter: type = .marker
        }
        return PKInkingTool(type, color: UIColor(color.color), width: width)
    }
    #endif
}
