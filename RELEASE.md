# HumanTrail release preparation

The app includes release builds, app icons, a privacy manifest, encrypted journal storage, optional encrypted iCloud sync and optional ChatGPT features. Distribution still requires an Apple Developer team, signing and live service verification. The app has not been submitted or published.

## Try the local Mac build

Run `./Scripts/run-local.sh` to build and launch **HumanTrail Local**. It uses the `LOCAL_DEVELOPMENT` compile condition, a separate bundle ID and journal directory, and dedicated Mac login Keychain items. Shipping configurations exclude the local Keychain providers. The script signs the local app ad hoc and does not request production entitlements or enable iCloud.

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
