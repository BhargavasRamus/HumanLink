# HumanTrail release preparation

The app includes release builds, app icons, a privacy manifest, encrypted journal storage, optional encrypted iCloud sync and optional ChatGPT features. Distribution still requires an Apple Developer team, signing and live service verification. The app has not been submitted or published.

## Try the local Mac build

Run `./Scripts/run-local.sh` to build and launch **HumanTrail Local**. It uses the `LOCAL_DEVELOPMENT` compile condition, a separate bundle ID and journal directory, and dedicated Mac login Keychain items. Shipping configurations exclude the local Keychain providers. By default the script signs the local app ad hoc and leaves sharing unavailable. With `--team TEAMID`, it uses `Trial.xcconfig` for a signed Keychain Sharing trial and preserves the local credentials; journal CloudKit stays disabled. See the free Personal Team instructions in `README.md`.

Three sample notes and two sample connections are added only to a fresh local journal. The yellow sample suggestion is fixture data for checking the approval flow, rather than the result of an AI request. Local edits and approvals persist between launches. Rebuilding may cause macOS to ask for access to this build's login Keychain items.

## Validate the code

With full Xcode installed:

```sh
./Scripts/check.sh
```

This builds Release for Mac and iPhone/iPad Simulator, then runs the production, evidence-board, thread, storage and export checks. Tests use temporary journals, injected encryption keys and fake cloud services. They do not change a real journal or connect an account. The export checks generate local test keys and exercise a localhost authorization callback.

For the full visual web, compile `Tests/JournalBoardChecks.swift` with `-D EXPORT_CHECK` and run it with `--render /absolute/output/directory`. It uses eight fictional fixture notes, example images and cross-connections. The user-provided style-reference image is not an app asset.

For the remaining visual checks, compile `Tests/JournalProductionChecks.swift` with the app sources and `-D EXPORT_CHECK`, then run the resulting binary with `--render /absolute/output/directory`. It renders the library, compact home screen, thread board, group manager, ChatGPT settings and wide/compact editors using fixture notes.

Regenerate the icon with `swift Scripts/generate-app-icon.swift`. The iOS icon has no alpha channel. The Mac icon includes its own rounded silhouette and transparency.

## Configure the signed build

1. Select the Apple Developer team and enable signing. The repository defaults to `CODE_SIGNING_ALLOWED = NO` for portable compilation checks; a signed build is required for protected Keychain access and CloudKit.
2. Confirm the bundle ID, CloudKit container and Keychain access group. Preserve these identifiers across updates. Follow the iCloud setup instructions in `README.md`.
3. Debug uses the Development CloudKit environment; Release uses Production. Deploy the `EncryptedItem` schema and its Asset `payload` field to Production before testing a Release build with sync.
4. Verify version/build values in Xcode. Increment the build number for each distributed build. Archive with the intended distribution identity and inspect the generated archive and privacy report.
5. Supply the public support URL, privacy-policy URL, store description, screenshots, age rating and availability in the distribution service. Review `PRIVACY.md` before publishing its contents as the privacy policy.

The source manifest records app-owned UserDefaults use, no tracking, and email, account identifiers and user content for optional ChatGPT functionality. Review those declarations against the final distributed behavior and App Store privacy answers. Apple documents the [required-reason API declarations](https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api) and [privacy-report workflow](https://developer.apple.com/documentation/bundleresources/describing-data-use-in-privacy-manifests).

## Verify on signed devices

- Open an existing journal, edit with two Mac windows, close immediately after typing, relaunch, lock/unlock and retry a failed save. Existing notes must remain intact.
- Exercise real iCloud sync on two devices: offline edits, concurrent changes, thread approval and removal, cloud-only downloads, account changes, missing/late Keychain keys and cache eviction. Verify the Production container with a Release build.
- On Mac, complete ChatGPT authorization, cancel it, deny access, refresh an expired session, switch accounts and sign out. Verify grouping and AI thread suggestions with a real authorized account. Check migration of an existing connection into Keychain.
- Use VoiceOver, a hardware keyboard and larger accessibility text sizes. Check narrow iPhone screens, iPad split view and a resizable Mac window. Review one-line thread explanations by opening their editor.
- Test Apple Pencil pressure and native drawing tools on a physical iPad. Export a mixed text/image/ink note and import it into Goodnotes.

ChatGPT subscription sign-in is currently available on Mac. iPhone/iPad support local writing, groups, encrypted sync and reviewing/approving synced thread suggestions. No mobile sign-in action is presented on the thread board.

## Distribution

Use the signed archive for TestFlight/App Store distribution, or sign and notarize the Mac distribution as appropriate for the chosen channel. Keep the release archive and dSYM files. Publishing and account configuration are separate from the local code checks.

## Security checks on signed devices

Use a disposable Apple Account and synthetic notes on a signed Mac and physical iPhone/iPad. Command-line fake stores and Simulator builds cannot validate these operating-system guarantees.

1. Upgrade an existing v1 encrypted journal. Authenticate, verify text/images/ink, relaunch, and verify again. Inspect its local key attributes: `local-journal-v2` must use Data Protection Keychain, `WhenUnlockedThisDeviceOnly` and a `.userPresence` access control. Attempt a key read with a fresh unauthenticated `LAContext` with `interactionNotAllowed = true`: it must fail. An authenticated reusable context must succeed. Lock the app and confirm further key access fails.
2. Cancel/deny Face ID/Touch ID/password, then background during authentication. No contents or credentials should open. Leave the foreground and inspect the app switcher. Stay foreground without input for five minutes; verify locking. Continue typing/drawing/scrolling for longer than five minutes; verify active interaction postpones locking.
3. Enable sync on device A, then B with iCloud Passwords & Keychain. Delay Keychain arrival: B must not upload using its separate initial key. Verify attachments, conflicts, deliberate deletions and an account switch. A raw CloudKit deletion must pause sync and preserve local content.
4. Create notes dated over 30 days ago. After a verified sync they should become cloud-only. Open one, disable the network, relaunch, authenticate, and verify its complete body remains offline. Pending edits must survive retention and failed sync. Search an offline note evicted from memory.
5. Export an encrypted recovery backup, save its recovery key separately, and restore into a clean installation/account with no original Keychain. Check groups, text, photos, ink and connections. Wrong key, one-bit corruption, omitted final bytes, reordered frames and appended bytes must leave existing notes unchanged. Complete backup creation must fail if a cloud-only note cannot be fetched. Confirm native export completion records the backup only after saving.
6. Update all test devices. Export a complete backup, remove the simulated lost device from the Apple Account, then rotate cloud keys. Interrupt after a few records, relaunch and resume. While rotation is active, device B must refuse uploads. Test a delayed pre-rotation upload: atomic policy gating must reject it. After verification, all record envelopes must use the new key, with original note revisions and content preserved. Verify B receives the new key and resumes sync. Removing account access is a separate prerequisite; a copied plaintext note cannot be revoked.
7. Exercise long journals and large photos while profiling memory on the oldest supported device. Confirm file-backed bodies and one-record pages prevent accumulation, and that native image/ink renderers stay responsive. Local migration reads are capped at 256 MB; preserve a larger legacy archive for a staged migration rather than overriding it.

Record device/OS/build identifiers and outcomes in release evidence. Do not mark these checks passed based on the unsigned regression suite.

## Shared AI connection verification

Build the Mac trial with `Scripts/run-local.sh --build-only --team TEAMID` and iPhone with `Scripts/build-iphone-trial.sh --team TEAMID`. Sign both with the same team, use the same Apple Account, and enable iCloud Passwords & Keychain. Confirm the signed entitlements contain the identical AI sharing group. Verify a pre-existing local trial connection appears after unlock without exporting any credentials. On another signed device, verify an API key, label, model and endpoint arrive together, remain unselected until chosen, and can make a request. Rotate and remove a test key; repeat with one device offline, delayed Keychain delivery, lock/unlock, a Keychain permission failure and an Apple Account change. A local save must survive cloud unavailability, and removal must not fall back to another connection.

ChatGPT registration arrival must show an account without claiming plan authorization. Confirm Mac reauthorization reuses that issued client ID, preserves the local host ID, rejects a different verified subject, and retains the other device's independent session. Verify the paired iPhone/iPad session through the encrypted handoff described in README; a shared registration alone must not claim plan access. No access/refresh/ID token or host ID may appear in a shared record. These hardware/provisioning checks remain required; unsigned Mac and iOS Simulator builds only validate compilation and the synthetic reconciliation tests.

## ChatGPT device pairing acceptance

Use the actual signed iPhone/iPad app and the local Mac trial with its existing account. Create a phone request, compare its complete code on Mac, authorize, transfer only the encrypted file, verify the recipient account and explicitly connect. Confirm model listing and a completed Responses inference using synthetic text on the phone. Confirm the original Mac connection still works. Verify independent renewal and device sign-out/revocation on both hosts before claiming independent refresh families; new token values alone are insufficient proof. A transferred session may lack host-specific attribution/revocation as documented by OpenAI.

Exercise wrong recipient, swapped code, malformed/oversized files, corrupted ciphertext, expired/replaced request, wrong subject/client/nonce, replay after refresh or sign-out, privacy lock during verification, and cancellation after token issuance. Simulate a successful Keychain write followed by failed readback: verify a confirmed rollback happens before grant revocation, or keep a potentially durable encrypted grant usable while reporting the uncertain save. Confirm no plaintext token/private key appears in exports, shared Keychain items, logs, backups or diagnostics. Verify the physical-device signature and provisioning profile independently of compilation.
