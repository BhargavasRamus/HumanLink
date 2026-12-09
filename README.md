# The Human Trail

A private SwiftUI field journal with encrypted local storage, optional encrypted iCloud sync, and optional ChatGPT features. No third-party packages or telemetry. Writing works without an account. ChatGPT features send text to OpenAI only when requested or when automatic grouping is enabled.

- Capture a field note with a title and a question.
- Open **Suggestions** from the library, the home card, or **Journal > Suggestions** on Mac (⇧⌘I). Turn selected conversations, reading, meeting notes and journal text into editable drafts, or use a starter prompt without an account.
- The writing desk pairs a subtle linen background with ivory paper, a colored journal-cover edge and lighter ruling. A floating native glass toolbar uses a segmented Read/Write/Type switch; older systems use a material toolbar.
- Controls respond with brief press and hover feedback, with Reduce Motion support. iPhone/iPad provide light haptics for deliberate selections and completed actions. The library highlights the active collection, and the home screen keeps your latest pages in one quiet paper panel.
- Existing notes open in **Read** so scrolling or swiping cannot leave ink marks, move images, or change text. Choose **Write** or **Type** in the same toolbar to edit; return to **Read** when finished. New Note and Start Writing open in Write; reopening a saved note returns to Read.
- Editing uses one compact icon toolbar. Open the note title/document icon for title, question and group. Pen settings open a small palette; typing shows the paragraph-style menu. Selecting a note hides the library to give the page more space. Use the sidebar icon in the window toolbar to return to notes and groups. Narrow screens use icons with accessible labels and 44-point touch targets.
- Handwrite on a lined page with Apple Pencil or touch on iPad/iPhone; use the mouse or trackpad on Mac.
- Choose Pen, Pencil or Highlighter, six ink colors, and stroke thickness. Choose Eraser in the same writing-tool popover and drag across handwriting to remove whole strokes; adjust Size to change its reach. Undo restores the strokes removed by one gesture. Typed text, images and paper ruling stay intact. iPhone/iPad also offer Apple Tools with the native drawing palette and selection tools.
- Switch to Type to enter journal text. Fixed paragraph presets are Title (26 pt), Subtitle (21 pt), Body (18 pt) and Quote (18 pt italic). Choose a preset for the current paragraph or selected paragraphs. Text wraps at the paper's right margin with every baseline on the 32-point ruling. Longer typed notes extend the page and can be scrolled in Type mode. The page zoom fits width, so changing input tools does not shrink the text.
- Continue the same note with **Add Page** below the paper or in the toolbar’s **Pages** menu. Each sheet keeps its own text, images and ink; the menu shows your page number and lets you move between sheets. PDF export includes all sheets in order, including blank ones. **+ New Note** creates a separate note. Existing notes stay intact as page one. A note supports up to 128 sheets. Create and rename your own groups in the library, filter the index by group, and assign notes from Note Details > Group.
- Add or paste multiple images directly onto the lined journal page using the Image menu. Choose Move & Resize Images, drag an image to position it, and drag its corner to resize while keeping its proportions. Select an image to reveal its Delete Image button. Choose Done, then Type: text flows through available space beside images and continues below them. Moving, resizing or deleting an image reflows the text. Click or tap an unused ruled row in Type mode to start text there. Clear ink leaves images intact.
- Delete a whole note from Note Details > Delete Note, More Page Actions, or its library context menu (swipe on iPhone/iPad). Confirming removes the note, text, images, ink and its connections. Clear Typed Text removes only the typed paragraphs; selected text can also be deleted normally in Type mode. Deletions save locally and sync as encrypted, content-free markers so an older offline copy cannot restore the note.
- Export a completed note or a blank journal template as a PDF for Goodnotes.
- Open **Red Threads** from the library or window toolbar to connect notes. Manual and approved connections are red; AI recommendations are yellow with a dashed line until approved. Each thread carries a short, editable explanation of what links the notes.
- Notes, original images, image placement, typed text, groups, threads and styled ink persist locally. Handwriting transcription is not available.

## Design rules

The library includes local search across titles, questions, typed text and group names, an Ungrouped collection, note previews and a count of AI thread suggestions awaiting review. The home screen opens an existing blank starter page or creates a new note. Groups are created and renamed through validated dialogs. On Mac, use Command-N for a new field note, Command-Shift-N for another journal window, and Command-Shift-L for Red Threads.

All windows share one journal and ChatGPT connection. Editor bindings follow note IDs across sync updates. Editing batches local saves after a short pause and flushes pending changes when leaving a note, deactivating the app or quitting on Mac. Save failures retain edits in memory and expose Retry Save; a locked journal offers Try Again after the device is unlocked.

All app-owned text uses Helvetica Neue. `AppDesign.swift` defines the shared font roles, theme colors, spacing, toolbar dimensions and paper coordinates. `DESIGN.md` maps each setting to its font, color and placement rules. Journal paragraph sizes and the 32-point ruling remain fixed.

## Run

To try the app locally on a Mac without setting up an Apple Developer signing identity:

```sh
./Scripts/run-local.sh
```

This builds and opens **HumanTrail Local**, an ad-hoc-signed Mac app with its own bundle ID, preferences, Keychain items and encrypted journal under `Application Support/HumanTrailLocal`. It starts with three marked sample notes, one red manual thread and one yellow sample suggestion. Approve the sample suggestion to try the color transition without making an AI request. Your existing HumanTrail journal and accounts remain separate.

iCloud is off in this build. Its compile-time local configuration uses the Mac login Keychain, so no Apple Developer team is needed. macOS may ask you to allow Keychain access after rebuilding; approve that prompt directly in macOS. Shipping builds continue to use the protected device Keychain. The two Keychain implementations are described in Apple's [Mac keychain technical note](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains).

Open HumanTrail.xcodeproj in full Xcode. Select HumanTrail and My Mac or an installed iPhone/iPad Simulator, then Run. The prototype targets macOS 14 and iOS/iPadOS 17 or newer. Command Line Tools alone cannot build the iOS app. The project deliberately disables signing; a physical-device build requires separate signing setup.

For the full Release build and regression checks, run `./Scripts/check.sh`. Editor cache invalidation and text-raster reuse checks can also be run with `env DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swiftc -D EXPORT_CHECK -parse-as-library *.swift Tests/JournalInteractionChecks.swift -o /tmp/humantrail-interaction-checks`, then `/tmp/humantrail-interaction-checks`. See `RELEASE.md` for signing, live service verification and distribution steps. `PRIVACY.md` describes the implemented data flows.

## Storage and privacy

Open **Storage & Privacy** in the library to enable sync or check its status. Sync is off by default. Notes save locally before any network request. Every downloaded note keeps a full encrypted copy on this device, including older notes, images and ink. Previous versions' cloud-only notes download automatically during sync when still available. Pausing sync keeps both local and existing iCloud copies.

Deleting records or all HumanTrail data directly from iCloud pauses sync and preserves downloaded local notes, groups and connections. In **Storage & Privacy > iCloud recovery**, choose **Restore iCloud from This Device** and confirm to recreate encrypted iCloud copies in the same Apple Account and resume sync. Recovery survives app restarts and detects missing records after an expired change token. Restoration merges readable existing cloud edits using the normal conflict protections. Notes never downloaded to this device cannot be recovered here; use another device that still has the content. Deleting the app/local data or losing the local encryption key also removes this recovery source. Intentional Delete Note actions inside HumanTrail continue to sync as deletion markers.

`JournalVault.swift` encrypts the local archive with AES-256-GCM and a device-only, unlocked-device Keychain key. Images, handwriting, typed text, group names and the index are inside the encrypted archive. On iPhone/iPad, files also use complete Data Protection, and the journal is covered while inactive to avoid readable app-switcher previews. Local files use owner-only permissions and are excluded from device backups. With sync off, the device holds the only copy. The app fails closed if keys are missing or locked; it never replaces a missing key while opening existing ciphertext.

`JournalCloud.swift` uses only the user's private CloudKit database. Each note, group and the connection graph is encrypted on-device before upload as a CloudKit asset. Separate cloud keys sync through iCloud Passwords & Keychain, which Apple documents as end-to-end encrypted even with standard iCloud protection: https://support.apple.com/en-us/102651. The key ID and cloud record IDs are opaque; note titles and content are not record fields. HumanTrail does not operate a journal server or hold a recovery key. Apple still sees service metadata such as record counts, sizes and sync times. An unlocked device/app can display the journal, and exported PDFs are readable files.

Use the same Apple Account and enable **iCloud Passwords & Keychain** on each device. A new device may need to wait for keys before it can decrypt downloads. Keep an Apple Account recovery method: HumanTrail cannot recover lost encryption keys. Account changes pause syncing and prevent uploading an existing journal to a different account. Simultaneous note edits preserve the remote version and a complete local conflict copy, including images and ink. Sync runs after edits settle, on foreground activation, every minute while active, or through **Sync Now**. Background push syncing is not configured.

Existing `journal.json` data migrates on first open. HumanTrail writes and verifies the encrypted replacement before removing the old plaintext file; a failed migration preserves the original. This cannot erase plaintext copies already captured in older backups or filesystem snapshots.

Red Threads metadata syncs separately from note bodies, so a connection can be edited while an older note is cloud-only. Offline edits to different connections merge, removals retain deletion markers, and conflicting edits to one explanation use modification time with a deterministic revision tie breaker. Device clocks should be accurate. Connections arriving before their notes are retained until both endpoints appear.

To activate live iCloud sync:

1. Select an Apple Developer team in Xcode and enable signing (`CODE_SIGNING_ALLOWED = YES`). The generated `HumanTrailICloudEnabled` setting follows this flag. The protected Keychain requires an appropriately signed app; unsigned builds are for compilation checks.
2. Register `private.humantrail.prototype` and enable iCloud / CloudKit for `iCloud.private.humantrail.prototype`. If changing identifiers, update the bundle ID, both entitlement files and `JournalCloudKit.containerID` together. Keep the same identifiers and Keychain access group on every device.
3. Use `HumanTrail.entitlements` on iOS and `HumanTrail-macOS.entitlements` on macOS. Debug uses the Development CloudKit environment; Release uses Production. Use the same environment on all devices being tested. The Mac app is sandboxed; network client/server access supports CloudKit and the existing ChatGPT authorization callback.
4. In the development container, initialize the `EncryptedJournal-v1` custom zone and `EncryptedItem` record type by enabling sync in the app. Its only content field is `payload` of type Asset. Deploy that schema to production before distributing a production build.
5. Test a signed build on two devices: create/edit offline on both, reconnect, check conflict copies, open an older cloud-only note, pause syncing, and switch iCloud accounts. Real account/key propagation has not been verified in this development environment.

Run the storage checks with injected test keys and a fake CloudKit transport (no real account or Keychain changes):

```sh
env DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swiftc -D EXPORT_CHECK -parse-as-library *.swift Tests/JournalStorageChecks.swift -o /private/tmp/humantrail-storage-checks -module-cache-path "$PWD/tmp/storage-module-cache"
/private/tmp/humantrail-storage-checks
```

## Smoke test

1. Create a new note using + New. Open Note Details to enter a title/question, close it, and draw two strokes; undo the second using the curved-arrow icon.
   Select Eraser in Writing Tools, erase a stroke, and Undo to restore it. Erase several strokes with one drag and check one Undo restores the entire gesture. Confirm nearby strokes, text, photos and ruling stay intact, then reopen and export a note with erased ink to verify it stays erased.
2. Choose Image > Choose from Photos and verify the picker opens. Cancel, reopen and select a photo; repeat to add another. Also try Choose Image Files and Paste Image. Move and resize the images independently, then choose Done and circle a feature with ink.
3. Open another note and return; then quit and launch. Title, question, image positions/sizes and ink should persist.
4. Choose More Page Actions > Clear Ink (or Note Details > Clear Ink on narrow screens) and confirm images remain intact. Choose Image > Move & Resize Images, select an image and use its trash button; other images should remain. Cancel Clear Typed Text once, then confirm it removes text while retaining images and ink.
5. Resize the Mac window or rotate a simulator: ink and images should stay aligned.
6. Add two pages to the same note with the Pages menu and Add Page below the paper. Type, draw and add images on different sheets, then switch back and verify that editing, clearing and Undo affect only the selected sheet. Quit and reopen to check all pages persist. Choose Export for Goodnotes > Export this note as PDF. Check the title, question, images and ink in the PDF. Cancel a second export and confirm the note is unchanged.
7. Export a blank journal template with each appearance. Import the PDF into Goodnotes and add handwriting.
8. Switch to Type and enter several sentences around left, right, centered and full-width images. Verify text uses space beside images, wraps below them, and stays on ruled lines. Move, resize and delete an image to verify reflow. Click/tap an empty ruled row below the text and start a paragraph there. Verify persistence and export, then select and delete some text. Switch back to Write and add pen, pencil and highlighter strokes with different colors and widths.
9. Add two named groups, assign notes and switch group filters. New Note should remain visible and create a note in the current group.
10. Check wide and narrow editor windows: controls stay in one row, the title and question stay tucked away, and pen settings and note details dismiss back to the page.
11. Create a disposable note with text, images, ink and a thread. Cancel Delete Note once, then confirm deletion from Note Details or the library. Reopen the app and verify it stays gone; delete the last note and create a new one. With two signed devices, delete while the other device is offline, then reconnect and verify the old note and its threads do not return.
12. With disposable data in a signed test build, sync notes containing text, images, ink, groups and threads. Delete a record and then the whole HumanTrail zone directly in iCloud. Sync should pause while all downloaded local content remains readable after restart. Confirm Storage & Privacy > Restore iCloud from This Device, then check the recreated content on a second device. Also verify recovery refuses a different Apple Account.

## ChatGPT subscription grouping

On Mac, choose ChatGPT Grouping > Continue with ChatGPT. In the browser, use an eligible ChatGPT Plus or Pro account and authorize HumanTrail to use your plan. No API key is required. You can choose from models returned for your account, review individual AI Group suggestions, or enable automatic grouping of ungrouped notes after typing pauses. AI can select an existing group or suggest a new topic group. Notes already assigned to a group are not automatically regrouped.

Requests include the current note's title, question, typed text and group names. Images and handwriting are not sent. The app uses the public Responses API with streaming and `store: false`; plan limits still apply. Registration uses PKCE, state and nonce validation, and signed identity verification against OpenAI's published keys. Credentials are stored in a device-only Keychain item. Existing file-based credentials migrate only after the Keychain replacement is verified, then the old connection file is removed. Signing out revokes the refresh session where possible and clears local tokens.

Subscription sign-in is implemented for the Mac prototype. iPhone/iPad support encrypted storage, iCloud sync, groups, typing and drawing; subscription connection needs separate mobile work. Live AI grouping requires completing browser authorization and has not been verified with an authorized account in this development session.

Official integration: https://developers.openai.com/cookbook/articles/sign-in-with-chatgpt

## Red Threads

Red Threads is a spatial evidence board: notes and their images become pinned paper cards, and every connection is visible as part of the same web. Related notes start near each other. Drag a card to arrange it, drag the background to explore, and pinch or use the zoom controls. **Fit All** brings the story back into view. Card positions are saved in the encrypted journal on this device; the connection graph continues to sync through iCloud when enabled.

Open **Markup** on the board to draw with the pen, highlight, circle an area, or add an extra board note. Choose a color and Fine/Bold thickness. Use **Move** to pan and move cards or board notes; select a board note to edit it. **Eraser** removes markup only, and **Undo/Redo** covers drawing, erasing, note edits and note moves during the current board session. **Done** restores normal navigation. Marks stay anchored while you zoom, are saved locally in the encrypted journal, and belong to the current All Thoughts or collection view. **Fit All** includes them.

Choose **New Thread**, or drag one note's pin onto another card, then write a one-line explanation (up to 140 characters). Manual threads are red immediately. Select an explanation on a string to review, edit, approve or remove that connection. Yellow AI suggestions turn red after approval. Notes can be linked across groups; the collection menu lets you view a particular story.

Select a card and open **Follow the Story** to read its connections. Following a neighboring thought builds a reading path with the real explanations between notes. Double-click a card, or choose **Open Note**, to return to the full journal page. Photos on the board come from the note's own images; the app does not invent supporting evidence.

**AI Connections** uses the existing ChatGPT connection for the selected thought. It considers up to 40 locally available, unlinked notes and returns up to five connections with short explanations. Only titles, questions and typed text are sent to OpenAI; images and handwriting are excluded from AI requests. Yellow suggestions are saved for later review. Choose **Approve** in the story panel or **Approve and Turn Red** when reviewing a yellow thread. **Dismiss Suggestion** removes an unwanted recommendation. Existing manual or approved connections are never downgraded by AI.

Check the flow with three notes: create a manual connection and verify its red line and explanation; request AI connections and verify yellow dashed suggestions; approve one and verify its line turns solid red while the explanation remains. Close and reopen the app to check that connections, explanations and approval states persist. Older journals load with an empty thread list.

Thread links, review states and card positions are stored in the encrypted journal. Layout positions stay local to the device. Run the automated thread checks with full Xcode:

```sh
env DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swiftc -D EXPORT_CHECK -parse-as-library *.swift Tests/JournalThreadChecks.swift -o /tmp/humantrail-thread-checks
/tmp/humantrail-thread-checks
```

## Suggestions and conversation imports

Open **Suggestions**, paste text and choose **Use Pasted Text**, or choose **Import File**. Import supports UTF-8 TXT/Markdown and the extracted `conversations.json` file from a ChatGPT data export (not the ZIP). Signing in to ChatGPT does not import history. Conversation imports follow the active message branch, preserve User/Assistant attribution, and exclude system messages, image attachments and abandoned alternatives.

Use **Choose Sources** to search imported material and locally available journal notes. Sources start unselected, except text you explicitly add with **Use Pasted Text**. Choose up to 12 sources; expand **Excerpt to send** to review the exact text. Each request uses up to 6,000 characters per source within a shared 36,000-character budget, favoring the most recent text of longer sources. File imports are limited to 50 MB and 2,000 conversations. Images and handwriting are excluded.

Optionally enter a focus and choose **Find Topics**. This sends selected excerpts, the focus and existing group names to OpenAI through the existing ChatGPT connection. Up to six drafts include titles, questions, suggested groups, note text and supporting quotes. Unknown sources, quotes absent from the supplied excerpts, invalid groups and malformed responses reject the whole response without adding notes. An empty response invites different material.

Choose **Review Draft** to edit its fields and group, check the excerpts, and **Add to Journal**. Supporting quotes and source titles are kept with the new note, which uses the existing encrypted save and optional iCloud sync flow. A failed local save exposes Retry Save; repeated confirmation does not duplicate a draft. **Open Added Note** returns to the paper. Dismiss individual drafts before requesting another set. Starter prompts provide structured, unanswered questions without inventing personal experiences.

Imported material and unaccepted drafts remain in memory for this screen only and are discarded when it closes. Closing or deactivating the screen cancels generation; late responses cannot add drafts or notes. Import files are read locally and are never uploaded in full. The screen's privacy cover follows the other dialogs on iPhone/iPad.

`Scripts/check.sh` includes `JournalSuggestionChecks` for import branches, malformed/oversized files, source budgets, quote and group validation, cancellation, encrypted saving and duplicate prevention. To render synthetic screens without a ChatGPT account or personal journal data:

```sh
env DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swiftc -D EXPORT_CHECK -parse-as-library *.swift Tests/JournalSuggestionChecks.swift -o /tmp/humantrail-suggestion-checks
/tmp/humantrail-suggestion-checks --render /tmp/humantrail-suggestion-previews
```

## Goodnotes

Use the share icon labeled **Export for Goodnotes** to save the selected note or a blank journal template. In Goodnotes, choose **New > Import** and select that PDF. Ready-made templates for both appearances are in `output/pdf/`.

The PDF preserves the journal's layout, image positions and visible ink. Existing content becomes part of the page; Goodnotes can add new handwriting and annotations, but cannot independently move HumanTrail's exported images or strokes. This is a one-way export, not live synchronization or a native `.goodnotes` file. Goodnotes documents its PDF support and import steps at https://support.goodnotes.com/hc/en-us/articles/7353717816463-Import-files-into-Goodnotes.

Existing prototype journals are migrated on load: photos from the old Photo tab and their annotations move onto the journal page, and the archive is saved in encrypted storage.

To run the export/geometry/migration checks on a Mac with full Xcode:

```sh
env DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swiftc -D EXPORT_CHECK -parse-as-library *.swift Tests/JournalExportChecks.swift -o /tmp/humantrail-export-checks
/tmp/humantrail-export-checks "$PWD"
```

Runs store data under the app's Application Support folder. The photo is copied into the local journal rather than modified in the Photos library. Draw on a physical iPad to assess Pencil feel and pressure behavior; Simulator can't verify hardware.
