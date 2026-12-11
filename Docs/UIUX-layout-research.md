# HumanTrail adaptive layout research

Research date: 11 December 2026. Scope: iPhone, iPad and Mac navigation, library, home, editing controls, contextual panels and Red Threads. The existing palette, interface font roles and journal paper coordinates are constraints.

## Finding

The main usability problem is how controls compete with notes. The original iPhone library gives permanent space to creation, Suggestions, shelf selection, search, Red Threads and status/settings. It then lists every collection before the first note. In a native 390-point iPhone simulator with six synthetic notes and thirteen collections, the initial library showed **zero note rows**. The revised arrangement shows **five rows** under the same conditions.

On iPad and Mac, opening any note previously hid the library even when the window had room for both library and paper. Red Threads also offered several equally prominent commands and could move essential actions into a horizontally scrolling row. Note details and writing settings forced fixed-width popovers on phones.

These findings come from a task-based expert audit of the current SwiftUI code, source-backed platform research and native synthetic screen inspection. They are not results from recruited-user usability sessions. No personal journals, saved credentials, sign-ins or live AI requests were used.

## Research and interpretation

| Apple source | Evidence relevant to this app | HumanTrail decision |
| --- | --- | --- |
| [Layout](https://developer.apple.com/design/human-interface-guidelines/layout) | Adapt to available space, text size and safe areas; reveal secondary choices progressively. | Use measured window width and accessibility text size. Keep paper coordinates independent from the surrounding layout. |
| [Sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars) | Keep navigation discoverable and give people control over sidebar visibility. | Preserve the sidebar preference in roomy workspaces; retain native sidebar and back controls. |
| [NavigationSplitView](https://developer.apple.com/documentation/swiftui/navigationsplitview) | Split columns collapse into compact navigation. The preferred compact column governs which column appears when collapsed. | Explicitly route opened/new notes into compact detail. Use the native split view for navigation rather than custom back controls. |
| [Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars) | Prioritize frequent commands, group related actions and avoid overcrowding. | Keep direct Read/Write/Type and New Note controls; consolidate occasional journal commands and board actions into menus. |
| [Popovers](https://developer.apple.com/design/human-interface-guidelines/popovers), [Sheets](https://developer.apple.com/design/human-interface-guidelines/sheets) | Temporary contextual tasks should have an appropriate presentation and clear dismissal. | Scrollable details/writing settings use sheets on phones or compact layouts and anchored popovers on roomy screens. |
| [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility), [Keyboards](https://developer.apple.com/design/human-interface-guidelines/keyboards/) | Support readable text, comfortable controls, accessible names and keyboard alternatives. | Preserve the app's 44-point target floor, selected-mode announcements, native shortcuts and scrolling at larger text sizes. |

The 1,000-point workspace threshold and 760-point home-column threshold are HumanTrail design choices, not Apple-prescribed values. The workspace threshold allows an approximately 280-point sidebar beside the existing paper and controls. A narrow iPad window follows the same space-based policy as a small Mac window.

## Implemented information hierarchy

| Area | Arrangement | Why |
| --- | --- | --- |
| iPhone library | Visible native New Note action; shelf, search and collection selector; notes; scrolling save/recovery status. | Collection count no longer determines how far people must scroll to reach notes. |
| iPad/Mac workspace | Library and paper can coexist in roomy windows. Narrow note selection focuses detail; enlarging restores the roomy sidebar preference. | Uses available space and reduces repeated sidebar reopening. |
| Home | Populated journals use the existing smaller title role and tighter spacing; latest pages precede Suggestions. Wide detail areas place latest pages beside exploration; accessibility text uses one reading column. | Resuming a note takes priority over discovering another feature. |
| Journal chrome | Concise selected-note title and a grouped Note/Journal actions menu for export and occasional destinations. | Makes note identity visible and reduces competing global toolbar controls. |
| Editor | Centered, density-sized toolbar, direct textual Read/Write/Type on compact screens, fixed mode slots and direct New Note. Always-visible page navigation sits below the viewport. Secondary tools move to More before targets shrink. | Mode changes remain predictable and the paper remains the focus. |
| Details/writing settings | Metadata leads; clearing is disclosed under Page actions; archive and Trash remain separate. Scrollable content has explicit Done dismissal and adaptive sheets/popovers. | Small screens, keyboards and larger text can reduce available space. |
| Red Threads | Collection, New Thread, Story and More remain directly reachable. Wide layouts can also show Find AI Connections. Progress and Cancel remain visible during requests. | Essential actions no longer require horizontal scrolling; provider and search actions remain discoverable. |

Menu grouping adds one tap for occasional actions. Collapsing collections reduces at-a-glance collection browsing, while retaining their counts and management in the selector. These trade-offs give notes more consistent space on every device.

## Validation

The complete 18-check synthetic regression suite passed on the branch based on current origin/main, including Trash, storage/security, pagination/viewports, providers, pairing and PDF exports. After the final panel-font and toolbar-placement refinements, both Release targets and the focused rendered-layout checks passed again. The layout suite measures rendered SwiftUI control bounds instead of testing only breakpoint arithmetic. Its synthetic collection test compares the first note position with zero and one hundred collections.

- Required commands: `./Scripts/check.sh` and the `JournalLayoutChecks` executable included by that script.
- Width coverage: 320, 375, 390, 600, 834, 1,024 and 1,194 points; Read, Write and Type.
- Native visual coverage: 390-point iPhone, 834-point iPad and 1032-point iPad previews; library, selected-note workspace, editor, board and contextual sheets. The mounted 834-point note-open probe settled on detail-only; the 1032-point workspace kept the sidebar. Mac-hosted home/library/editor views were also inspected.
- Native accessibility-extra-large text: library menus retained labels and stacked; the group selector wrapped; details and writing-tool actions scaled and retained 44-point targets. Note/Journal Actions appeared in the active detail toolbar and compact library.
- Both-theme synthetic PDF samples were rendered and visually inspected for readable typewriter faces, aligned ruling, margins and page numbering. The viewport and export implementations were preserved.
- Palette and typography definitions are compared against the initial checkout. Journal font sizes, ruled baselines, text/image coordinates and export geometry are not changed by this task.

Physical Apple Pencil feel, long-page finger/Pencil navigation, software-keyboard obstruction, hardware keyboard/VoiceOver traversal and gesture-driven Back/rotation still require manual acceptance testing. Simulator snapshots and Mac-hosted geometry checks do not establish those behaviors. Existing authentication, account pairing, sync and AI consent behavior are outside this layout revision.

## Follow-up: design polish and native ink input

The follow-up reduces duplicated destinations above library notes, uses inline Journal navigation on iOS, tightens populated Home spacing, centers the toolbar at a width appropriate to its control density, and labels compact Read/Write/Type modes. Page navigation remains reachable while drawing. Note Details separates metadata, archive, clearing and Trash. Red Threads gives its collection selector a visible chevron. These changes preserve the palette, font definitions and all paper coordinates.

A new synthetic UIKit/XCTest app exercises a real finger drag through the production editor. The previously published source accepted the Write selection and reported an enabled, hit-testable canvas, but created zero strokes; a plain PencilKit control on the same simulator accepted strokes. This demonstrates why rendered geometry checks alone did not cover the reported defect. The harness keeps its diagnostics outside the editor state graph and counts both native strokes, bound strokes and save callbacks.

The capture failure comes from the empty drawing's `CGRect.null` bounds: its `maxY` is infinity. Using that value as `PKCanvasView.contentSize.height` produced nonfinite native geometry. The fix ignores empty/nonfinite ink bounds and keeps content size and offset updates change-based. An independent native iPad experiment changed only this calculation: the original produced zero strokes and no drawing callbacks; the finite guard captured a stroke and called the drawing delegate. Scrolling, scaling, clipping and masking variants worked with finite geometry.

Apple documents that observing a native tool picker can change a canvas's drawing-enabled state independently of UIView interaction. The custom toolbar must explicitly own input while the native picker is hidden; a visible native picker may intentionally select a non-inking item. See [PKCanvasView.isDrawingEnabled](https://developer.apple.com/documentation/pencilkit/pkcanvasview/isdrawingenabled) and [WWDC24 PencilKit tool-picker behavior](https://developer.apple.com/videos/play/wwdc2024/10214/?time=358). The drawing regression verifies effective native input in addition to these state flags.

Final native ink validation: all five XCTest cases passed on both the iPhone 17e and iPad Pro 11-inch (M5) simulators. The cases cover actual finger strokes and save callbacks, Read safety and returning to Write, Undo and independent manual pages, continuation viewport offsets and capture, recovery of a deliberately disabled native drawing state on the same mounted canvas, and a bare PencilKit control. Physical Apple Pencil pressure/palm rejection remains a device acceptance check.

The final native panel review found that an iPad popover reports a compact local size class even when its presenting editor has room. Presentation intent now comes from the editor rather than that popover-local trait. In the native fixture, Writing Tools changed from a 220 × 555-point presentation with 194 points of trailing space to a 300 × 335-point popover ending at the existing 18-point padding. Intrinsic vertical fitting retains the 620-point ceiling and scrolling fallback; compact phone/iPad presentations retain their full-height scrolling sheet.

The full 18-check suite and both Release builds passed with the ink repair. The subsequent panel-only refinement is verified with repeated platform builds, rendered layout checks and an additional real finger-input test after choosing an ink color and dismissing Writing Tools.
