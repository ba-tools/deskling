# Package Deskling for macOS

On a Mac with Xcode 26 and its command-line tools, run the following from the checkout. Xcode downloads the pinned Sparkle framework on the first build.

```sh
scripts/package-macos.sh
```

The script builds a universal Release app for Apple silicon and Intel on macOS 14 or later, checks its code signature and architecture slices, and produces a compressed disk image under `build/releases/<version>-<build>/`. The image contains Deskling.app and an Applications shortcut. The default package uses ad-hoc signing and works offline. It has no update channel.

## Make an updatable build

Use a persistent, app-specific Sparkle Ed25519 signing key. Set `BAT_UPDATE_KEY_FILE` to a protected file containing the base64-encoded private seed. Sparkle’s `generate_keys --account <account>` can create a key in the login Keychain and its `-x <file>` option can export it to a private file outside the checkout. The packaging script embeds the public half in the app. Keep the private seed backed up for all future releases on that channel.

```sh
export BAT_UPDATE_KEY_FILE="/path/to/private/BAT-update-key"
export BAT_UPDATE_FEED="https://your-release-host.example/bat/appcast.xml"
export BAT_DOWNLOAD_PREFIX="https://your-release-host.example/bat/v0.1.0/"
scripts/package-macos.sh
```

Use the same feed URL across releases. The download prefix names the directory that will serve the versioned DMG. The script signs the DMG, generates `appcast.xml`, then checks the signature with the key embedded in Deskling and verifies the build, filename, URL and size. The app contacts the feed when the user chooses **Check for Updates…**. Sparkle verifies the downloaded archive before extraction.

Set the version and increasing build number in `project.yml` and regenerate the checked-in Xcode project with `xcodegen generate`. Override either for a candidate with `BAT_VERSION` and `BAT_BUILD`. Choose another output directory with `BAT_OUTPUT_DIR` to keep builds with matching versions separate.

## Apple signing and first-open approval

Set `BAT_SIGN_IDENTITY` to a **Developer ID Application** identity to sign with hardened runtime. To submit to Apple, also set `BAT_NOTARY_PROFILE` to an existing notarytool Keychain profile. The script submits and staples the app, packages it, signs and notarizes the disk image, then creates the update signature from the final bytes. A downloaded ad-hoc build may require **Open Anyway** approval in **System Settings → Privacy & Security**. [Apple’s direct-distribution guidance](https://developer.apple.com/developer-id/)

## Check a release

1. Mount the DMG, drag Deskling into Applications, eject the image, then launch the installed copy. Check the welcome bubble, offline play and the Deskling menu on a fresh Mac.
2. To exercise the updater privately, use a separate `BAT_BUNDLE_ID`, test key and HTTP feed on loopback. Build two versions with increasing build numbers. Install the older app in a writable Applications folder. Serve the newer DMG and its appcast at the configured URLs. Choose **Check for Updates…**, install, then confirm the relaunched app’s bundle version. Give each test version its own archive name.
3. For publication, upload the versioned DMG first. Verify its download, then publish the matching appcast at the stable URL. Test an upgrade from the previous public version using those URLs.

[Sparkle distribution documentation](https://sparkle-project.org/documentation/)

## Publish on GitHub

The official repository is [ba-tools/deskling](https://github.com/ba-tools/deskling). Keep the signing seed on the release machine. After committing and pushing the release version, set `BAT_UPDATE_KEY_FILE` and run `scripts/release-github.sh`. The script packages the tagged source, stages the DMGs and appcast in a draft, and publishes the release once all assets are present. It requires an authenticated GitHub CLI with release access. An interrupted draft can be retried with the same command.

The website uses the [permanent download](https://github.com/ba-tools/deskling/releases/latest/download/Deskling.dmg). Installed copies use the [latest appcast](https://github.com/ba-tools/deskling/releases/latest/download/appcast.xml). The feed for each release references its immutable versioned DMG.

Publish the identical `BAT.dmg` asset with every release for existing download links. Keep the original bundle identifier, preference keys, Keychain services and Sparkle signing key so installed copies can update and people who move from BAT keep their settings. BAT 0.1.1 and 0.1.2 look for updates at this repository's former address, which no longer exists, so they need one install by hand. Never rename or recreate the repository without checking this address in every released version.
