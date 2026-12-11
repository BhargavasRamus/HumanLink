# The Human Trail

A private SwiftUI field journal with encrypted local storage, optional encrypted iCloud sync, and optional AI features. No third-party packages or telemetry. Writing works without an account. AI features use the provider and account connection you choose, only when requested or when automatic grouping is enabled.

- Capture a field note with a title and a question.
- Open **Suggestions** from **Library > Explore**, the home card, or **Journal > Suggestions** on Mac (⇧⌘I). Turn selected conversations, reading, meeting notes and journal text into editable drafts, or use a starter prompt without an account.
- The writing desk pairs a subtle linen background with ivory paper, a colored journal-cover edge and lighter ruling. A floating native glass toolbar uses a segmented Read/Write/Type switch; older systems use a material toolbar.
- Both appearances use a muted burgundy for buttons, links and selection. AI connections, Suggestions and other settings share warm paper surfaces, clear primary actions and visible input focus. On very narrow editors, More contains Images, Undo and the secondary page actions.
- Controls respond with brief press and hover feedback, with Reduce Motion support. iPhone/iPad provide light haptics for deliberate selections and completed actions. The library highlights the active collection, and the home screen keeps your latest pages in one quiet paper panel.
- Existing notes open in **Read** so scrolling or swiping cannot leave ink marks, move images, or change text. Choose **Write** or **Type** in the same toolbar to edit; return to **Read** when finished. New Note and Start Writing open in Write; reopening a saved note returns to Read.
- Editing uses one compact icon toolbar. Open the note title/document icon for title, question and group. Pen settings open a small palette; typing shows the paragraph-style menu. Opening a note focuses the paper in narrow windows; roomy iPad/Mac windows retain your sidebar preference. Use native back/sidebar controls to return to the library. Details and writing settings scroll in a sheet on iPhone and in anchored popovers on roomy screens. Narrow screens use icons with accessible labels and 44-point touch targets.
- Handwrite on a lined page with Apple Pencil or touch on iPad/iPhone; use the mouse or trackpad on Mac.
- Choose Pen, Pencil or Highlighter, six ink colors, and stroke thickness. Choose Eraser in the same writing-tool popover and drag across handwriting to erase only the touched portion; adjust Size to change its reach. Undo restores the ink changed by one erasing gesture. Typed text, images and paper ruling stay intact. iPhone/iPad also offer Apple Tools with the native drawing palette and selection tools.
- Switch to Type to enter journal text in Courier Prime, a classic monospaced typewriter face. Fixed paragraph presets are Title (26 pt), Subtitle (21 pt), Body (18 pt) and Quote (18 pt italic). Choose a preset for the current paragraph or selected paragraphs. Text wraps at the paper's right margin with every baseline on the 32-point ruling. Longer typed notes extend the page and can be scrolled in Type mode. The iPad page fills the available width in portrait, landscape and split views. Its paper coordinates and paragraph sizes stay fixed, so changing input tools does not change the page scale. Read, Write and Type remain directly selectable without the toolbar rearranging.
- Typing automatically continues onto another fixed **600 × 740 pt** sheet. The paper never stretches. Use **Pages**, **Previous** or **Next** to navigate; **Add Page** inserts an intentional blank section. PDF export uses the same sheets in order, including deliberate blanks. **+ New Note** creates a separate note. Existing long notes keep all text, photos and handwriting in their original coordinates, shown across aligned sheets. A note supports up to 128 manual sections; automatic overflow sheets do not consume that limit. Create and rename your own groups in the library, filter the index by group, and assign notes from Note Details > Group.
- Add or paste multiple images directly onto the lined journal page using the Image menu. Choose Move & Resize Images, drag an image to position it, and drag its corner to resize while keeping its proportions. Select an image to reveal its Delete Image button. Choose Done, then Type: text flows through available space beside images and continues below them. Moving, resizing or deleting an image reflows the text. Click or tap an unused ruled row in Type mode to start text there. Clear ink leaves images intact.
- Move a note to **Trash** from Note Details, More Page Actions, or its library context menu (swipe on iPhone/iPad). Trash keeps every page, image and ink stroke for **30 days** and syncs with your encrypted iCloud journal when sync is enabled. Open **Trash** in the library to Restore, Delete Permanently, or Empty Trash. Permanent deletion requires confirmation. Clear Typed Text still removes only typed paragraphs.
- Export a completed note or a blank journal template as a PDF for Goodnotes.
- Open **Red Threads** from **Library > Explore** or the **Note/Journal** actions menu to connect notes. Manual and approved connections are red; AI recommendations are yellow with a dashed line until approved. Each thread carries a short, editable explanation of what links the notes.
- Notes, original images, image placement, typed text, groups, threads and styled ink persist locally. Handwriting transcription is not available.

## Design rules

The library opens in **Active**; choose **Archive** or **All Notes** in the shelf filter. Search and the collection selector sit above the notes, with **Explore** for Suggestions/Red Threads and **Settings** for AI Connections, Storage & Privacy, and Appearance. Save and recovery information scrolls with the library. See [the UI/UX research](Docs/UIUX-layout-research.md) for the audit, platform references and responsive layout decisions. Choose **Archive Note** in Note Details or a library context menu (swipe from the leading edge on iPhone/iPad); choose **Restore to Active** to bring it back. Archiving is manual and preserves every page, attachment, group and Red Thread. Archived notes remain encrypted and available offline; archive status syncs with the note when iCloud is enabled. Existing notes start Active, and new notes always open in Active. This organizes the library without moving note bodies to cloud-only storage or reducing their local storage use.

Local search covers titles, questions, typed text on every sheet and group names within the selected library and collection. **Search All Notes** expands the same query to active and archived notes in every collection. Collection counts follow the selected library, and archived results carry an Archived label. The library also includes an Ungrouped collection, note previews and a count of AI thread suggestions awaiting review. The home screen opens an existing active blank starter page or creates a new note. Groups are created and renamed through validated dialogs. On Mac, use Command-N for a new field note, Command-Shift-N for another journal window, and Command-Shift-L for Red Threads.

All windows share one journal and selected AI connection. Editor bindings follow note IDs across sync updates. Editing batches local saves after a short pause and flushes pending changes when leaving a note, deactivating the app or quitting on Mac. Save failures retain edits in memory and expose Retry Save; a locked journal offers Try Again after the device is unlocked.

The app interface uses Helvetica Neue; typed journal paragraphs use bundled Courier Prime, including bold titles and italic quotes. Reading and PDF export use the same typewriter faces. The font source and SIL Open Font License are included in `Fonts/`. `AppDesign.swift` defines the shared font roles, theme colors, spacing, toolbar dimensions and paper coordinates. `DESIGN.md` maps each setting to its font, color and placement rules. Journal paragraph sizes and the 32-point ruling remain fixed.

## Run

To try the app locally on a Mac without setting up an Apple Developer signing identity:

```sh
./Scripts/run-local.sh
```

This builds and opens **HumanTrail Local**, an ad-hoc-signed Mac app with its own bundle ID, preferences, Keychain items and encrypted journal under `Application Support/HumanTrailLocal`. It starts with three marked sample notes, one red manual thread and one yellow sample suggestion. Approve the sample suggestion to try the color transition without making an AI request. Your existing HumanTrail journal and accounts remain separate.

iCloud is off in this build. Its compile-time local configuration uses the Mac login Keychain, so no Apple Developer team is needed. macOS may ask you to allow Keychain access after rebuilding; approve that prompt directly in macOS. Shipping builds continue to use the protected device Keychain. The two Keychain implementations are described in Apple's [Mac keychain technical note](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains).

Open HumanTrail.xcodeproj in full Xcode. Select HumanTrail and My Mac or an installed iPhone/iPad Simulator, then Run. The prototype targets macOS 14 and iOS/iPadOS 17 or newer. Command Line Tools alone cannot build the iOS app. The project deliberately disables signing; a physical-device build requires separate signing setup.

For the full Release build and regression checks, run `./Scripts/check.sh`. Native iPhone/iPad finger-input checks run separately with `python3 Scripts/check-ios-ink.py "platform=iOS Simulator,name=iPhone 17e"` (replace the destination with an available iPad). This creates a temporary Xcode test project and an isolated synthetic app; it never opens journal storage or accounts. Results and screenshots stay in the printed temporary directory. These checks exercise real simulated touches, mode switching and drawing bindings; they do not establish physical Apple Pencil behavior. Editor cache invalidation and text-raster reuse checks can also be run with `env DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swiftc -D EXPORT_CHECK -parse-as-library *.swift Tests/JournalInteractionChecks.swift -o /tmp/humantrail-interaction-checks`, then `/tmp/humantrail-interaction-checks`. See `RELEASE.md` for signing, live service verification and distribution steps. `PRIVACY.md` describes the implemented data flows.

## Storage and privacy

Open **Storage & Privacy** in the library. Sync starts off and notes save locally before any network request. Once synced, notes edited or opened in the last 30 days remain offline; older verified cloud revisions retain an encrypted summary and download when opened. Unsynced changes, the open note, and copies needed during cloud recovery stay local. Pausing sync retains downloaded content.

Shipping builds require Face ID, Touch ID or the device/login password before opening the journal. They lock when leaving the foreground and after five minutes without interaction. Local encryption keys use a device-only Keychain item with a user-presence access control; existing v1 storage migrates to a new protected key after its encrypted replacement verifies. Failed final saves retain unsaved changes hidden until authenticated unlock. The explicit unsigned local development build uses a separate Mac login Keychain and cannot verify the shipping access control.

`JournalVault.swift` uses AES-256-GCM, immutable individual note files, and an encrypted manifest committed last. It limits the resident note working set to 64 MB of encoded content and scans offline files for local search. The index has a 20,000-note/32 MB limit. CloudKit pages request one record at a time; images, notes, rendered pages, OAuth callbacks and file reads have bounds. Existing data is preserved when safe limits prevent saving. Local files have owner-only permissions, complete iOS Data Protection, and exclusion from automatic device backups.

Use **Encrypted recovery backup** to prepare and export a complete backup, including older cloud-only notes. Keep its separate random recovery key in a password manager. The app does not retain that key. Backup frames authenticate their order and file identity; restore verifies the full file and completion footer in encrypted staging before adding separate recovered copies. Restore pauses sync for review. A backup plus its recovery key can restore contents without the original Apple Account or Keychain.

Deleting records or all HumanTrail data directly from iCloud pauses sync and preserves available local copies. **Restore iCloud from This Device** merges readable cloud edits and recreates available encrypted records in the same account. Notes absent from this device require another device or a recovery backup. Intentional in-app note deletion syncs an encrypted content-free marker.

Cloud keys sync through iCloud Passwords & Keychain and records use the user's private CloudKit database. An authenticated cloud security policy coordinates active keys and blocks updated peers during rotation. Atomic policy-and-note writes reject stale in-flight uploads. Rotation is resumable and verifies every cloud record before releasing the barrier. Export a complete backup within the last day first, update all devices, remove compromised devices from the Apple Account, and secure the account. Rotation cannot erase copies or exclude a device with Apple Account access. Retired keys remain available for delayed conflict recovery.

Cloud sync tracks observed revisions and preserves unfamiliar older edits separately. Unreadable records are quarantined for retry without blocking unrelated notes or intentional deletions. Hardened runtime is enabled for Mac builds. There is no journal server or telemetry; Apple sees service metadata. Optional AI features send selected text to the chosen provider as explained in `PRIVACY.md`. Exported PDFs are readable files.

Run `./Scripts/check.sh` for Mac and iOS Simulator Release builds and regression checks. `Tests/JournalSecurityChecks.swift` covers authentication, locking, failed-save recovery, replay, input limits, quarantine, independent backup integrity and recovery, interrupted key rotation and callback cleanup. Real Keychain ACL prompts, hardware biometrics, account removal, and propagation across signed devices remain release checks in `RELEASE.md`.

## Smoke test

1. Create a new note using + New. Open Note Details to enter a title/question, close it, and draw two strokes; undo the second using the curved-arrow icon.
   Select Eraser in Writing Tools, erase the middle of a stroke, and verify both ends remain. Trim an endpoint as well. Undo should restore the original stroke; one Undo restores an entire erasing drag. Confirm nearby strokes, text, photos and ruling stay intact, then reopen and export a note with erased ink to verify it stays erased.
2. Choose Image > Choose from Photos and verify the picker opens. Cancel, reopen and select a photo; repeat to add another. Also try Choose Image Files and Paste Image. Move and resize the images independently, then choose Done and circle a feature with ink.
3. Open another note and return; then quit and launch. Title, question, image positions/sizes and ink should persist.
4. Choose More Page Actions > Clear Ink (or Note Details > Clear Ink on narrow screens) and confirm images remain intact. Choose Image > Move & Resize Images, select an image and use its trash button; other images should remain. Cancel Clear Typed Text once, then confirm it removes text while retaining images and ink.
5. Resize the Mac window or rotate a simulator: ink and images should stay aligned.
6. Add two pages to the same note with the Pages menu and Add Page below the paper. Type, draw and add images on different sheets, then switch back and verify that editing, clearing and Undo affect only the selected sheet. Quit and reopen to check all pages persist. Choose Export for Goodnotes > Export this note as PDF. Check the fixed sheet dimensions, complete searchable body text, photos and ink in the PDF. Title and question are retained in PDF document properties and the first-page Note Details annotation. Cancel a second export and confirm the note is unchanged.
7. Export a blank journal template with each appearance. Import the PDF into Goodnotes and add handwriting.
8. Switch to Type and enter several sentences around left, right, centered and full-width images. Verify text uses space beside images, wraps below them, and stays on ruled lines. Move, resize and delete an image to verify reflow. Click/tap an empty ruled row below the text and start a paragraph there. Verify persistence and export, then select and delete some text. Switch back to Write and add pen, pencil and highlighter strokes with different colors and widths.
9. Add two named groups, assign notes and switch group filters. New Note should remain visible and create a note in the current group.
10. Check wide and narrow editor windows: controls stay in one row, the title and question stay tucked away, and pen settings and note details dismiss back to the page.
11. Create a disposable multi-page note with text, images, ink and a thread. Cancel Move to Trash once, then confirm it. Reopen the app and restore it from Trash; verify all pages and the connection return. Delete again, cancel Delete Permanently once, then confirm it. With two signed devices, verify Trash, restore and permanent deletion sync, and that an older offline copy cannot resurrect a permanently deleted note. Check Empty Trash separately.
12. With disposable data in a signed test build, sync notes containing text, images, ink, groups and threads. Delete a record and then the whole HumanTrail zone directly in iCloud. Sync should pause while all downloaded local content remains readable after restart. Confirm Storage & Privacy > Restore iCloud from This Device, then check the recreated content on a second device. Also verify recovery refuses a different Apple Account.
13. Archive a note with multiple sheets, ink, images, a group and a Red Thread. Verify it leaves Active, appears in Archive and All Notes, stays readable offline after reopening, and still appears on the thread board. Search for text on its second sheet in Archive; from Active, use Search All Notes to find it. Restore to Active and verify its pages, group and connections are unchanged. New Note from Archive should create an active note. With two signed devices, verify archive and restore sync.

## Trash and deleted notes

Trash is separate from All Notes, search, Suggestions and Red Threads. Restoring returns the complete note to All Notes, with its group, page formatting, images and handwriting. Existing connections return when their other notes are available; notes restored from Trash can reconnect to each other. Older cloud-only notes download before entering Trash, so a failed download or save keeps the original note intact.

Retention starts at the original deletion time and is not extended by syncing or reopening the app. Expired notes are purged when the journal opens, saves or syncs, and by an expiry timer while it is open. A permanent deletion leaves only a small marker to stop stale devices from bringing content back. Use this version or newer on all synced devices; older versions cannot display Trash records. Trash protects new deletions; previously permanent deletions need an existing recovery backup.

Trash contents remain encrypted locally and in iCloud, stay available offline once synced, and share the journal's bounded memory cache. Newly exported recovery backups include library notes, not Trash. Existing exported backups and PDFs are independent copies and are unaffected by Trash expiry or permanent deletion.

## AI providers and account connections

Open **AI Connections** in the library or from the connection button in Suggestions. Choose **ChatGPT**, **Gemini**, **Claude**, **OpenAI API**, or **Other compatible provider**. Suggestions, AI grouping and thread recommendations all use the selected provider and account/project connection. The current provider, connection name and model are visible before finding topics.

ChatGPT retains browser account sign-in on Mac. Choose **Continue with ChatGPT**, use an eligible account, and authorize plan usage. Its identity is verified, and its model preference is stored per signed-in account. Existing ChatGPT-only Keychain archives migrate without signing out. Requests still use streaming Responses with PKCE, state, nonce and signed identity verification.

For Gemini, Claude, OpenAI API or another provider, choose **Add Connection**, give it an account/project name, enter your own API key and choose a model. **Fetch Available Models** checks the provider's model catalog without sending journal text, or you can enter an exact model ID manually. Compatible providers require an explicit HTTPS API base URL supporting Chat Completions. Changing a saved custom endpoint requires re-entering the key. Fixed providers always use their own official API endpoints.

An API connection name is a user-supplied label, not a verified email identity. The key determines the provider account/project, billing and quota. These API connections do not reuse Gemini/Claude chat-app subscription sessions. Create separate named connections for personal and work accounts. Each keeps its own key, model and endpoint; switching never borrows another account's credentials. Editing a connection can retain or replace its key. Removing the selected connection leaves AI disconnected, even when another key is saved. There is no automatic fallback to another provider.

Credentials, selected accounts, provider choice and model preferences are verified on save in the existing device-only Keychain item and are excluded from journal storage. Signed builds additionally share API keys and stable ChatGPT registrations through iCloud Keychain, as described below. Locking cancels provider requests and clears in-memory connection details. Failed or cancelled requests cannot apply stale results. Network redirects are rejected before credentials can be forwarded. OpenAI requests include `store: false`; processing and billing for other providers follow their account settings and terms.

Switching providers/accounts pauses automatic grouping; enable it explicitly for the new connection. Grouping sends the current note's title, question, typed text and group names, and leaves manually assigned groups unchanged. AI can choose an existing group or suggest a new one. Photos and handwriting are excluded from all AI requests.

The provider adapters use [OpenAI Responses](https://developers.openai.com/api/reference/resources/responses), [Gemini generateContent](https://ai.google.dev/api/generate-content), [Claude Messages](https://platform.claude.com/docs/en/api/http/messages/create), and OpenAI-compatible Chat Completions. Model IDs are selected from each account's catalog or entered by the user; the app does not assume a universal model name.

`Scripts/check.sh` includes `JournalProviderChecks` with synthetic keys and a mocked transport for each provider. It checks all three AI features, account/model isolation, migration, no fallback, failed-save recovery, endpoint validation, complete-response requirements, and cancellation. The checks do not make live provider calls.

## Red Threads

Red Threads opens full-screen on iPhone/iPad, with an on-demand story panel and zoom up to 300%. Manual pan and zoom survive rotation and resizing.

Red Threads is a spatial evidence board: notes and their images become pinned paper cards, and every connection is visible as part of the same web. Related notes start near each other. Drag a card to arrange it, drag the background to explore, and pinch or use the zoom controls. **Fit All** brings the story back into view. Card positions are saved in the encrypted journal on this device; the connection graph continues to sync through iCloud when enabled.

Open **Markup** on the board to draw with the pen, highlight, circle an area, or add an extra board note. Choose a color and Fine/Bold thickness. Use **Move** to pan and move cards or board notes; select a board note to edit it. **Eraser** removes only the touched part of drawn markup, keeping the rest of each line or circle, and **Undo/Redo** covers drawing, erasing, note edits and note moves during the current board session. **Done** restores normal navigation. Marks stay anchored while you zoom, are saved locally in the encrypted journal, and belong to the current All Thoughts or collection view. **Fit All** includes them.

Choose **New Thread**, or drag one note's pin onto another card, then write a one-line explanation (up to 140 characters). Manual threads are red immediately. Select an explanation on a string to review, edit, approve or remove that connection. Yellow AI suggestions turn red after approval. Notes can be linked across groups; the collection menu lets you view a particular story.

Select a card and open **Follow the Story** to read its connections. Following a neighboring thought builds a reading path with the real explanations between notes. Double-click a card, or choose **Open Note**, to return to the full journal page. Photos on the board come from the note's own images; the app does not invent supporting evidence.

**AI Connections** uses the selected AI provider and account connection for the selected thought. It considers up to 40 locally available, unlinked notes and returns up to five connections with short explanations. Only titles, questions and typed text are sent to the chosen provider; images and handwriting are excluded from AI requests. Yellow suggestions are saved for later review. Choose **Approve** in the story panel or **Approve and Turn Red** when reviewing a yellow thread. **Dismiss Suggestion** removes an unwanted recommendation. Existing manual or approved connections are never downgraded by AI.

Check the flow with three notes: create a manual connection and verify its red line and explanation; request AI connections and verify yellow dashed suggestions; approve one and verify its line turns solid red while the explanation remains. Close and reopen the app to check that connections, explanations and approval states persist. Older journals load with an empty thread list.

Thread links, review states and card positions are stored in the encrypted journal. Layout positions stay local to the device. Run the automated thread checks with full Xcode:

```sh
env DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swiftc -D EXPORT_CHECK -parse-as-library *.swift Tests/JournalThreadChecks.swift -o /tmp/humantrail-thread-checks
/tmp/humantrail-thread-checks
```

## Suggestions and conversation imports

Open **Suggestions**, paste text and choose **Use Pasted Text**, or choose **Import File**. Import supports UTF-8 TXT/Markdown and the extracted `conversations.json` file from a ChatGPT data export (not the ZIP). Signing in to ChatGPT does not import history. Conversation imports follow the active message branch, preserve User/Assistant attribution, and exclude system messages, image attachments and abandoned alternatives.

Use **Choose Sources** to search imported material and locally available journal notes. Sources start unselected, except text you explicitly add with **Use Pasted Text**. Choose up to 12 sources; expand **Excerpt to send** to review the exact text. Each request uses up to 6,000 characters per source within a shared 36,000-character budget, favoring the most recent text of longer sources. File imports are limited to 50 MB and 2,000 conversations. Images and handwriting are excluded.

Optionally enter a focus and choose **Find Topics**. The AI Connection button shows which provider, account/project connection and model will receive selected excerpts, the focus and existing group names. Up to six drafts include titles, questions, suggested groups, note text and supporting quotes. Unknown sources, quotes absent from the supplied excerpts, invalid groups and malformed responses reject the whole response without adding notes. An empty response invites different material.

Choose **Review Draft** to edit its fields and group, check the excerpts, and **Add to Journal**. Supporting quotes and source titles are kept with the new note, which uses the existing encrypted save and optional iCloud sync flow. A failed local save exposes Retry Save; repeated confirmation does not duplicate a draft. **Open Added Note** returns to the paper. Dismiss individual drafts before requesting another set. Starter prompts provide structured, unanswered questions without inventing personal experiences.

Imported material and unaccepted drafts remain in memory for this screen only and are discarded when it closes. Closing or deactivating the screen cancels generation; late responses cannot add drafts or notes. Import files are read locally and are never uploaded in full. The screen's privacy cover follows the other dialogs on iPhone/iPad.

`Scripts/check.sh` includes `JournalSuggestionChecks` for import branches, malformed/oversized files, source budgets, quote and group validation, cancellation, encrypted saving and duplicate prevention. To render synthetic screens without a ChatGPT account or personal journal data:

```sh
env DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swiftc -D EXPORT_CHECK -parse-as-library *.swift Tests/JournalSuggestionChecks.swift -o /tmp/humantrail-suggestion-checks
/tmp/humantrail-suggestion-checks --render /tmp/humantrail-suggestion-previews
```

## Goodnotes

Use the share icon labeled **Export for Goodnotes** to save the selected note or a blank journal template. In Goodnotes, choose **New > Import** and select that PDF. Ready-made templates for both appearances are in `output/pdf/`.

Each PDF page is exactly 600 × 740 points and matches the editor’s automatic page boundaries. Typed text remains searchable and sharp when zoomed. Complete title/question details live in PDF document properties and a nonprinting Note Details annotation, so long details cannot stretch the paper. The PDF preserves the journal's layout, image positions and visible ink on both Mac and iOS. Existing content becomes part of the page; Goodnotes can add new handwriting and annotations, but cannot independently move HumanTrail's exported images or strokes. This is a one-way export, not live synchronization or a native `.goodnotes` file. Goodnotes documents its PDF support and import steps at https://support.goodnotes.com/hc/en-us/articles/7353717816463-Import-files-into-Goodnotes.

Existing prototype journals are migrated on load: photos from the old Photo tab and their annotations move onto the journal page, and the archive is saved in encrypted storage.

To run the bundled-font, ruled-baseline, export, geometry and migration checks on a Mac with full Xcode:

```sh
env DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun --sdk macosx swiftc -sdk /Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk -D EXPORT_CHECK -parse-as-library *.swift Tests/JournalExportChecks.swift -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker Tests/CheckInfo.plist -o /tmp/humantrail-export-checks
/tmp/humantrail-export-checks "$PWD"
```

Runs store data under the app's Application Support folder. The photo is copied into the local journal rather than modified in the Photos library. Draw on a physical iPad to assess Pencil feel and pressure behavior; Simulator can't verify hardware.

## AI connections across devices

Signed Mac and iPhone/iPad builds use the same `$(AppIdentifierPrefix)private.humantrail.ai-connections` Keychain Sharing group. Enable iCloud Passwords & Keychain with the same Apple Account on both devices. API keys, connection names, models and custom endpoints travel together, independently of journal CloudKit sync. Connections are checked on journal unlock and with **AI Connections > Check Shared Connections**. Keychain writes are local acknowledgements; arrival on another device can take time. A newly imported API connection must be explicitly selected before first use; importing never switches the billed provider. Key rotation and removal propagate, and deletion markers prevent an unchanged offline copy from restoring a removed key. Offline edits to different connections merge; concurrent edits to the same connection use timestamp/revision ordering.

ChatGPT shares the saved issued client ID, verified subject, email and model. It deliberately does **not** share access/refresh/ID tokens or copy the device's host ID. Each Mac authorizes its own renewable session against that existing registration, validating the returned identity before saving. iPhone and iPad connect through the encrypted pairing flow below. A shared registration alone does not grant plan access; the paired device receives its own newly authorized session and owns later renewals. This follows [OpenAI's account/session guidance](https://developers.openai.com/siwc/token-sharing-open-source/profiles-and-sessions), including rotating refresh-token coordination and distinct credentials per registration.

### Free Personal Team trial

In Xcode > Settings > Accounts, sign in with your Apple Account to create a free Personal Team. Select that team under Signing & Capabilities and use its 10-character Team ID for both builds. [Apple permits personal device testing](https://developer.apple.com/help/account/basics/about-your-developer-account/) and lists [Keychain Sharing for free developers](https://developer.apple.com/help/account/reference/supported-capabilities-ios). Personal Team provisioning is temporary (normally seven days); CloudKit requires a paid membership. The trial configuration includes Keychain Sharing and leaves journal CloudKit disabled.

```sh
./Scripts/run-local.sh --build-only --team YOURTEAMID
./Scripts/build-iphone-trial.sh --team YOURTEAMID
```

`YOURTEAMID` is a placeholder; replace it with the actual ID from Xcode. Install the iPhone result with Xcode's Devices and Simulators window. The Mac command preserves the HumanTrail Local bundle ID and login-Keychain service, so it can publish its already saved connections after you unlock and allow any macOS Keychain prompt. It never exports tokens to files. Without `--team`, the existing ad-hoc trial continues to work locally and clearly reports sharing unavailable. Signing in to Xcode and real two-device propagation cannot be validated by unsigned simulator builds.

`Trial.xcconfig` can also be passed with `xcodebuild -xcconfig Trial.xcconfig DEVELOPMENT_TEAM=YOURTEAMID` for a signed trial. Do not use it for a production CloudKit release. `JournalConnectionSyncChecks` exercises synthetic two-device imports, key rotation, deletion, offline edits, failure recovery and OAuth/host isolation without reading real credentials.

## Connect your existing ChatGPT subscription on iPhone or iPad

1. On the phone, open **AI Connections > ChatGPT > Connect ChatGPT from My Mac**. Create a pairing request, then share its public JSON file to your Mac using AirDrop or Files.
2. On the Mac, choose your existing ChatGPT account under **AI Connections**, open **Connect an iPhone or iPad**, and import the request. Compare the complete verification code displayed on both devices. Confirm the match, then choose **Authorize This Device with ChatGPT**.
3. The Mac authorizes a new device session without replacing its saved session. Share or save the **encrypted connection** and send it back to the phone. Only the requesting device can decrypt it.
4. On the phone, import the encrypted file, review the verified account, and choose **Connect This Device**. The phone can now use the subscription independently, including renewing its own session. Its Sign Out action clears that device's credentials and attempts session revocation.

Requests expire after 30 minutes; encrypted authorizations expire after at most 10 minutes. Creating a new request invalidates the old one. Pairing private keys and imported credentials stay in the device-only Keychain. Exported files contain a public request or HPKE ciphertext, never plaintext credentials. Pairing works separately from iCloud journal sync and does not require a mobile browser callback or import ChatGPT history.

This is a device-session handoff adapted from [OpenAI's protected credential transfer guidance](https://developers.openai.com/siwc/token-sharing-open-source/self-hosted-vms), rather than the native HTTPS browser callback route. The Mac requests a fresh grant, rejects tokens equal to its existing session, and never refreshes the phone grant. Server-side independence of the two refresh families requires the live two-device acceptance check in `RELEASE.md`; source isolation alone cannot prove it. Transferred sessions have the attribution/revocation limitations described by OpenAI.

`JournalDevicePairingChecks` uses synthetic keys and signed identities to verify recipient binding, matching account/nonce, tampering and replay rejection, expiry, local-save failures, recipient renewal, source-session preservation and cancellation. Connection HTTP requests are bounded, reject redirects and use cancellable task handles so privacy locking cannot race creation of a task on an invalidated session.

For a connected-device development trial, creating a request also writes its public JSON to the app's `Documents/ChatGPT Pairing/Request.json`. A paired USB developer connection may copy that public file to the Mac and return only ciphertext as `Authorization.json` in the same directory. The iPhone pairing screen reviews a new encrypted inbox file while active and still requires **Connect This Device**. The folder is excluded from backup and contains no plaintext credentials or pairing private keys; AirDrop/Files remains the normal general sharing path.

Trial build directories are isolated per checkout to prevent concurrent worktrees from replacing each other's app bundles. `HUMANTRAIL_LOCAL_BUILD_ROOT` and `HUMANTRAIL_IPHONE_BUILD_ROOT` can select explicit locations. `HUMANTRAIL_TRIAL_BUILD_VERSION` optionally sets the iPhone bundle build number when replacing a differently numbered development build. After installation, restart the app and verify the installed version before guiding account setup; keep only one Mac local trial instance active against its shared journal and credential services.
