import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// App-owned text uses these faces. SF Symbols remain the icon font.
enum TrailFontFace: String, CaseIterable {
    case regular = "HelveticaNeue"
    case medium = "HelveticaNeue-Medium"
    case bold = "HelveticaNeue-Bold"
    case italic = "HelveticaNeue-Italic"
}

enum TrailTypography {
    static let journalTitleSize: CGFloat = 26
    static let journalSubtitleSize: CGFloat = 21
    static let journalBodySize: CGFloat = 18
    static let folioTracking: CGFloat = 1.5

    static func fixed(_ size: CGFloat, face: TrailFontFace = .regular) -> Font {
        .custom(face.rawValue, fixedSize: size)
    }
    private static func scaled(_ size: CGFloat, face: TrailFontFace = .regular,
                               relativeTo style: Font.TextStyle) -> Font {
        .custom(face.rawValue, size: size, relativeTo: style)
    }
    #if os(iOS)
    static let body = scaled(17, relativeTo: .body)
    #else
    static let body = scaled(14, relativeTo: .body)
    #endif
    static let headline = scaled(17, face: .medium, relativeTo: .headline)
    static let subheadline = scaled(14, relativeTo: .subheadline)
    static let caption = scaled(12, relativeTo: .caption)
    static let folio = scaled(11, face: .medium, relativeTo: .caption2)
    static let footnote = scaled(13, relativeTo: .footnote)
    static let fieldTitle = scaled(20, face: .medium, relativeTo: .title3)
    static let hero = scaled(32, face: .bold, relativeTo: .largeTitle)
    static let toolbar = fixed(13, face: .medium)
    static let exportTitle = fixed(journalTitleSize, face: .medium)
    static let exportQuestion = fixed(16)
    static let boardTitle = fixed(17, face: .medium)
    static let boardBody = fixed(13)
    static let boardCaption = fixed(10, face: .medium)
    static let threadExplanation = fixed(12)

    #if os(iOS)
    static func native(_ size: CGFloat, face: TrailFontFace = .regular) -> UIFont {
        UIFont(name: face.rawValue, size: size) ?? UIFont(name: TrailFontFace.regular.rawValue, size: size) ?? .systemFont(ofSize: size)
    }
    #else
    static func native(_ size: CGFloat, face: TrailFontFace = .regular) -> NSFont {
        NSFont(name: face.rawValue, size: size) ?? NSFont(name: TrailFontFace.regular.rawValue, size: size) ?? .systemFont(ofSize: size)
    }
    #endif
}

struct TrailThemePalette {
    let surface: Color
    let corner: Color
    let paper: Color
    let accent: Color
}

enum TrailPalette {
    static let primaryText = Color(red: 0.22, green: 0.14, blue: 0.09)
    static let secondaryText = Color(red: 0.36, green: 0.26, blue: 0.18)
    static let error = Color(red: 0.72, green: 0.15, blue: 0.12)
    static let success = Color(red: 0.16, green: 0.43, blue: 0.27)
    static let confirmedThread = Color(red: 0.78, green: 0.12, blue: 0.16)
    static let suggestedThread = Color(red: 0.96, green: 0.72, blue: 0.08)
    static let boardCork = Color(red: 0.66, green: 0.51, blue: 0.34)
    static let boardCorkLight = Color(red: 0.79, green: 0.66, blue: 0.47)
    static let boardPaper = Color(red: 0.98, green: 0.95, blue: 0.85)
    static let boardPhotoPaper = Color(red: 0.99, green: 0.98, blue: 0.93)
    static let boardShadow = Color(red: 0.19, green: 0.12, blue: 0.07)
    static let onAccent = Color.white
    static let selectionOpacity = 0.12
    static let ruleOpacity = 0.22
    static let marginOpacity = 0.38
    static let borderOpacity = 0.24

    static let fieldJournal = TrailThemePalette(
        surface: Color(red: 0.91, green: 0.84, blue: 0.71),
        corner: Color(red: 0.97, green: 0.93, blue: 0.83),
        paper: Color(red: 0.98, green: 0.94, blue: 0.83),
        accent: Color(red: 0.48, green: 0.18, blue: 0.12))
    static let expeditionDesk = TrailThemePalette(
        surface: Color(red: 0.76, green: 0.62, blue: 0.44),
        corner: Color(red: 0.84, green: 0.73, blue: 0.56),
        paper: Color(red: 0.98, green: 0.95, blue: 0.87),
        accent: Color(red: 0.17, green: 0.31, blue: 0.25))

    static func writing(_ color: WritingColor) -> Color {
        switch color {
        case .brown: Color(red: 0.6, green: 0.4, blue: 0.2)
        case .black: .black
        case .blue: Color(red: 0.12, green: 0.29, blue: 0.67)
        case .red: error
        case .green: success
        case .yellow: Color(red: 0.94, green: 0.69, blue: 0.08)
        }
    }
}

enum TrailLayout {
    static let evidenceCardWidth: CGFloat = 222
    static let evidenceTextHeight: CGFloat = 212
    static let evidencePhotoHeight: CGFloat = 262
    static let evidenceSpacing: CGFloat = 430
    static let evidencePadding: CGFloat = 80
    static let evidenceLabelWidth: CGFloat = 320
    static let evidenceInspectorWidth: CGFloat = 310
    static let evidenceMinimumZoom: CGFloat = 0.12
    static let evidenceMaximumZoom: CGFloat = 1.8
    static let panelRadius: CGFloat = 12
    static let panelPadding: CGFloat = 16
    static let contentMaxWidth: CGFloat = 560
    static let dialogWidth: CGFloat = 500
    static let dialogHeight: CGFloat = 520
    static let sidebarMinWidth: CGFloat = 240
    static let sidebarIdealWidth: CGFloat = 280
    static let sidebarMaxWidth: CGFloat = 360
    // Paper coordinates are shared by editing, placed images and PDF export.
    static let pageWidth: CGFloat = 600
    static let minimumPageHeight: CGFloat = 740
    static let lineHeight: CGFloat = 32
    static let firstRuleY: CGFloat = 42
    static let ruleSideInset: CGFloat = 19
    static let fieldJournalMargin: CGFloat = 48
    static let expeditionDeskMargin: CGFloat = 34
    static let textBaseline: CGFloat = 26
    static let textLeading: CGFloat = 60
    static let textTrailing: CGFloat = 20
    static let textBottom: CGFloat = 22
    static let pageEdgeInset: CGFloat = 12
    static let pageViewportPadding: CGFloat = 12
    static let exportMargin: CGFloat = 32
    static let initialImageWidth: CGFloat = 260
    static let initialImageHeight: CGFloat = 300
    static let minimumImageWidth: CGFloat = 60
    static let imageResizeHandleSize: CGFloat = 32
    static let imageResizeHandleOffset: CGFloat = 10
    static let imageTextSpacing: CGFloat = 12
    static let minimumTextFlowWidth: CGFloat = 80

    static let toolbarHeight: CGFloat = 44
    static let toolbarVerticalPadding: CGFloat = 4
    static let toolbarHorizontalPadding: CGFloat = 8
    static let toolbarSpacing: CGFloat = 6
    static let compactToolbarSpacing: CGFloat = 2
    static let touchTarget: CGFloat = 44
    static let wideIconWidth: CGFloat = 36
    static let popoverWidth: CGFloat = 300
    static let popoverPadding: CGFloat = 18
    static let sectionSpacing: CGFloat = 16
    static let fieldSpacing: CGFloat = 14

    static var textWidth: CGFloat { pageWidth - textLeading - textTrailing }
    static var textTop: CGFloat { firstRuleY - textBaseline }
}

// Shared destructive note action; keep its label and symbol visible in popovers.
struct DeleteNoteButton: View {
    let action: () -> Void

    var body: some View {
        Button(role: .destructive, action: action) {
            Label("Delete Note…", systemImage: "xmark.circle.fill")
                .foregroundStyle(TrailPalette.error)
        }
        .tint(TrailPalette.error)
        .accessibilityLabel("Delete Note")
    }
}
