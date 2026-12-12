# Installation and releases

## Install from a checkout

Use macOS 14 or later with the Swift 6 toolchain. The package has no external dependencies. Run from the repository root.

```sh
swift build -c release
Tests/install-smoke.sh .build/release/macagenda
Scripts/install.sh
export PATH="$HOME/.local/bin:$PATH"
command -v macagenda
macagenda doctor --json
```

The installer copies the binary to `$HOME/.local/bin/macagenda`, stores its SHA-256 in the same directory and runs the installed binary's `doctor` command. It leaves shell profiles unchanged. Persist the PATH line in your shell configuration if needed. Local agents can use the absolute path even when they start with a different PATH.

To change the destination, pass `--prefix "$HOME/Tools"` to both scripts. The executable then lives at `$HOME/Tools/bin/macagenda`. Choose a user-owned directory. Neither script requires sudo.

## Install a published archive

These are example filenames for tag `v1.0.0`. Only use an archive and checksum from a trusted, published [GitHub Release](https://github.com/kimminui/mac-calendar-reminders-cli/releases). Until such a release is available, use the source build. In a clean directory containing the ZIP and its matching `SHA256SUMS`, run the following.

```sh
shasum -a 256 -c SHA256SUMS
ditto -x -k macagenda-v1.0.0-macos-universal.zip .
cd macagenda-v1.0.0-macos-universal
shasum -a 256 -c macagenda.sha256
codesign --verify --strict --all-architectures macagenda
Scripts/install.sh
"$HOME/.local/bin/macagenda" doctor --json
```

Stop on a failed check. Checksums detect changes to the downloaded bytes. To inspect the signing authority, use `codesign -dv --verbose=4 macagenda`. A successful integrity check alone does not establish a Developer ID or notarization. If macOS blocks the download, keep Gatekeeper enabled and use a verified source checkout or a trusted signed release.

## Upgrade or uninstall

Run the new version's installer with the original prefix. The scripts refuse to replace or remove a symlink, an unmanaged executable or one whose checksum has changed. If installation was interrupted or the receipt is missing, inspect the two files manually before continuing.

```sh
Scripts/uninstall.sh --check
Scripts/uninstall.sh
```

The uninstall script removes only the verified executable and its installation checksum. It preserves the separate write journal under `~/Library/Application Support/macagenda`, the agent skill and macOS permissions. Deleting journal entries can cause duplicate creates on a later retry.

## Permissions across hosts

Apple's [EventKit access guide](https://developer.apple.com/documentation/eventkit/accessing-the-event-store) explains why reads require full access. Authorize only the services you intend to use. Run `doctor --json` separately from the terminal and the agent's actual local execution host before requesting permission there. An app, its helper, a different signing identity or a different sandbox can change how macOS attributes a request. See [Apple's explanation of responsible code](https://developer.apple.com/forums/thread/678819). Recheck status after upgrades. Review Calendars and Reminders under System Settings → Privacy & Security if a request is denied.

## Prepare a release

1. From a clean, reviewed checkout, ensure the CLI version and changelog match the intended tag. Run `Scripts/test.sh`. Keep live EventKit tests disabled in CI.
2. On a Mac with an SDK supporting both targets, run `Scripts/package-release.sh v1.0.0`. The optional second argument changes the output directory. The default is `.build/release-assets`.
3. Check the ZIP and `SHA256SUMS` in that directory. Inspect the extracted Mach-O with `lipo -archs macagenda` and `xcrun vtool -show-build macagenda`. Run the installation smoke test on the extracted binary. Record actual OS, architecture and integration test results in the release notes.
4. A maintainer's push of a matching `vMAJOR.MINOR.PATCH` tag triggers [release.yml](https://github.com/kimminui/mac-calendar-reminders-cli/blob/main/.github/workflows/release.yml). The job tests, builds a universal archive, verifies the extracted checksums, exercises installation in a temporary prefix and [creates a draft release](https://cli.github.com/manual/gh_release_create). It needs repository contents write permission and a preexisting tag. Publication is a separate maintainer action.

The package targets Apple Silicon (`arm64`) and Intel (`x86_64`), both with macOS 14 as the minimum OS. Packaging fails if either slice is missing. [Universal builds](https://developer.apple.com/documentation/apple-silicon/building-a-universal-macos-binary) allow cross-compilation. The smoke test executes the build host's slice. Validate the other slice and the minimum OS on suitable hardware before claiming runtime compatibility. A machine without a dual-target SDK can still build its host architecture from source.

## Signing and notarization

The draft workflow uses ad hoc signatures on both slices for integrity. It does not load Apple credentials. Before publicly distributing a signed release, provision a [Developer ID Application certificate](https://developer.apple.com/documentation/security/resolving-common-notarization-issues) and a notary keychain profile on a trusted Mac. Keep keys and credentials out of source control. With the tag checked out, run the following with your own signing identity and profile.

```sh
export MACAGENDA_SIGN_IDENTITY='Developer ID Application: Publisher Name (TEAMID)'
Scripts/package-release.sh v1.0.0 .build/signed
xcrun notarytool submit .build/signed/macagenda-v1.0.0-macos-universal.zip \
  --keychain-profile macagenda-notary --wait
```

The signing path enables the hardened runtime and a secure timestamp before computing the hashes. Confirm an accepted submission, inspect the signing authority and verify Gatekeeper on a clean Mac. Apple's [notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow) explains why ZIP archives and standalone binaries cannot have a ticket stapled directly. An offline distribution requiring stapling needs a suitable signed container. Replace both the draft ZIP and checksum file with the verified pair, update the draft notes to describe the actual signing state and review before publishing.

## Homebrew assessment

A [separate tap](https://docs.brew.sh/How-to-Create-and-Maintain-a-Tap) is a practical option after the first signed release. A [formula](https://docs.brew.sh/Formula-Cookbook) can pin the universal ZIP URL and SHA-256, install `macagenda` with `bin.install` and test `doctor --json` without permission prompts. It should let Homebrew own the prefix and avoid mixing its files with the managed installer. No tap or formula is published by this workflow.
