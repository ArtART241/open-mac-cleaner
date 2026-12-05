<div align="center">

# ⚠️ VIBE-CODED PROJECT ⚠️

**This app was written almost entirely by an AI coding assistant, with a human steering.**<br>
Read the code before you trust it with your files. It is **not regularly maintained**: issues and pull requests may sit unanswered for a long time.

</div>

---

<div align="center">

# Open Mac Cleaner

**A tiny, native macOS cleaner for developers that would rather do nothing than delete the wrong thing.**

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![App size](https://img.shields.io/badge/app-1.6%20MB-brightgreen)
![Dependencies](https://img.shields.io/badge/dependencies-none-brightgreen)
![License: MIT](https://img.shields.io/badge/license-MIT-blue)
![Maintenance](https://img.shields.io/badge/maintained-not%20regularly-lightgrey)

![Overview](docs/overview.png)

</div>

## Table of contents

- [What it does](#what-it-does)
- [How it decides what's safe](#how-it-decides-whats-safe)
- [What it looks at](#what-it-looks-at)
- [Installation](#installation)
- [Usage](#usage)
- [Command-line tool](#command-line-tool)
- [Project structure](#project-structure)
- [Development](#development)
- [Known limits](#known-limits)
- [Maintenance status](#maintenance-status)
- [Contributing](#contributing)
- [License](#license)

## What it does

Open Mac Cleaner finds the disk space developers lose to build output, package caches, Docker leftovers, old logs and data of apps you've already uninstalled. Then it helps you get that space back **without guessing**.

- 🧠 **Explains itself.** Every item comes with the reasons it is (or isn't) safe to remove.
- 🛡️ **Cautious by default.** Anything uncertain needs your explicit confirmation; anything risky can't be selected at all.
- ♻️ **Reversible.** Files go to the Trash, every action is logged, and the History screen can put them back.
- 🪶 **Tiny.** A 1.6 MB app, about 38 MB of memory when idle, no dependencies, no network access, no telemetry.
- ⌨️ **Scriptable.** A companion CLI (`omc`) scans and cleans from the terminal.

## How it decides what's safe

Every item gets one of three verdicts:

| Verdict | Meaning | Pre-selected? |
|---|---|---|
| ✅ **Safe** | An explicit rule says it rebuilds itself, and no safety check objected | yes |
| ⚠️ **Needs review** | Probably junk, but something is uncertain. The reasons are shown, and ticking it opens a confirmation sheet | never |
| 🔒 **Protected** | Must not be removed. Shown for transparency only | never selectable |

**Review is the default.** An item becomes Safe only when a rule matches it explicitly. Checks can only make a verdict stricter, and they run in this order:

1. **Hard denylist** (checked again right before deleting). System folders, `~/.ssh`, `~/.aws`, `~/.kube`, `~/.config`, keychains, iCloud and cloud storage, any `.git` folder, `.env*`, `*.pem`/`*.key`, git repository roots, other volumes, and your own exclusions. Symlinked parents are resolved, so `~/link-to-usr/bin` can't escape your home folder.
2. **Git awareness.** A build folder must be ignored by git (`git check-ignore`). If it contains tracked files it's Protected. If it isn't ignored, it may be committed content, so it needs review. Ambiguous names such as `build/`, `dist/` or `bin/` only become Safe when git ignores them. All git calls use `--no-optional-locks`, so scanning never touches `.git/index`.
3. **Project activity.** A project you worked on within 14 days (last commit or source file edits) needs review.
4. **Running processes.** If a dev server, watcher or shell is running inside the project (via libproc), the item needs review. The same applies when the app that owns a cache, or the tool that uses it (`xcodebuild`, Gradle, npm…), is running.
5. **Toolchains.** nvm and pyenv versions referenced by `.nvmrc`, `.python-version`, `.tool-versions` or a virtualenv's `pyvenv.cfg` in your projects are Protected, and so is your default version.

<p align="center"><img src="docs/review-sheet.png" width="520" alt="Review sheet"></p>

### Before anything is removed

- **A preview sheet** lists every item, its size and exactly what will happen to it.
- **Every target is re-validated:** it must still exist, still pass the denylist, and have the same modification time as at scan time, to the nanosecond. Nothing new may be running in its project. Anything that changed is skipped and logged.
- **Files go to the Trash** (`Put Back` works). Each action is written to `~/Library/Application Support/OpenMacCleaner/audit.jsonl`, and **History** can restore it.
- **Docker and Homebrew** are cleaned only through their own CLIs (`docker builder prune`, `brew cleanup`) and never by deleting their files. Docker volumes always need review.
- **Optional:** in Settings, Safe caches that rebuild themselves can be deleted directly instead of going to the Trash. This is off by default.

## What it looks at

![Build output](docs/build-output.png)

| Category | What's in it |
|---|---|
| **Project build output** | `node_modules`, `target` (Cargo/Maven), `.venv`, SwiftPM `.build`, `.next`, `.nuxt`, `.svelte-kit`, `.gradle`, `.dart_tool`, `DerivedData`, `Pods`, `build`, `dist`, `bin`/`obj`, `vendor` and more. A folder only counts when the matching project file (`package.json`, `Cargo.toml`…) is next to it. |
| **Developer caches** | Package managers (npm, Yarn, Bun, pip, uv, Poetry, Gradle, Maven, CocoaPods, SwiftPM, Go, Cargo, Composer); Xcode (DerivedData, Archives, DeviceSupport, simulator caches); editors (VS Code, Cursor, JetBrains); Podman VM image downloads, Homebrew, and old nvm/pyenv versions. |
| **Docker** | Build cache, dangling and unused images, stopped containers, unattached volumes. |
| **System junk** | App caches; logs and crash reports older than 30 days; downloads older than 90 days (always for review). Zips that are already extracted, duplicate "(1)" files and installers of apps that are already installed are pointed out. |
| **App leftovers** | Data of uninstalled apps in Application Support, Containers, Group Containers, Preferences and similar folders, grouped per app. Login items that point to programs that no longer exist. |
| **Large & old files** | Over 500 MB and not opened for 90 days. Always for review. |

By default, projects are looked for in `~/projects`, `~/Developer`, `~/code`, `~/src`, `~/dev`, `~/workspace`, `~/repos` and `~/git`. You can change this in Settings.

## Installation

### Download (easiest)

**Requirements:** macOS 14 or later, Apple Silicon (M1 or newer). Intel Macs aren't supported by the download; build from source instead.

1. Download `Open-Mac-Cleaner-<version>-arm64.zip` from the [latest release](https://github.com/ArtART241/open-mac-cleaner/releases/latest).
2. Unzip it and drag **Open Mac Cleaner.app** into your Applications folder.
3. Open it. macOS will refuse the first time, because the app isn't notarized by Apple (see below). Then go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. You only need to do this once.

> [!IMPORTANT]
> **Why the warning?** The app is not signed with a paid Apple Developer ID and isn't notarized, so Gatekeeper can't vouch for it. That's expected for this project, not a sign of a broken download. If you'd rather not trust a prebuilt binary, build it from source below; it's the exact same code.
>
> Prefer the terminal? Instead of step 3 you can clear the quarantine flag yourself:
> ```bash
> xattr -dr com.apple.quarantine "/Applications/Open Mac Cleaner.app"
> ```
>
> Each release lists a SHA-256 checksum. Verify the zip with `shasum -a 256 Open-Mac-Cleaner-*.zip`.

After updating to a new version you may need to grant Full Disk Access again: macOS ties that permission to the app's signature, and unsigned builds get a new one every time.

### Build from source

Takes about a minute. It builds for the Mac you run it on, so this is also the way to go on Intel Macs (untested there).

**Requirements:** macOS 14 or later and Swift 6. The Xcode **Command Line Tools** are enough (`xcode-select --install`); full Xcode is not needed.

```bash
git clone https://github.com/ArtART241/open-mac-cleaner.git
cd open-mac-cleaner
scripts/bundle.sh --install
```

This builds `build/Open Mac Cleaner.app` and copies it to `~/Applications`. Leave out `--install` to only build it. The build fails on purpose if the app grows past 10 MB.

A build you make yourself never gets the quarantine flag, so Gatekeeper won't complain about it.

## Usage

1. Open **Open Mac Cleaner**. For a complete scan, grant **Full Disk Access** under *System Settings → Privacy & Security*. The app shows a banner when it's missing.
2. Click **Scan My Mac**. Results stream in per category.
3. Safe items are pre-selected. Tick review items one by one; each opens a sheet explaining why the app is unsure.
4. Click **Clean…**, check the preview, and confirm.
5. Changed your mind? Open **History** and restore the item, as long as the Trash hasn't been emptied.

## Command-line tool

```bash
swift build -c release --product omc
.build/release/omc scan                      # everything, read-only
.build/release/omc scan --json -c dev,caches # JSON, selected categories
.build/release/omc clean -c dev              # dry run: lists Safe items only
.build/release/omc clean -c dev --yes        # moves them to the Trash
.build/release/omc history
.build/release/omc restore <id>
```

Categories: `dev`, `caches`, `docker`, `junk`, `leftovers`, `large`. The CLI only ever cleans **Safe** items; review items need the app's confirmation sheet.

## Project structure

```
Sources/CleanerCore/     scanning, safety pipeline, executor, audit log (no UI)
Sources/OpenMacCleaner/  SwiftUI app
Sources/omc/             command-line tool
Tests/                   Swift Testing suites with throwaway git fixtures
scripts/                 bundle.sh, test.sh, make-icon.swift, make-demo-home.sh
Resources/               app icon
docs/                    screenshots used in this README
```

## Development

```bash
swift build                 # debug build of everything
scripts/test.sh             # test suite (creates throwaway git repos in a temp folder)
scripts/bundle.sh           # release .app with the size check
```

**Screenshots.** The app can render its own screenshots without Screen Recording permission. To avoid showing your own files, point it at a fake home folder:

```bash
scripts/make-demo-home.sh /tmp/omc-demo
OMC_DEMO_HOME=/tmp/omc-demo OMC_SNAPSHOT_DIR=/tmp/omc-shots \
  "build/Open Mac Cleaner.app/Contents/MacOS/OpenMacCleaner"
rm -rf /tmp/omc-demo
```

**Toolchain notes** (Command Line Tools without Xcode):

- In the macOS 27 SDK, `@State` is a macro whose plugin ships only with Xcode. The app uses `@ViewState`, a type alias for the same property wrapper.
- `swift test` doesn't load the swift-testing macro plugin by itself, so `scripts/test.sh` passes it explicitly.

## Known limits

- **Sizes may overstate what you get back.** They are allocated bytes; APFS clones and hard links can share space.
- **Docker image sizes are estimates.** Layers shared between images are counted once per image.
- **"Last used" is a best guess.** It comes from Spotlight's last-opened date, the date added and the modification time. macOS doesn't track access times reliably.
- **No scheduled background scans.** Simulator cleanup via `simctl` is also missing, because it needs Xcode.
- **Downloads are Apple Silicon only.** Intel Macs need to build from source, which hasn't been tested.
- **Not notarized.** Downloaded builds need a one-time "Open Anyway" (see [Installation](#installation)).

## Maintenance status

This is a personal side project that was **vibe-coded**: most of the code was generated by an AI assistant and reviewed and tested by a human. It works for what it was built for, but it is **not regularly maintained**. There is no release schedule, and issues or pull requests may go unanswered.

If you depend on it, fork it.

## Contributing

Bug reports and pull requests are welcome, with the caveat above. If you open a PR:

- Run `scripts/test.sh` and make sure it passes.
- New cleanup rules must default to **Needs review** unless they're unambiguously regenerable.
- Keep the app small: `scripts/bundle.sh` must stay under its 10 MB budget, and no third-party dependencies.

## License

[MIT](LICENSE). Use at your own risk: the software is provided as is, without warranty of any kind. Always keep backups.
