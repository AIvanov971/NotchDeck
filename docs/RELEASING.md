# Releasing NotchDeck

Both apps share one version number and one tag (`vX.Y.Z`). Pushing the tag runs
[`.github/workflows/release.yml`](../.github/workflows/release.yml), which builds the
macOS app and both Windows builds and creates a **draft** GitHub release. Publishing
the draft is the only manual step.

## Why the macOS signature matters

macOS remembers Accessibility (and the other permissions) by the app's
*designated requirement*: the bundle ID plus the signing certificate. Since v0.2.1
every release is signed with the same self-signed "NotchDeck Local Signing"
certificate, so users keep their permissions across updates. A release signed with
anything else (ad hoc, or a new certificate) makes every user grant Accessibility
again.

[`Scripts/designated-requirement.txt`](../Scripts/designated-requirement.txt) holds the
requirement users already trust. The release workflow refuses to publish a build
that doesn't match it. You can check any build yourself:

```bash
Scripts/bundle.sh --verify-dr build/NotchDeck.app
```

Change that file only on purpose, e.g. when moving to an Apple Developer ID, and
say in the release notes that users must allow Accessibility once more.

## One-time setup

You need the certificate that `Scripts/setup-signing.sh` created on your Mac
(in `~/Library/Keychains/notchdeck-signing.keychain-db`).

1. **Export it as a .p12 file** with a passphrase you choose. macOS may ask for the
   keychain password; it's empty, so just press Return.

   ```bash
   security export -k ~/Library/Keychains/notchdeck-signing.keychain-db -t identities -f pkcs12 -P "CHOOSE-A-PASSPHRASE" -o ~/Desktop/notchdeck-signing.p12
   ```

2. **Create the `release` environment** in GitHub: repository → Settings →
   Environments → New environment → `release`. Under *Deployment protection rules*,
   tick **Required reviewers** and add yourself, so no workflow can use the
   certificate without your approval.

3. **Add the two secrets to that environment** (not as repository secrets):

   ```bash
   base64 -i ~/Desktop/notchdeck-signing.p12 | gh secret set MAC_SIGNING_P12 --env release --repo AIvanov971/NotchDeck
   ```

   ```bash
   gh secret set MAC_SIGNING_P12_PASSWORD --env release --repo AIvanov971/NotchDeck
   ```

   (The second command asks for the passphrase from step 1.)

4. **Keep an offline backup** of the .p12 and its passphrase (e.g. in a password
   manager), then delete `~/Desktop/notchdeck-signing.p12`. If the certificate is
   ever lost, every user has to grant Accessibility again.

5. **The update key** (macOS updates, Sparkle) already exists: it was created on
   2026-11-30 in your login keychain under the account `notchdeck`, and its public
   half is `SUPublicEDKey` in `Sources/NotchDeck/Resources/Info.plist`. Check it with:

   ```bash
   swift package resolve && .build/artifacts/sparkle/Sparkle/bin/generate_keys --account notchdeck -p
   ```

   The printed key must equal `SUPublicEDKey`. Never generate a new one: installed
   copies only accept updates signed with this key.

6. **Add the private update key to the `release` environment**, then back it up
   next to the .p12 and delete the exported file:

   ```bash
   .build/artifacts/sparkle/Sparkle/bin/generate_keys --account notchdeck -x ~/Desktop/sparkle-private-key.txt
   ```

   ```bash
   gh secret set SPARKLE_ED_PRIVATE_KEY --env release --repo AIvanov971/NotchDeck < ~/Desktop/sparkle-private-key.txt
   ```

   If this key is lost, copies already installed can never update again; users would
   have to download a new version by hand.

7. **Turn on GitHub Pages** after publishing the first release (the Appcast workflow
   creates the `gh-pages` branch): Settings → Pages → *Deploy from a branch* →
   `gh-pages`, folder `/ (root)`. Then
   <https://aivanov971.github.io/NotchDeck/appcast.xml> should load.

> Anyone with the .p12 can sign an app that macOS treats as NotchDeck, including its
> Accessibility permission. Never commit it, never store it as a repository-wide
> secret, and never paste it into an issue or chat. The same goes for the update key.

## Making a release

1. Pick the version and write it into both apps:

   ```bash
   Scripts/set-version.sh 0.3.0
   ```

   This updates `Info.plist`, `windows/NotchDeck/NotchDeck.csproj` and
   `windows/NotchDeck/app.manifest`. Betas look like `0.4.0-beta.1`.

   Write the release notes in `docs/release-notes/v0.3.0.md` (Markdown, for
   users). They become the GitHub release text and the "What's new" in the Mac
   update window. Without the file, GitHub lists the merged pull requests instead.

2. Run the checks, then commit and merge to `main` as usual:

   ```bash
   swift test && make app && Scripts/bundle.sh --verify-dr
   ```

3. Tag the merged commit and push the tag:

   ```bash
   git tag v0.3.0 && git push origin v0.3.0
   ```

4. In the Actions tab, open the **Release** run and approve the `release`
   environment when it asks.
5. When the run finishes, open the draft under Releases, edit the generated notes,
   and click **Publish**. Tags with `-beta.N` are published as prereleases.
6. Publishing starts the **Appcast** workflow; approve the `release` environment
   again. It adds the release to the update feed (betas only for people who chose
   *Beta* in Settings → About), using the release notes as the "What's new" text.
   Installed copies find it on their next daily check, or right away with
   **Check for Updates…** in the menu.

## How updates work (macOS)

- The app uses [Sparkle](https://sparkle-project.org) 2. It checks
  `https://aivanov971.github.io/NotchDeck/appcast.xml` once a day (users can turn
  that off in Settings → About) and when the user chooses **Check for Updates…**.
- The feed and every update zip are signed with the update key. The app rejects an
  unsigned or changed feed (`SURequireSignedFeed`) and any zip whose signature
  doesn't match `SUPublicEDKey`.
- Sparkle replaces the app in place. The new copy carries the same signature (the
  release workflow checks it), so Accessibility stays granted.
- To try an update without publishing anything, serve a signed test feed from your
  Mac and point a test copy at it with
  `defaults write io.github.notchdeck.NotchDeck updates.feedURL http://127.0.0.1:8765/appcast.xml`
  (delete the key afterwards). Updates still need a valid signature.

### If a job is cancelled with "not acquired by Runner"

GitHub's arm64 macOS runners are sometimes short of capacity, and a job that waits
about 15 minutes for one is cancelled before it runs a step. The Release and Appcast
workflows therefore run their macOS jobs on Intel runners (`macos-15-intel`); the app
is still universal. If it happens anyway, re-run the failed jobs. A release whose tag
predates a workflow fix can be rebuilt with the current workflow from `main`:
Actions → **Release** → *Run workflow* (branch `main`) → the tag → untick **dry_run**.

### Trying it without making a release

Actions → **Release** → *Run workflow*, enter an existing tag and leave **dry_run**
ticked. The zips appear as workflow artifacts and no release is created.

## Homebrew and winget

`.github/workflows/distribute.yml` runs when a stable release is published: it updates
the Homebrew cask and opens a winget pull request. Until the one-time steps below are
done, each part just logs a notice and skips. Betas aren't distributed this way.

**Homebrew (one time):**

1. Create a **public** repository `AIvanov971/homebrew-tap` and add
   [`packaging/homebrew/notchdeck.rb`](../packaging/homebrew/notchdeck.rb) as
   `Casks/notchdeck.rb`. People can then install with
   `brew tap aivanov971/tap && brew trust aivanov971/tap && brew install --cask aivanov971/tap/notchdeck`
   (Homebrew 7 refuses casks from a tap you haven't trusted).
2. Create a fine-grained personal access token with *Contents: Read and write* on
   `homebrew-tap` only, and add it to the `release` environment:

   ```bash
   gh secret set HOMEBREW_TAP_TOKEN --env release --repo AIvanov971/NotchDeck
   ```

The official homebrew/cask repository only takes notarized apps (since Homebrew 5),
so the tap is the way until NotchDeck has an Apple Developer ID.

**winget (one time):**

1. Submit the first version by hand: in a fork of `microsoft/winget-pkgs`, add the three
   files from [`packaging/winget/`](../packaging/winget/) under
   `manifests/a/AIvanov971/NotchDeck/0.3.0/` and open a pull request (or run
   `wingetcreate submit packaging/winget` on Windows). Microsoft's bots install it,
   scan it and then merge it; after that `winget install AIvanov971.NotchDeck` works.
2. Create a classic personal access token with the `public_repo` scope (wingetcreate
   needs it to open pull requests from your fork) and add it:

   ```bash
   gh secret set WINGET_TOKEN --env release --repo AIvanov971/NotchDeck
   ```

From then on each published release updates both by itself. To retry one: Actions →
**Distribute** → *Run workflow* with the tag.

## Version numbers

| | Example | Notes |
|---|---|---|
| Tag | `v0.3.0`, `v0.4.0-beta.1` | One tag for both apps |
| `CFBundleShortVersionString` / csproj `<Version>` | `0.3.0`, `0.4.0-beta.1` | What users see |
| `CFBundleVersion` (build number) | `30099`, `40001` | `(major*10000 + minor*100 + patch)*100` plus 99 for a final release or N for beta N. It only ever goes up, which the macOS updater relies on. |
| `app.manifest` | `0.3.0.0` | Windows needs four numbers |

## Release files

| File | Contents |
|---|---|
| `NotchDeck-macOS-vX.Y.Z.zip` | Universal app (Apple silicon + Intel) |
| `NotchDeck-Windows-vX.Y.Z-x64-Setup.exe` | Installer (per user, no admin), x64 |
| `NotchDeck-Windows-vX.Y.Z-arm64-Setup.exe` | Installer, ARM |
| `NotchDeck-Windows-vX.Y.Z-x64.zip` / `-arm64.zip` | Portable copy that also updates itself |
| `NotchDeck-X.Y.Z-win-x64-full.nupkg` / `-win-arm64-full.nupkg` | Update packages the Windows app downloads |
| `releases.win-x64.json` / `releases.win-arm64.json` | Windows update feeds (Velopack), plus `assets.*.json` and `RELEASES-*` |
| `SHA256SUMS.txt` | Checksums of the zips, installers and packages |

Don't rename or delete the `.nupkg` and `.json` files of a published release:
installed Windows copies look for them by name.

## How updates work (Windows)

- The app uses [Velopack](https://velopack.io). Installed and portable copies ask
  GitHub Releases once a day (30 seconds after start, then every 24 hours) and when
  the user clicks **Check now** or **Check for updates…** in the tray.
- x64 and ARM builds are separate Velopack channels (`win-x64`, `win-arm64`);
  each installed copy stays on its own. *Include beta versions* also considers
  pre-releases.
- A downloaded update installs the next time NotchDeck starts, or right away with
  **Restart to update**. Velopack checks each package's SHA-256 from the feed before
  installing. The packages aren't Authenticode-signed yet (see the roadmap).
- Settings and macros live in `%APPDATA%\NotchDeck` and aren't touched.

Before v0.3.0 the macOS app and the Windows app had separate tags
(`v0.2.1`, `windows-v0.1.0`). Those releases stay as they are.
