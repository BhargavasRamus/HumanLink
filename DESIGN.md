# HumanTrail design rules

The implementation source is `AppDesign.swift`. Use its typography, palette and layout values in app screens, native text editors and PDF exports. Add a named rule there before introducing a new reusable font, color or dimension.

## Typography

All app-owned text uses **Helvetica Neue**. Use its Regular, Medium, Bold and Italic faces; SF Symbols remain icons. Imported photos and handwritten strokes retain their original appearance. Operating-system window chrome, menus and native Apple drawing controls follow the platform.

| Setting / content | Default | Face | Rule |
| --- | --- | --- | --- |
| Journal title paragraph | 26 pt | Bold | Fixed size; shared ruled baseline |
| Journal subtitle paragraph | 21 pt | Medium | Fixed size; shared ruled baseline |
| Journal body paragraph | 18 pt | Regular | Fixed size; wraps at the paper margin |
| Journal quote paragraph | 18 pt | Italic | Fixed size; 16 pt paragraph indent |
| Editor toolbar | 13 pt | Medium | One row; use icons when labels cannot fit |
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
| Thread explanation strip | 12 pt | Regular | One line along its relationship; full text in the story panel and review dialog |

UI accessibility scaling does not change a journal's paper coordinates or stored paragraph sizes. Text entered or pasted into a journal is normalized to the selected paragraph preset. Switching between Type and Write keeps the page zoom and paragraph sizes stable.

## Colors

`TrailPalette` is the single source for color values. Use `theme.accent` for actions and selection, `primaryText` for reading, and `secondaryText` for supporting information. Status colors carry meaning and accompany text. Writing colors are user-selected ink, not UI status indicators.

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
| Field Journal | `#DDD0BC` | `#F0E7D7` | `#FBF8F0` | `#7A2E1F` |
| Expedition Desk | `#C9BDA8` | `#E4DCCB` | `#F5F2E9` | `#2B4F40` |

Available ink colors are Brown (`#996633`), Black (`#000000`), Blue (`#1F4AAB`), Red (`#B8261F`), Green (`#296E45`) and Yellow (`#F0B014`). Pencil and highlighter transparency comes from the selected writing tool.

## Placement and spacing

All dimensions below are logical points, before fitting the paper to the viewport.

| Element | Position / dimension | Behavior |
| --- | --- | --- |
| Editor toolbar | Floating above the page; 44 pt row with 4 pt vertical padding; up to 940 pt wide | One capsule with native Liquid Glass on macOS/iOS 26+, regular material on earlier systems; never stack settings above the page |
| Toolbar side padding | 8 pt | Shared on both sides |
| Toolbar gaps | 6 pt wide; 2 pt compact | Wide labels collapse to recognizable icons |
| Compact touch targets | At least 44 x 44 pt | Keep accessible names for icon-only controls |
| Toolbar order | Note details, input mode, current tool/style, image, undo, more, new note | Omit More in compact mode; secondary actions remain in details/image menus |
| Note details | Popover anchored to the title/document button | Title, question, group and AI grouping appear only when opened |
| Writing settings | Popover anchored to the pen button | Tool, color and thickness appear only when opened |
| Popover content | 300 pt wide; 18 pt padding | 16 pt section gaps and 14 pt field gaps |
| New note | Far right of the editor toolbar | Dedicated native prominent capsule; keeps the 44 pt hit target |
| Library | Sidebar outside the writing canvas | Hides when a note opens; the native sidebar button restores it |
| Page viewport | 12 pt inset | Center the paper horizontally; scroll longer content vertically |
| Paper | 600 pt wide; minimum 740 pt high | Fit width up to 100% zoom; preserve page coordinates. Ivory grain, a soft binding shade and a 3 pt paper corner |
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
| PDF page margin | 32 pt | Uses the same paper width, text layout and image coordinates as the editor |
| Evidence-board cards | 222 pt wide; 212 pt text / 262 pt photo height | Pins anchor the threads; small stable paper rotations create a clipping-board appearance |
| Evidence-board zoom | 12%–180% | Pan the background, drag cards, pinch to zoom or fit the entire graph |
| Thread explanation strips | Up to 320 pt wide; one line | Rotate along the actual thread and open its review dialog on selection |
| Story inspector | Ideal 310 pt width on Mac | Shows the actual reading path and adjacent relationships; adapts to a sheet on iPhone/iPad |
| Library sidebar | 240–360 pt, ideal 280 pt | Search, collections, note previews and save status remain outside the writing canvas |
| Home content | Maximum 560 pt width | Actions stack when horizontal space is limited |
| Panels | 12 pt corner radius, 16 pt padding | Used for library search and home note cards |
| Standard dialogs | 500 pt width, minimum 520 pt height on Mac | Native grouped forms; mobile dialogs adapt to the available width |

## Interaction rules

The Red Threads board shows the full graph of notes and cross-connections on a cork surface. All cards use the shared typography; board-only text is fixed in its logical canvas coordinates (17 pt Medium title, 13 pt body, 10 pt Medium metadata, 12 pt thread explanations) and scales with board zoom. The journal's existing paragraph presets and paper geometry are unchanged. Photos are thumbnails of the note's own images. Pins can be dragged to create manual connections; paper cards can be moved independently, and their positions persist locally.

Manual and approved threads are solid red, while pending suggestions are dashed yellow. Explanations sit along the strings as single-line paper strips. The story inspector uses normal scalable UI typography and follows actual links; it does not generate a fictional narrative. VoiceOver actions expose card selection, opening notes and moving cards. Thumbnail caching and viewport culling limit work while moving through a larger board.

Library search stays local. A failed save exposes a retry action, and a journal that could not be opened exposes a recovery action in both the library and detail pane. On iPhone/iPad, the inactive-scene privacy cover applies to the journal, thread board, dialogs and note details. AI grouping pauses while the scene is inactive.

Storage & Privacy shows the number of full local note copies and an iCloud recovery section. Direct iCloud record or zone deletion pauses sync and preserves downloaded notes. Restore iCloud from This Device confirms the upload count before rebuilding cloud copies and resuming sync. Explain that notes never downloaded cannot be restored from this device. Keep recovery controls outside the editor toolbar.

- Keep frequent actions in the floating toolbar. Use a native segmented picker for Write/Type on wide screens, and the compact mode menu on small screens. Put metadata and detailed settings in anchored popovers.
- Give the journal its character through warm linen, ivory paper, a restrained cover edge and a soft paper shadow. Keep the red-thread board's cork, pins and relationship colors distinct. Glass belongs to the controls; the writing surface stays opaque.
- Use familiar SF Symbols with short labels on wide screens, plus tooltips and accessible names. Keep writing, typing, images and new-note actions visually distinct.
- Highlight only the active input/tool state. Use the selected ink color on the pen control as a preview.
- Keep destructive clearing and image removal away from the main writing actions. Clearing ink, clearing typed text and deleting a whole note require confirmation. Note deletion is available in Note Details, More Page Actions and the library context/swipe actions. Use the destructive red palette color and a filled × circle for the Delete Note action. Selected images show a compact trash button while arranging.
- In Type mode, clicking or tapping an unused ruled row creates empty paragraphs up to that position. Text reflows around image bounds whenever images move, resize or are removed, including in Write mode and PDF export.
- Show guidance only while arranging images, and show errors only when an action fails. Neither takes permanent space above the page.
- Changes to fonts must pass the ruled-baseline checks. Changes to page geometry must stay consistent between editing, placement and PDF export.
