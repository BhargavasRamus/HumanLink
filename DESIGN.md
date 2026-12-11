# HumanTrail design rules

The implementation source is `AppDesign.swift`. Use its typography, palette and layout values in app screens, native text editors and PDF exports. Add a named rule there before introducing a new reusable font, color or dimension.

## Typography

App interface text uses **Helvetica Neue** in Regular, Medium, Bold and Italic. Typed journal paragraphs use the bundled **Courier Prime** typewriter family in Regular, Bold and Italic; the subtitle uses Regular at its larger preset size. SF Symbols remain icons. Imported photos and handwritten strokes retain their original appearance. Operating-system window chrome, menus and native Apple drawing controls follow the platform.

| Setting / content | Default | Face | Rule |
| --- | --- | --- | --- |
| Journal title paragraph | 26 pt | Courier Prime Bold | Fixed size; shared ruled baseline |
| Journal subtitle paragraph | 21 pt | Courier Prime Regular | Fixed size; shared ruled baseline |
| Journal body paragraph | 18 pt | Courier Prime Regular | Fixed size; wraps at the paper margin |
| Journal quote paragraph | 18 pt | Courier Prime Italic | Fixed size; 16 pt paragraph indent |
| Editor toolbar | 13 pt | Medium | One row; use icons when labels cannot fit |
| Home and library actions | 14 pt | Medium | Scales with body text style |
| General UI / settings | 14 pt on Mac; 17 pt on iOS | Regular | Scales with the platform body text style |
| Popover heading / note index / thread card title | 17 pt | Medium | Scales with headline text style |
| Supporting UI label | 14 pt | Regular | Scales with subheadline text style |
| Note title field / privacy screen | 20 pt | Medium | Scales with title text style |
| Captions / note preview | 12 pt | Regular | Scales with caption text style |
| Status / settings explanation | 13 pt | Regular | Scales with footnote text style |
| Folio / section label | 11 pt | Medium | Uppercase with 1.5 pt tracking |
| Empty-state title | 32 pt | Bold | Scales with large-title text style |
| PDF note title | 26 pt | Medium | Fixed export size |
| PDF research question | 16 pt | Regular | Fixed export size |
| Evidence-card title | 17 pt | Medium | Fixed logical size, scales with board zoom |
| Evidence-card body | 13 pt | Regular | Fixed logical size, scales with board zoom |
| Evidence-card metadata | 10 pt | Medium | Fixed logical size, scales with board zoom |
| Board note | 16 pt | Regular | Fixed board coordinates; full text in its editor |
| Thread explanation strip | 12 pt | Regular | One line along its relationship; full text in the story panel and review dialog |

UI accessibility scaling does not change a journal's paper coordinates or stored paragraph sizes. Text entered or pasted into a journal is normalized to the selected paragraph preset. Courier Prime is registered from the bundled Fonts folder for editing, static reading and PDF export; its SIL Open Font License is included there. Existing journal text adopts the typewriter face without changing its stored content or paragraph roles. Switching between Type and Write keeps the page zoom and paragraph sizes stable.

## Colors

`TrailPalette` is the single source for color values. Both appearances share the burgundy action accent (`#7B3048`); standalone dialogs use the same tint. Use `theme.accent` for actions and selection, `primaryText` for reading, and `secondaryText` for supporting information. Status colors carry meaning and accompany text. Writing colors are user-selected ink, not UI status indicators.

| Role | Value |
| --- | --- |
| Primary text / journal typing | `#382417` |
| Secondary text | `#5C422E` |
| Error / destructive status | `#B8261F` |
| Success | `#296E45` |
| Manual / approved thread | `#C71F29` · solid line and confirmation label |
| AI suggested thread | `#F5B814` · dashed line and “Needs approval” label |
| Evidence-board cork | `#A88257` to `#C9A878` |
| Evidence paper / photo paper | `#FAF2D9` / `#FCFAED` |
| Text on a filled accent control | White |
| Selection background | Theme accent at 12% opacity |
| Paper ruling | Primary ink at 12% opacity; 0.5 pt stroke |
| Margin ruling | Theme accent at 19% opacity; 0.65 pt stroke |
| Paper border | Primary ink at 10% opacity; 0.65 pt stroke |

| Theme | Surface | Corner | Paper | Accent |
| --- | --- | --- | --- | --- |
| Field Journal | `#DDD0BC` | `#F0E7D7` | `#FBF8F0` | `#7B3048` |
| Expedition Desk | `#C9BDA8` | `#E4DCCB` | `#F5F2E9` | `#7B3048` |

Available ink colors are Brown (`#996633`), Black (`#000000`), Blue (`#1F4AAB`), Red (`#B8261F`), Green (`#296E45`) and Yellow (`#F0B014`). Pencil and highlighter transparency comes from the selected writing tool.

## Placement and spacing

All dimensions below are logical points, before fitting the paper to the viewport.

| Element | Position / dimension | Behavior |
| --- | --- | --- |
| Editor toolbar | Centered above the page; 44 pt row with 4 pt vertical padding; standard capsule up to 680 pt, wide up to 880 pt | Size the capsule to its density within the 940 pt container. Native Liquid Glass on macOS/iOS 26+, regular material earlier; never stack settings above the page |
| Toolbar side padding | 8 pt | Shared on both sides |
| Toolbar gaps | 6 pt wide; 2 pt compact | Wide labels collapse to recognizable icons |
| Compact touch targets | At least 44 x 44 pt | Keep accessible names for icon-only controls |
| Toolbar order | Note details, pages, Read/Write/Type, editing tools, new note | The three mode buttons and capsule keep fixed positions and width. Compact modes show short Read/Write/Type text; roomier modes add icons. Read reserves disabled editing slots. Narrow layouts move Pages, Images, Undo and secondary actions into More while retaining 44 pt targets |
| Note details | Popover anchored to the document button | Title, question and group come first. Archive and Move to Trash stay separate; clearing is disclosed under Page actions. Page counts belong to Pages and the footer |
| Writing settings | Popover anchored to the pen button | Tool, color and thickness appear only when opened |
| Popover content | 300 pt wide; 18 pt padding | 16 pt section gaps and 14 pt field gaps |
| New note | Far right of the editor toolbar | Dedicated native prominent capsule; keeps the 44 pt hit target |
| Library | Sidebar outside the writing canvas | Opening a note focuses detail below 1000 pt window width; roomier windows retain the user's sidebar preference. Native sidebar/back controls remain available |
| Page viewport | 12 pt inset | Center the paper horizontally; scroll within a short viewport and navigate overflowing sheets |
| Page footer | Previous, Page x of y, Next, Add Page; at least 44 pt action targets | Outside the paper scroll viewport so navigation remains reachable in Write. Add Page collapses to a labeled accessible icon on narrow widths |
| Paper | Fixed 600 × 740 pt sheets | Fit the usable iPad width, including above 100% display scale; Mac stays at up to 100%. Preserve the same paper coordinates. Ivory grain, a soft binding shade and a 3 pt paper corner |
| Journal cover | 7 pt overhang at the left and bottom; 8 pt corners | Deep brown or forest green; editor only, behind the paper |
| Desk | Warm linen weave with a 4 pt pitch | Woven highlights stay faint; the paper remains the reading surface |
| First ruled line | y = 42 pt | Every later rule is 32 pt lower |
| Ruled-line ends | 19 pt from each page side | Keep decoration clear of the page edge |
| Margin rule | x = 48 pt in Field Journal; 34 pt in Expedition Desk | Decorative guide; typed text starts at x = 60 pt in both themes |
| Text baseline | 26 pt inside each 32 pt line fragment | Text starts at y = 16 pt so its first baseline is y = 42 pt |
| Text margins | Left 60 pt; right 20 pt; bottom 22 pt | Usable width is 520 pt; wrap without shrinking the font |
| Placed images | At least 12 pt inside the page edge | Move freely; preserve aspect ratio when resizing |
| Text around images | 12 pt clear space; usable fragments at least 80 pt wide | Flow through available space on either side, continue below, and keep every baseline on the shared ruling; editing and PDF use the same exclusions |
| New image size | Fit inside 260 x 300 pt, centered | Resize to at least 60 pt wide where available space permits |
| Image resize handle | 32 pt circle, offset 10 pt from the lower-right corner | Accent fill, white icon |
| Automatic sheet content | 21 ruled rows; y = 16–688 pt | Continue at the next sheet without changing fonts or stretching the paper; the 672 pt source stride preserves ruled alignment |
| PDF paper | Exactly 600 × 740 pt | Same disjoint source windows as the editor; native searchable text, photos and ink retain their coordinates. Complete title/question stay in PDF metadata and a nonprinting Note Details annotation |
| Evidence-board cards | 222 pt wide; 212 pt text / 262 pt photo height | Pins anchor the threads; small stable paper rotations create a clipping-board appearance |
| Board note / marker | 240 × 174 pt paper; 3 pt pen / 22 pt highlighter before Bold | Local annotations share the board's world coordinates; highlighter uses 30% opacity |
| Evidence-board zoom | 12%–300% | Pan the background, drag cards, pinch to zoom or fit the entire graph; retain a manual viewport when resizing |
| Thread explanation strips | Up to 320 pt wide; one line | Rotate along the actual thread and open its review dialog on selection |
| Story inspector | Ideal 310 pt width on Mac | Opens explicitly; shows the actual reading path and adjacent relationships; adapts to a sheet on iPhone/iPad |
| Library sidebar | 240–360 pt, ideal 280 pt | Search, collections, note previews and save status remain outside the writing canvas |
| Home content | Maximum 960 pt workspace; 560 pt reading column | Latest pages precede Suggestions; two columns from 760 pt available content width, one column for accessibility text |
| Panels | 12 pt continuous corner, 0.75 pt ink border at 10% opacity | Paper at 72% opacity; faint 10 pt shadow |
| Home | 28 pt inset (16 pt compact), 16 pt populated section gaps, 18 pt note-row padding | Populated homes use the existing 20 pt field-title role and 28 pt brand mark; the empty state keeps its 32 pt hero and 30 pt gaps. Latest pages lead; Suggestions aligns beside them at useful widths |
| Buttons | 10 pt continuous corner, at least 44 pt high | Filled accent for primary actions; quiet border or hover tint for secondary actions |
| Sidebar | Paper overlay at 42% opacity | Focused search gets an accent border; selected collection keeps its tinted background |
| Standard dialogs | 500 pt width, minimum 520 pt height on Mac | Native grouped forms on opaque warm paper; mobile dialogs adapt to the available width |
| Input areas | 10 pt continuous corner; 0.75 pt ink border, 1.5 pt burgundy focus border | Source and draft editors use the shared paper surface and retain their accessible labels |
| Multiline action rows | 10 pt vertical inset | Connection summaries wrap; a chevron identifies navigation |

The library uses one scrolling surface for shelf, search, a collection selector, notes, Trash and save/recovery status. Collections stay in the selector regardless of their count. New Note and Journal Actions remain in native library chrome; exploration, settings and export share that labeled menu so utility controls do not displace the note list. The iOS library uses the inline title Journal. The Mac shelf filter and accessibility-sized mobile shelf filter use a menu; other mobile sizes use segments. Interface actions keep their accessible names and 44 pt touch targets.

Note Details and Writing Tools scroll vertically with the scalable body font, explicit Done actions and full-width 44 pt action targets. Every iPhone and compact-width iPad uses an adaptive sheet with an explicit dismissal action; roomier iPad and Mac layouts use anchored popovers up to 620 pt tall. The native title identifies the selected note; occasional export, exploration and settings actions live in the Note/Journal menu. Red Threads keeps collection, New Thread, Story and More directly reachable on narrow screens; AI requests, provider selection and finding a thought move to More as needed. Essential board commands never require horizontal scrolling.

## Interaction rules

AI Connections is a native grouped settings dialog in the library, Suggestions and Red Threads. Its provider picker offers ChatGPT, Gemini, Claude, OpenAI API and other compatible providers. ChatGPT shows a verified signed-in account; API providers show a user-named account/project connection and model, with an explicit key editor. Keep keys in SecureField controls and never show saved keys. The Suggestions screen shows the active provider, connection and model before requesting topics, and its disclosure names the actual recipient. Switching provider/account pauses automatic grouping. Connection labels must not imply that an API key verifies an email identity. Use the shared typography and dialog layout; paper controls and coordinates are unchanged.

Suggestions lives in the library, the home card and the Mac Journal menu, keeping the paper toolbar focused. Its scrollable content uses the shared 560 pt home width, Helvetica Neue roles, warm paper panels and 44 pt actions. The Mac dialog is 680 pt wide and at least 720 pt high; source input and draft editors start at 120 pt and 240 pt high. Mobile dialogs adapt to the available width, and import actions stack on narrow screens. Users choose source excerpts before requesting topics, then edit and approve each draft before it becomes a journal note. Source quotes remain visible in review. Starter prompts work without a connection. Show import/request errors inline and saving recovery alongside an added note; cancellation and the existing inactive-scene privacy shield apply throughout.

Red Threads opens full-screen on iPhone/iPad and in a resizable sheet on Mac. Its compact header keeps collection and actions together when space permits; selecting a thought does not automatically open the story panel. The Red Threads board shows the full graph of notes and cross-connections on a cork surface. All cards use the shared typography; board-only text is fixed in its logical canvas coordinates (17 pt Medium title, 13 pt body, 10 pt Medium metadata, 12 pt thread explanations) and scales with board zoom. The journal's existing paragraph presets and paper geometry are unchanged. Photos are thumbnails of the note's own images. Pins can be dragged to create manual connections; paper cards can be moved independently, and their positions persist locally.

Manual and approved threads are solid red, while pending suggestions are dashed yellow. Explanations sit along the strings as single-line paper strips. The story inspector uses normal scalable UI typography and follows actual links; it does not generate a fictional narrative. VoiceOver actions expose card selection, opening notes and moving cards. Thumbnail caching and viewport culling limit work while moving through a larger board.

The board's Markup palette provides Move, Pen, Highlighter, Circle, Eraser, color/thickness, board notes and undo/redo. Drawing captures the pointer above cards and strings only while a drawing tool is active; Move and Done restore normal board navigation. Highlights stay translucent and circles outline a dragged area. Erasing cuts only the touched portions of board ink and circle outlines, preserving the rest; each eraser drag is one undoable action. Additional board notes can be edited, dragged and deleted. Markup and note positions are encrypted locally, scoped to All Thoughts or the chosen collection, and remain fixed while panning or zooming. Fit All includes markup. Undo/redo lasts for the current board session; it never changes journal contents or thread approval.

Library search stays local. A failed save exposes a retry action, and a journal that could not be opened exposes a recovery action in both the library and detail pane. On iPhone/iPad, the inactive-scene privacy cover applies to the journal, thread board, dialogs and note details. AI grouping pauses while the scene is inactive.

The library starts in Active and offers a compact Active / Archive / All Notes switch above search. Collections and counts follow this selection; search follows both the library and collection, with Search All Notes expanding the current query to every note. Archive Note and Restore to Active live in Note Details, library context menus and leading swipe actions. Archived results show a labeled archive icon. Archiving preserves pages, groups, offline availability and Red Threads, and its status syncs with the note. New notes always enter Active. Archive controls stay outside the paper toolbar; archiving never changes paper coordinates or turns notes into cloud-only copies.

Trash is a separate library row with a count and a native dialog. Show the note title, deletion/removal dates and Restore/Delete Permanently controls with 44 pt targets. Keep all page contents out of the writing canvas while trashed. Retain notes for 30 days from deletion and sync encrypted Trash when iCloud sync is enabled. Permanent deletion and Empty Trash each require their own confirmation; restoring returns a complete note to All Notes. Reuse shared fonts, colors and dialog spacing, with no changes to paper coordinates.

Storage & Privacy shows the number of full local note copies and an iCloud recovery section. Direct iCloud record or zone deletion pauses sync and preserves downloaded notes. Restore iCloud from This Device confirms the upload count before rebuilding cloud copies and resuming sync. Explain that notes never downloaded cannot be restored from this device. Keep recovery controls outside the editor toolbar.

- A note contains ordered source sections with explicit manual breaks. Text overflow automatically creates fixed-height visible sheets; the Pages menu counts and navigates all of them. Add Page inserts a deliberate blank section; New Note remains a separate visible action. Automatic sheet changes keep the native full-source editor, keyboard, selection and Undo history. Existing long text, photos and ink are displayed through disjoint ruled-row windows without rewriting the original content. The first source window is y = 0–688; subsequent windows are 672 pt tall, displayed at y = 16–688. Their source offsets advance by 672 so legacy handwriting and photos remain aligned with text. Clearing affects the visible sheet. PDF export uses exactly these same windows, including manual blank sheets; metadata does not enlarge the paper.
- Keep frequent actions in the floating toolbar. Use three directly selectable Read/Write/Type buttons at every width. Show labels when space permits and accessible symbols on narrow screens. Choose toolbar density from the viewport width alone; changing mode must not move or resize its controls. Put metadata and detailed settings in anchored popovers.
- Give the journal its character through warm linen, ivory paper, a restrained cover edge and a soft paper shadow. Keep the red-thread board's cork, pins and relationship colors distinct. Glass belongs to the controls; the writing surface stays opaque.
- Use familiar SF Symbols with short labels on wide screens, plus tooltips and accessible names. Keep writing, typing, images and new-note actions visually distinct.
- Highlight only the active input/tool state. Use the selected ink color on the pen control as a preview.
- The app writing palette owns input while Apple Drawing Tools is hidden: detach the native picker observer, restore the app tool and enable ink only in Write. When Apple Drawing Tools is visible, PencilKit owns its tool selection, including navigation items that intentionally do not draw. Keep the same canvas, drawing and undo history across mode/tool ownership changes.
- Writing Tools includes Pen, Pencil, Highlighter and Eraser in the existing popover. The eraser cuts only the touched portion of the ink, preserving the remaining stroke sections, and shows a size control in place of ink colors. Use the theme accent for its toolbar icon. Undo restores a complete erasing gesture; erasing leaves text, images and paper ruling intact. Mac shows a size ring while erasing; iPhone/iPad use PencilKit's bitmap eraser. Save and PDF export use the resulting ink, without paper-colored cover strokes.
- Keep destructive clearing and image removal away from the main writing actions. Clearing ink, clearing typed text and moving a whole note to Trash require confirmation. Move to Trash is available in Note Details, More Page Actions and the library context/swipe actions. Use the destructive red palette color and the trash symbol for Move to Trash. Selected images show a compact trash button while arranging.
- In Type mode, clicking or tapping an unused ruled row creates empty paragraphs up to that position. Text reflows around image bounds whenever images move, resize or are removed, including in Write mode and PDF export.
- Show guidance only while arranging images, and show errors only when an action fails. Neither takes permanent space above the page.
- Changes to fonts must pass the ruled-baseline checks. Changes to page geometry must stay consistent between editing, placement and PDF export.

## Motion, feedback and responsiveness

Button presses settle in 100 ms and release in 180 ms with no extra bounce. Pointer hover adds a faint accent tint. Reduce Motion removes scaling and animated transitions; actions still update immediately. Sidebar dismissal and note changes use a short 200 ms transition; mode selection changes only the highlight over 140 ms. Context tools fade within fixed slots; the toolbar and its symbols never morph or shift when modes change. Do not animate live ink, typing, paper zoom or text reflow.

On iPhone/iPad, use a light selection haptic for an intentional tool, color, paragraph-style or collection change. Use a soft impact for a new page, a completed image/card placement, or confirming a thread. Prepare feedback while the editor is active. Do not vibrate for keystrokes, caret movement, live drags, search, autosave or background sync. On Macs with a compatible trackpad, completed image/card placements use native alignment feedback. Ordinary Mac buttons keep native feedback.

Cache typed-page measurement only within each editor, keyed by the actual text, paragraph presets and image bounds. Reuse TextKit layout for small edits and normalize only edited paragraphs, preserving native text composition and Undo. Render native typing and cached reading text at the displayed iPad paper density, within the existing raster-pixel limit. Reuse the text raster across mode changes when those inputs and page height are unchanged. Cache decoded photos within their views and ink height by the actual drawing contents, so menu and tool changes do not decode them again. Overflow changes the derived sheet count rather than the paper size. Cache keys for reading rasters include the selected source offset. Ink and photo input stay inside the current content band. These caches are released with the editor and never persist note contents outside journal storage.

## Reading and editing

Existing notes open in **Read**. **New Note** and **Start Writing** open in **Write** so intentional capture is ready immediately. Reopening any saved note, including a blank one, returns to Read. Add Page intentionally enables Write on the new sheet; navigating existing sheets keeps the selected mode. The Read/Write/Type button group is the single mode control: Read allows scrolling while ink input is disabled; Write enables ink; Type enables the text editor. Switching modes keeps the paper coordinates and scroll container unchanged.

Read disables drawing at both the SwiftUI gesture layer and the native PencilKit canvas. Image positioning and image paste/import are inactive. The text editor and keyboard are removed, Apple drawing tools close, and note details display a read-only summary with an explicit Edit Note action. Editing controls appear only in Write or Type. Ink Undo and Clear remain available in both editing modes. Mode changes retain ink Undo history. Pending image imports cannot modify a note after returning to Read.

## Feature-screen consistency

Settings for AI connections, groups, storage, board notes and threads use the shared grouped-form paper surface and action tint. Supporting explanations use secondary text and native section footers where practical. Connection creation has a clear burgundy primary action; destructive connection removal stays explicitly red. API-key fields remain secure and distinguish an optional replacement key from a required new key.

Suggestions separates source input and draft setup into matching paper panels. Source and draft text areas show a quiet border and a burgundy focus border. The provider/account/model summary stays readable in its own navigation row. Selection and character counts use monospaced digits. The latest compact editor fallback gathers Images, Undo and page actions in More without shrinking touch targets or moving paper coordinates.

AI Connections includes an Across Your Devices section with an honest sharing status and Check Shared Connections action. Distinguish a shared ChatGPT registration from an authorized device session. Show the iPhone authorization limitation explicitly. Keep API keys hidden, require explicit selection of an imported API connection, and explain that Keychain sharing is separate from journal sync. Use the existing grouped-form typography and spacing.

ChatGPT device pairing is a grouped settings sheet, outside the paper toolbar. On iPhone/iPad, create/share a public request, show the complete verification code and expiry, import the encrypted authorization, and explicitly review/accept the verified account. On Mac, import the public request and require an unchecked-by-default code-match confirmation before authorizing a new session. Export only authenticated ciphertext. Preserve the outgoing encrypted response through the browser privacy handoff, clear transient review state on inactivity, and keep code comparison, cancellation and expiry accessible. Use shared Helvetica Neue roles, normal grouped forms and existing action styles.
