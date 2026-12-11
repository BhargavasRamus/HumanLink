# HumanTrail privacy information

HumanTrail is a private field journal. Writing and local search work without an account. The app contains no advertising, analytics SDK or public sharing service.

## Your journal

Titles, questions, typed text, images, handwriting, groups and thread explanations are stored in an encrypted journal on your device. Its encryption key is kept in the device's protected Keychain. Local search reads the journal on your device.

HumanTrail requires device-owner authentication before opening the journal and locks when it leaves the foreground or after five minutes without interaction. Local storage keys require Keychain user presence in shipping builds. Locking cancels AI provider network tasks and clears displayed journal content. An explicitly initiated browser sign-in can finish while the journal remains locked; its cached credentials are cleared when that exchange finishes. If a final encrypted save fails, unsaved changes remain hidden in memory until the owner unlocks and retries the save.

Local journal files are excluded from device backups. With iCloud sync off, the device holds the only journal copy unless you export an independent encrypted recovery backup. PDF exports are readable files in the location you choose. HumanTrail cannot recover a journal if its encryption keys are lost.

## Optional iCloud sync

Sync is off on first use. Enabling it uploads encrypted notes, groups and thread connections to your private CloudKit database. Content is encrypted before upload, and the sync keys travel through iCloud Passwords & Keychain. The app does not operate a separate journal server or hold a recovery key.

Apple operates the iCloud service and can see service metadata, including record sizes and sync times. Use the same Apple Account and enable iCloud Passwords & Keychain on each device. Pausing sync stops future synchronization and keeps existing iCloud copies. Use your device's iCloud storage controls to manage those copies.

Notes edited or opened within the last 30 days retain complete encrypted local copies. Older, verified cloud revisions keep an encrypted local summary and download when opened. Unsynced changes are retained locally. Deleting HumanTrail data directly from iCloud pauses sync without erasing those local copies. Restore iCloud from This Device requires confirmation and uploads locally available notes, groups and connections back to the same Apple Account. Content no longer cached on a device cannot be restored from that device without an independent recovery backup. Moving a note to Trash removes it from the library and retains its encrypted pages, images and handwriting for 30 days from deletion. Trash syncs when iCloud sync is enabled and remains available offline after downloading. Restore returns its contents to the library; Delete Permanently and automatic expiry remove the recoverable body and retain a content-free marker to prevent stale-device resurrection. Expiry runs when the journal opens, saves or syncs and while it remains open. Trash is not included in newly exported recovery backups; existing exported backups and PDFs may still contain older copies.

## Recovery backups and key rotation

Storage & Privacy can export a complete encrypted recovery backup, fetching older notes from iCloud when needed. Each backup uses a separate random 256-bit recovery key. Keep that key separately; the app does not store it. Backups authenticate every note and require a verified completion footer before any live restore. Restoring adds separate recovered copies and pauses sync for review. The exported backup includes note contents, groups and connections, not account credentials or Apple Keychain keys.

Cloud key rotation requires a recently exported complete recovery backup. It re-encrypts and verifies cloud records while an authenticated policy stops uploads from updated clients. Interrupted rotation can be resumed. Update all devices first. Retired sync keys remain available for delayed conflict copies; rotation does not erase previously copied data or revoke access to an Apple Account. Remove a compromised device and secure the Apple Account before rotating.

The app uses individual encrypted note files and a bounded in-memory working set. Local search scans available offline notes without uploading queries. Older cloud-only summaries remain searchable by their cached title and preview; full text becomes available after downloading.

## Optional AI providers and connections

You can choose ChatGPT account sign-in on Mac or provide your own Gemini, Claude, OpenAI or other compatible API connection on Mac, iPhone or iPad. API connection labels are names you supply; the API key determines the provider account/project and billing, and does not verify a personal email identity. Each saved connection retains its own key, model and endpoint. Changing provider or account pauses automatic grouping until you enable it again.

Grouping sends the current note's title, question, typed text and group names to the selected AI provider. Thread suggestions send the selected note and up to 40 locally available, unlinked notes' titles, questions and typed text. Images and handwriting are not included in these requests. ChatGPT and OpenAI API requests use `store: false`. Processing, retention, training settings, billing and quotas follow the selected provider service and account. The app does not claim other providers follow OpenAI data handling.

The connection stores provider choice, named account/project connections, model preferences, API keys and ChatGPT authorization credentials in a device-only Keychain item. They are not stored in the journal. In signed builds, API keys, names, models and endpoints also use a shared synchronizable iCloud Keychain group. Stable ChatGPT registration details (issued client ID, verified subject, email and model) use that group, while access, refresh and ID tokens and the installation host ID remain local. Enable iCloud Passwords & Keychain with the same Apple Account for delivery. Sharing is separate from the journal sync switch; unsigned local builds cannot share. Imported API connections require explicit selection before first use. Removal propagates as a deletion marker; revoke a provider key to invalidate copies already received by another device. Views receive non-secret connection metadata. API credentials are sent only to their configured provider endpoint; HTTPS is required and network redirects are rejected. Changing a custom endpoint requires re-entering the key. Existing file-based credentials are removed after their Keychain replacement is verified. ChatGPT Sign Out clears locally stored authorization tokens and attempts to revoke the remote session. If remote revocation cannot be confirmed, the app explains how to disconnect it in ChatGPT settings.

Suggestions reads pasted text, selected UTF-8 text/Markdown files or an extracted ChatGPT `conversations.json` export on your device. Sign-in does not import ChatGPT history. Imported sources and locally available journal text are unselected until you choose them, except pasted text explicitly added with Use Pasted Text. Find Topics sends only the chosen excerpts (up to 12 sources and 36,000 total text characters), the optional focus and group names to the selected AI provider. Long sources contribute their most recent text. Images, handwriting, hidden system messages and abandoned conversation branches are excluded. The exact excerpts can be reviewed before sending.

Imports and unaccepted drafts remain in memory for the Suggestions screen and are discarded when it closes. Requests stop on closing or deactivating the screen. Adding a reviewed draft stores its edited text, source titles and supporting quotes in the encrypted journal, with the same optional encrypted iCloud sync as other notes. Offline starter prompts do not contact any AI provider.

Removing an API connection deletes its saved key from this device; it does not revoke the key at the provider. Removing the selected connection does not switch to another saved key, and requests never fall back to a different provider. Provider error messages shown by HumanTrail exclude raw response bodies and keys.

You can keep using the journal without an AI connection, disable automatic grouping, dismiss AI suggestions, or sign out. Manual and approved connections remain separate from pending suggestions.

## Exports and support

An exported PDF contains the selected journal content. Anyone who can access that file can read it. Choose its destination and sharing permissions accordingly.

Use the support contact provided with your app distribution for questions about HumanTrail. Apple and the selected AI provider offer their own account, usage and access controls.

### Connecting ChatGPT on another device

Pairing starts on the receiving iPhone or iPad. Its public request contains a device name, a unique host ID, a one-time public key/nonce and expiry. Compare the complete code on both devices before authorizing on the Mac. HumanTrail requests a fresh session for the existing ChatGPT registration, keeps the Mac's original session, and encrypts the device session with CryptoKit HPKE for that one recipient. AirDrop/Files exports contain only the public request or authenticated ciphertext. The receiving device verifies the signed ChatGPT identity and nonce, shows the account for approval, then atomically saves its session and consumes the request in its device-only Keychain. Its private pairing key is removed after acceptance. Expired, cancelled, substituted or already used requests cannot activate a connection. No credential or pairing private key enters a journal backup or synchronizable Keychain record.

The receiving device owns its later renewals. This is an extension of OpenAI's protected session-transfer approach; independent server-side renewal/revocation behavior must be verified with live devices. Removing an encrypted file on the Mac does not sign out a device that already imported it. Use ChatGPT Settings > Usage to manage app access, including an unused grant whose cancellation could not be confirmed. Pairing does not read or import ChatGPT history.

On iPhone/iPad, the public request and an optional encrypted incoming response may appear in the app's Files folder under ChatGPT Pairing. That folder is excluded from backup. The active pairing screen may automatically verify a newly delivered encrypted file, but it does not activate a connection until you approve the verified account. Accepted/cancelled pairing files are removed.
