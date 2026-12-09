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
| Text on a filled accent control | White |
| Selection background | Theme accent at 12% opacity |
| Paper ruling | Primary ink at 22% opacity |
| Margin ruling | Theme accent at 38% opacity |
| Paper border | Theme accent at 24% opacity |

| Theme | Surface | Corner | Paper | Accent |
| --- | --- | --- | --- | --- |
| Field Journal | `#E8D6B5` | `#F7EDD4` | `#FAF0D4` | `#7A2E1F` |
| Expedition Desk | `#C29E70` | `#D6BA8F` | `#FAF2DE` | `#2B4F40` |

Available ink colors are Brown (`#996633`), Black (`#000000`), Blue (`#1F4AAB`), Red (`#B8261F`), Green (`#296E45`) and Yellow (`#F0B014`). Pencil and highlighter transparency comes from the selected writing tool.

## Placement and spacing

All dimensions below are logical points, before fitting the paper to the viewport.

| Element | Position / dimension | Behavior |
| --- | --- | --- |
| Editor toolbar | Top of the editor; 44 pt row with 4 pt vertical padding | Exactly one row; never stack settings above the page |
| Toolbar side padding | 8 pt | Shared on both sides |
| Toolbar gaps | 6 pt wide; 2 pt compact | Wide labels collapse to recognizable icons |
| Compact touch targets | At least 44 x 44 pt | Keep accessible names for icon-only controls |
| Toolbar order | Note details, input mode, current tool/style, image, undo, more, new note | Omit More in compact mode; secondary actions remain in details/image menus |
| Note details | Popover anchored to the title/document button | Title, question, group and AI grouping appear only when opened |
| Writing settings | Popover anchored to the pen button | Tool, color and thickness appear only when opened |
| Popover content | 300 pt wide; 18 pt padding | 16 pt section gaps and 14 pt field gaps |
| New note | Far right of the editor toolbar | Remains a dedicated button |
| Library | Sidebar outside the writing canvas | Hides when a note opens; the native sidebar button restores it |
| Page viewport | 12 pt inset | Center the paper horizontally; scroll longer content vertically |
| Paper | 600 pt wide; minimum 740 pt high | Fit width up to 100% zoom; preserve page coordinates |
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
| Thread board cards | 224 x 176 pt | 560 pt connection span, 200 pt row spacing, 32 pt board padding |
| Library sidebar | 240–360 pt, ideal 280 pt | Search, collections, note previews and save status remain outside the writing canvas |
| Home content | Maximum 560 pt width | Actions stack when horizontal space is limited |
| Panels | 12 pt corner radius, 16 pt padding | Used for library search and home note cards |
| Standard dialogs | 500 pt width, minimum 520 pt height on Mac | Native grouped forms; mobile dialogs adapt to the available width |

## Interaction rules

The Red Threads board uses 224 × 176 pt note cards, 200 pt connection rows, a 560 pt thread span and 32 pt board padding (`TrailLayout.thread*`). Every connection carries one line explaining the relationship. Explanations use caption typography and open an editor on selection. On narrow screens or with accessibility text sizes, connections stack vertically. Only explicit approval or manual creation makes a thread red; editing a suggested explanation leaves it pending. Status text and dashed/solid line styles accompany the colors.

Library search stays local. A failed save exposes a retry action, and a journal that could not be opened exposes a recovery action in both the library and detail pane. On iPhone/iPad, the inactive-scene privacy cover applies to the journal, thread board, dialogs and note details. AI grouping pauses while the scene is inactive.

- Keep frequent actions in the toolbar. Put metadata and detailed settings in anchored popovers.
- Use familiar SF Symbols with short labels on wide screens, plus tooltips and accessible names. Keep writing, typing, images and new-note actions visually distinct.
- Highlight only the active input/tool state. Use the selected ink color on the pen control as a preview.
- Keep destructive clearing and image removal away from the main writing actions. Clearing ink, clearing typed text and deleting a whole note require confirmation. Note deletion is available in Note Details, More Page Actions and the library context/swipe actions. Use the destructive red palette color and a filled × circle for the Delete Note action. Selected images show a compact trash button while arranging.
- In Type mode, clicking or tapping an unused ruled row creates empty paragraphs up to that position. Text reflows around image bounds whenever images move, resize or are removed, including in Write mode and PDF export.
- Show guidance only while arranging images, and show errors only when an action fails. Neither takes permanent space above the page.
- Changes to fonts must pass the ruled-baseline checks. Changes to page geometry must stay consistent between editing, placement and PDF export.
