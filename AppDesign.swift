import SwiftUI
import CoreText
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// Interface text uses Helvetica Neue; journal pages use the bundled typewriter faces.
enum TrailFontFace: String, CaseIterable {
    case regular = "HelveticaNeue"
    case medium = "HelveticaNeue-Medium"
    case bold = "HelveticaNeue-Bold"
    case italic = "HelveticaNeue-Italic"
}

enum TrailJournalFontFace: String, CaseIterable {
    case regular = "CourierPrime-Regular"
    case bold = "CourierPrime-Bold"
    case italic = "CourierPrime-Italic"
    case boldItalic = "CourierPrime-BoldItalic"

    var fallbackName: String {
        switch self {
        case .regular: "CourierNewPSMT"
        case .bold: "CourierNewPS-BoldMT"
        case .italic: "CourierNewPS-ItalicMT"
        case .boldItalic: "CourierNewPS-BoldItalicMT"
        }
    }
}

enum TrailTypography {
    static let journalFontFamily = "Courier Prime"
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
    static let action = scaled(14, face: .medium, relativeTo: .body)
    static let exportTitle = fixed(journalTitleSize, face: .medium)
    static let exportQuestion = fixed(16)
    static let boardTitle = fixed(17, face: .medium)
    static let boardBody = fixed(13)
    static let boardCaption = fixed(10, face: .medium)
    static let threadExplanation = fixed(12)
    static let boardAnnotation = fixed(16)

    // Register only for this process. Command-line export checks use the source assets.
    private static let registeredJournalFonts: Void = {
        for face in TrailJournalFontFace.allCases {
            var url = Bundle.main.url(forResource: face.rawValue, withExtension: "ttf", subdirectory: "Fonts")
            #if EXPORT_CHECK
            if url == nil {
                url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                    .appendingPathComponent("Fonts/\(face.rawValue).ttf")
            }
            #endif
            if let url { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
        }
    }()

    #if os(iOS)
    static func native(_ size: CGFloat, face: TrailFontFace = .regular) -> UIFont {
        UIFont(name: face.rawValue, size: size) ?? UIFont(name: TrailFontFace.regular.rawValue, size: size) ?? .systemFont(ofSize: size)
    }
    static func nativeJournal(_ size: CGFloat, face: TrailJournalFontFace = .regular) -> UIFont {
        _ = registeredJournalFonts
        return UIFont(name: face.rawValue, size: size) ?? UIFont(name: face.fallbackName, size: size)
            ?? .monospacedSystemFont(ofSize: size, weight: face == .bold || face == .boldItalic ? .bold : .regular)
    }
    #else
    static func native(_ size: CGFloat, face: TrailFontFace = .regular) -> NSFont {
        NSFont(name: face.rawValue, size: size) ?? NSFont(name: TrailFontFace.regular.rawValue, size: size) ?? .systemFont(ofSize: size)
    }
    static func nativeJournal(_ size: CGFloat, face: TrailJournalFontFace = .regular) -> NSFont {
        _ = registeredJournalFonts
        return NSFont(name: face.rawValue, size: size) ?? NSFont(name: face.fallbackName, size: size)
            ?? .monospacedSystemFont(ofSize: size, weight: face == .bold || face == .boldItalic ? .bold : .regular)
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
    static let actionAccent = Color(red: 123.0 / 255, green: 48.0 / 255, blue: 72.0 / 255)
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
    static let boardNotePaper = Color(red: 1, green: 0.94, blue: 0.67)
    static let boardHighlightOpacity = 0.3
    static let onAccent = Color.white
    static let selectionOpacity = 0.12
    static let ruleOpacity = 0.12
    static let marginOpacity = 0.19
    static let borderOpacity = 0.24
    static let paperBorderOpacity = 0.10
    static let paperGrainOpacity = 0.025
    static let linenWeaveOpacity = 0.035
    static let linenHighlightOpacity = 0.13
    static let paperShadowOpacity = 0.16
    static let controlBorderOpacity = 0.10
    static let controlHoverOpacity = 0.055
    static let controlPressedOpacity = 0.09
    static let cardShadowOpacity = 0.045
    static let sidebarPaperOpacity = 0.42
    static let panelPaperOpacity = 0.72
    static let disabledOpacity = 0.45
    static let fieldJournalBindingShade = Color(red: 0.950, green: 0.935, blue: 0.903)
    static let expeditionDeskBindingShade = Color(red: 0.928, green: 0.913, blue: 0.877)
    static let fieldJournalCover = Color(red: 0.36, green: 0.20, blue: 0.16)
    static let expeditionDeskCover = Color(red: 0.19, green: 0.28, blue: 0.23)

    static let fieldJournal = TrailThemePalette(
        surface: Color(red: 0.867, green: 0.816, blue: 0.737),
        corner: Color(red: 0.941, green: 0.906, blue: 0.843),
        paper: Color(red: 0.984, green: 0.973, blue: 0.941),
        accent: actionAccent)
    static let expeditionDesk = TrailThemePalette(
        surface: Color(red: 0.788, green: 0.741, blue: 0.659),
        corner: Color(red: 0.894, green: 0.863, blue: 0.796),
        paper: Color(red: 0.961, green: 0.949, blue: 0.914),
        accent: actionAccent)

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
    static let evidenceMaximumZoom: CGFloat = 3
    static let boardHeaderSpacing: CGFloat = 8
    static let boardCollectionMaxWidth: CGFloat = 220
    static let boardHeaderVerticalPadding: CGFloat = 6
    static let boardControlInset: CGFloat = 12
    static let boardFitPadding: CGFloat = 28
    static let boardFitMaximumZoom: CGFloat = 1.6
    static let boardNoteWidth: CGFloat = 240
    static let boardNoteHeight: CGFloat = 174
    static let boardPenWidth: Double = 3
    static let boardHighlighterWidth: Double = 22
    static let panelRadius: CGFloat = 12
    static let panelPadding: CGFloat = 16
    static let contentMaxWidth: CGFloat = 560
    static let homeWorkspaceMaxWidth: CGFloat = 960
    static let homeColumnsBreakpoint: CGFloat = 760
    static let homeAsideWidth: CGFloat = 260
    static let homeColumnSpacing: CGFloat = 24
    static let compactContentPadding: CGFloat = 16
    static let libraryControlSpacing: CGFloat = 8
    static let workspaceSidebarBreakpoint: CGFloat = 1000
    static let popoverMaximumHeight: CGFloat = 620
    static let popoverMinimumHeight: CGFloat = 80
    static let homePadding: CGFloat = 28
    static let homeSectionSpacing: CGFloat = 30
    static let homeHeaderSpacing: CGFloat = 20
    static let homeMarkSize: CGFloat = 42
    static let homeCompactMarkSize: CGFloat = 28
    static let homePopulatedSectionSpacing: CGFloat = 16
    static let homeRowSpacing: CGFloat = 14
    static let homeRowPadding: CGFloat = 18
    static let homeFolioWidth: CGFloat = 24
    static let controlRadius: CGFloat = 10
    static let controlBorderWidth: CGFloat = 0.75
    static let focusBorderWidth: CGFloat = 1.5
    static let multilineControlPadding: CGFloat = 10
    static let controlIconSize: CGFloat = 30
    static let controlIconRadius: CGFloat = 8
    static let controlHorizontalPadding: CGFloat = 14
    static let controlGap: CGFloat = 10
    static let controlShadowRadius: CGFloat = 10
    static let controlShadowOffset: CGFloat = 3
    static let collectionRowInset: CGFloat = 8
    static let homeTitleTracking: CGFloat = -0.6
    static let dialogWidth: CGFloat = 500
    static let dialogHeight: CGFloat = 520
    static let suggestionsWidth: CGFloat = 680
    static let suggestionsHeight: CGFloat = 720
    static let suggestionTextHeight: CGFloat = 120
    static let suggestionDraftHeight: CGFloat = 240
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
    static let fixedSheetHeight = minimumPageHeight
    static let pageContentTop = firstRuleY - textBaseline
    // Whole ruled rows keep annotations and text aligned when a source flow
    // continues onto another fixed sheet.
    static let pageContentHeight = floor((fixedSheetHeight - pageContentTop - textBottom) / lineHeight) * lineHeight
    static let pageContentBottom = pageContentTop + pageContentHeight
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
    static let editorToolbarMaxWidth: CGFloat = 940
    static let wideToolbarCapsuleWidth: CGFloat = 880
    static let standardToolbarCapsuleWidth: CGFloat = 680
    static let editorTitleWidth: CGFloat = 160
    static let inputModePickerWidth: CGFloat = 216
    static let compactModePickerWidth: CGFloat = 136
    static let modePickerInset: CGFloat = 2
    static let modeLabelSpacing: CGFloat = 4
    static let wideEditorToolbarWidth: CGFloat = 900
    static let standardEditorToolbarWidth: CGFloat = 560
    static let compactEditorToolbarWidth: CGFloat = 320
    static let editorContextToolWidth: CGFloat = 110
    static let editorImageToolWidth: CGFloat = 80
    static let toolbarSymbolSize: CGFloat = 15
    static let paperCornerRadius: CGFloat = 3
    static let journalCoverRadius: CGFloat = 8
    static let journalCoverOverhang: CGFloat = 7
    static let paperBindingWidth: CGFloat = 18
    static let paperRuleWidth: CGFloat = 0.5
    static let paperMarginWidth: CGFloat = 0.65
    static let paperBorderWidth: CGFloat = 0.65
    static let paperShadowRadius: CGFloat = 20
    static let paperShadowOffset: CGFloat = 9
    static let linenWeavePitch: CGFloat = 4
    static let linenThreadWidth: CGFloat = 0.35
    static let linenHighlightOffset: CGFloat = 0.7
    static let paperGrainCount = 5800
    static let paperGrainSize: CGFloat = 0.35

    static var textWidth: CGFloat { pageWidth - textLeading - textTrailing }
    static var textTop: CGFloat { firstRuleY - textBaseline }
}

// The native split view still owns sidebar/back affordances. This policy only
// chooses when a newly opened note needs the available workspace to itself.
enum JournalWorkspaceLayout: Equatable {
    case focused, spacious

    init(width: CGFloat) {
        self = width > 0 && width < TrailLayout.workspaceSidebarBreakpoint ? .focused : .spacious
    }
    var keepsSidebar: Bool { self == .spacious }
}

enum JournalHomeLayout {
    static func usesColumns(width: CGFloat, accessibilityText: Bool) -> Bool {
        width >= TrailLayout.homeColumnsBreakpoint && !accessibilityText
    }
}

// Choose from the viewport alone, so changing modes never changes toolbar density.
enum EditorToolbarLayout {
    case wide, standard, compact, minimal

    init(availableWidth: CGFloat) {
        if availableWidth >= TrailLayout.wideEditorToolbarWidth { self = .wide }
        else if availableWidth >= TrailLayout.standardEditorToolbarWidth { self = .standard }
        else if availableWidth >= TrailLayout.compactEditorToolbarWidth { self = .compact }
        else { self = .minimal }
    }
    var labelledModes: Bool { self == .wide || self == .standard }
    var separatePages: Bool { labelledModes }
    var directContextTool: Bool { self != .minimal }
    var directImageTools: Bool { labelledModes }
    var labelledTools: Bool { self == .wide }
    var spacing: CGFloat { self == .wide ? TrailLayout.toolbarSpacing : TrailLayout.compactToolbarSpacing }
    var capsuleWidth: CGFloat {
        switch self {
        case .wide: TrailLayout.wideToolbarCapsuleWidth
        case .standard: TrailLayout.standardToolbarCapsuleWidth
        case .compact:
            TrailLayout.compactModePickerWidth + 4 * TrailLayout.touchTarget + 4 * spacing + 2 * TrailLayout.toolbarHorizontalPadding
        case .minimal:
            TrailLayout.compactModePickerWidth + 3 * TrailLayout.touchTarget + 3 * spacing + 2 * TrailLayout.toolbarHorizontalPadding
        }
    }
}

enum EditorPaperViewport {
    static func scale(width: CGFloat, expandsToFill: Bool) -> CGFloat {
        let fit = max(0.001, width / TrailLayout.pageWidth)
        return expandsToFill ? fit : min(1, fit)
    }
}

// Short, interruptible feedback. Never animate text layout or live ink.
enum TrailMotion {
    static let press = Animation.easeOut(duration: 0.10)
    static let settle = Animation.snappy(duration: 0.18, extraBounce: 0)
    static let modeSelection = Animation.easeOut(duration: 0.14)
    static let navigation = Animation.easeInOut(duration: 0.20)
    static let pressedScale: CGFloat = 0.985
}

@MainActor enum TrailFeedback {
    #if os(iOS)
    private static let selection = UISelectionFeedbackGenerator()
    private static let impact = UIImpactFeedbackGenerator(style: .light)
    #endif

    static func prepare() {
        #if os(iOS)
        selection.prepare()
        impact.prepare()
        #endif
    }
    static func changedSelection() {
        #if os(iOS)
        selection.selectionChanged()
        selection.prepare()
        #endif
    }
    static func completedAction() {
        #if os(iOS)
        impact.impactOccurred(intensity: 0.65)
        impact.prepare()
        #endif
    }
    static func placedItem() {
        #if os(macOS)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        #else
        completedAction()
        #endif
    }
}

// A shared surface keeps library controls and home cards quiet and consistent.
// Compact phones present a full-width scrolling sheet. Roomier windows retain
// an anchored popover that fits its content and scrolls on a short screen.
struct TrailEditorPanel<Content: View>: View {
    let theme: TrailTheme
    var compactPresentation = false
    @ViewBuilder let content: () -> Content
    @State private var contentHeight = TrailLayout.popoverMaximumHeight

    var body: some View {
        #if os(iOS)
        if compactPresentation || UIDevice.current.userInterfaceIdiom == .phone {
            scrollingContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .presentationCompactAdaptation(.sheet)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .background(theme.paper)
        } else {
            popoverContent
        }
        #else
        popoverContent
        #endif
    }

    private var scrollingContent: some View {
        ScrollView {
            content()
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(TrailLayout.popoverPadding)
                .background {
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { contentHeight = proxy.size.height }
                            .onChange(of: proxy.size.height) { _, height in contentHeight = height }
                    }
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .font(TrailTypography.body)
        .buttonStyle(TrailPanelActionStyle())
    }

    private var popoverContent: some View {
        scrollingContent
            .frame(width: TrailLayout.popoverWidth,
                   height: min(max(contentHeight, TrailLayout.popoverMinimumHeight), TrailLayout.popoverMaximumHeight))
            .fixedSize()
            .background(theme.paper)
    }
}

// Contextual actions keep a full touch target and inherit scalable panel text.
struct TrailPanelActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, minHeight: TrailLayout.touchTarget, alignment: .leading)
            .contentShape(Rectangle())
            .opacity(enabled ? (configuration.isPressed ? 1 - TrailPalette.controlPressedOpacity : 1) : TrailPalette.disabledOpacity)
    }
}

struct TrailPanel: View {
    let theme: TrailTheme
    var body: some View {
        RoundedRectangle(cornerRadius: TrailLayout.panelRadius, style: .continuous)
            .fill(theme.paper.opacity(TrailPalette.panelPaperOpacity))
            .overlay {
                RoundedRectangle(cornerRadius: TrailLayout.panelRadius, style: .continuous)
                    .strokeBorder(TrailTheme.ink.opacity(TrailPalette.controlBorderOpacity), lineWidth: TrailLayout.controlBorderWidth)
            }
            .shadow(color: TrailTheme.ink.opacity(TrailPalette.cardShadowOpacity),
                    radius: TrailLayout.controlShadowRadius, y: TrailLayout.controlShadowOffset)
            .allowsHitTesting(false)
    }
}

struct TrailInputSurface: View {
    let theme: TrailTheme
    var focused = false

    var body: some View {
        RoundedRectangle(cornerRadius: TrailLayout.controlRadius, style: .continuous)
            .fill(theme.paper)
            .overlay {
                RoundedRectangle(cornerRadius: TrailLayout.controlRadius, style: .continuous)
                    .strokeBorder(focused ? theme.accent : TrailTheme.ink.opacity(TrailPalette.controlBorderOpacity),
                                  lineWidth: focused ? TrailLayout.focusBorderWidth : TrailLayout.controlBorderWidth)
            }
            .allowsHitTesting(false)
    }
}

struct TrailButtonStyle: ButtonStyle {
    let theme: TrailTheme
    var prominent = false
    var row = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(TrailTypography.action)
            .padding(.horizontal, row ? 0 : TrailLayout.controlHorizontalPadding)
            .frame(minHeight: TrailLayout.touchTarget)
            .foregroundStyle(prominent ? TrailPalette.onAccent : TrailTheme.ink)
            .background {
                RoundedRectangle(cornerRadius: row ? TrailLayout.panelRadius : TrailLayout.controlRadius, style: .continuous)
                    .fill(prominent ? theme.accent : theme.accent.opacity(configuration.isPressed ? TrailPalette.controlPressedOpacity : hovering ? TrailPalette.controlHoverOpacity : 0))
            }
            .overlay {
                if !prominent && !row {
                    RoundedRectangle(cornerRadius: TrailLayout.controlRadius, style: .continuous)
                        .strokeBorder(TrailTheme.ink.opacity(TrailPalette.controlBorderOpacity), lineWidth: TrailLayout.controlBorderWidth)
                }
            }
            .brightness(prominent && configuration.isPressed ? -TrailPalette.controlPressedOpacity : 0)
            .opacity(enabled ? 1 : TrailPalette.disabledOpacity)
            .scaleEffect(configuration.isPressed && !reduceMotion ? TrailMotion.pressedScale : 1)
            .animation(reduceMotion ? nil : (configuration.isPressed ? TrailMotion.press : TrailMotion.settle), value: configuration.isPressed)
            .animation(reduceMotion ? nil : TrailMotion.press, value: hovering)
            .onHover { hovering = $0 && enabled }
            .contentShape(Rectangle())
    }
}

#if EXPORT_CHECK
struct TrailControlBoundsKey: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}
#endif

extension View {
    @ViewBuilder func trailControlBounds(_ id: String) -> some View {
        #if EXPORT_CHECK
        self.anchorPreference(key: TrailControlBoundsKey.self, value: .bounds) { [id: $0] }
        #else
        self
        #endif
    }

    @ViewBuilder func trailObserveControlBounds(_ observer: (([String: CGRect]) -> Void)?) -> some View {
        #if EXPORT_CHECK
        self.overlayPreferenceValue(TrailControlBoundsKey.self) { anchors in
            GeometryReader { proxy in
                let bounds = anchors.mapValues { proxy[$0] }.merging(["viewport": CGRect(origin: .zero, size: proxy.size)]) { first, _ in first }
                Color.clear
                    .onAppear { observer?(bounds) }
                    .onChange(of: bounds) { _, value in observer?(value) }
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
        #else
        self
        #endif
    }

    func trailGroupedForm(theme: TrailTheme = .fieldJournal) -> some View {
        self.formStyle(.grouped).scrollContentBackground(.hidden).background(theme.paper)
    }

    @ViewBuilder func trailEditorGlass() -> some View {
        if #available(macOS 26.0, iOS 26.0, *) {
            self.glassEffect(.regular, in: Capsule())
        } else {
            self.background(.regularMaterial, in: Capsule())
                .overlay { Capsule().strokeBorder(.white.opacity(0.5), lineWidth: TrailLayout.paperBorderWidth) }
        }
    }

    @ViewBuilder func trailEditorPrimaryAction() -> some View {
        if #available(macOS 26.0, iOS 26.0, *) {
            self.buttonStyle(.glassProminent)
        } else {
            self.buttonStyle(.borderedProminent)
        }
    }
}

struct EditorNewNoteLabelStyle: LabelStyle {
    let compact: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: TrailLayout.toolbarSpacing) {
            configuration.icon
            if !compact { configuration.title }
        }
    }
}

// Shared destructive note action; keep its label and symbol visible in popovers.
struct DeleteNoteButton: View {
    let action: () -> Void

    var body: some View {
        Button(role: .destructive, action: action) {
            Label("Move to Trash…", systemImage: "trash")
                .foregroundStyle(TrailPalette.error)
        }
        .tint(TrailPalette.error)
        .accessibilityLabel("Move Note to Trash")
    }
}
