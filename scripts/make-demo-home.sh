#!/bin/zsh
# Creates a fake home folder full of made-up projects, caches and leftovers, so README
# screenshots can be taken without showing anyone's real files.
#
#   scripts/make-demo-home.sh /tmp/omc-demo
#   OMC_DEMO_HOME=/tmp/omc-demo OMC_SNAPSHOT_DIR=/tmp/omc-shots \
#     "build/Open Mac Cleaner.app/Contents/MacOS/OpenMacCleaner"
#
# Uses roughly 1 GB of disk. Delete the folder afterwards.
set -euo pipefail
DEMO="${1:?usage: make-demo-home.sh <empty-folder>}"
[[ -e "$DEMO" ]] && { echo "$DEMO already exists" >&2; exit 1; }
mkdir -p "$DEMO"
cd "$DEMO"

# blob <path> <MB>: a file with real (allocated) bytes.
blob() { mkdir -p "$(dirname "$1")"; dd if=/dev/zero of="$1" bs=1m count="$2" status=none; }
# age <days> <path>...: set modification times (recursively) to <days> ago.
age() { local d=$1; shift; local t=$(date -v-"${d}"d +%Y%m%d%H%M); for p in "$@"; do find "$p" -exec touch -h -t "$t" {} +; done; }
# repo <dir> <days> <ignore...>: a git repo whose only commit is <days> old.
repo() {
  local dir=$1 days=$2; shift 2
  printf '%s\n' "$@" > "$dir/.gitignore"
  local when="$(( $(date +%s) - days * 86400 )) +0000"
  ( cd "$dir"
    git -c init.defaultBranch=main init -q
    git add -A
    GIT_AUTHOR_DATE="$when" GIT_COMMITTER_DATE="$when" \
      git -c user.name=Demo -c user.email=demo@example.com commit -qm "Initial commit" )
}

echo "→ Projects"
P=projects
mkdir -p $P/weather-dashboard/src $P/tiny-grep/src $P/ml-experiments $P/android-notes/app \
         $P/menubar-timer/Sources $P/portfolio/src
# Next.js app, untouched for 6 weeks.
echo '{"name":"weather-dashboard"}' > $P/weather-dashboard/package.json
echo 'export default function Page() {}' > $P/weather-dashboard/src/page.tsx
blob $P/weather-dashboard/node_modules/next/dist.bin 160
blob $P/weather-dashboard/.next/cache/webpack.bin 45
repo $P/weather-dashboard 45 node_modules/ .next/
age 45 $P/weather-dashboard
# Rust CLI.
printf '[package]\nname = "tiny-grep"\n' > $P/tiny-grep/Cargo.toml
echo 'fn main() {}' > $P/tiny-grep/src/main.rs
blob $P/tiny-grep/target/debug/tiny-grep 120
repo $P/tiny-grep 70 target/
age 70 $P/tiny-grep
# Python experiments with a virtualenv.
echo 'numpy' > $P/ml-experiments/requirements.txt
blob $P/ml-experiments/.venv/lib/site-packages/numpy.bin 90
echo 'home = /usr/bin' > $P/ml-experiments/.venv/pyvenv.cfg
repo $P/ml-experiments 120 .venv/
age 120 $P/ml-experiments
# Android app.
echo 'plugins {}' > $P/android-notes/build.gradle
echo 'class Main' > $P/android-notes/app/Main.kt
blob $P/android-notes/.gradle/8.5/fileHashes.bin 20
blob $P/android-notes/build/outputs/app.apk 15
repo $P/android-notes 200 .gradle/ build/
age 200 $P/android-notes
# Swift package.
echo '// swift-tools-version: 6.0' > $P/menubar-timer/Package.swift
echo 'print("hi")' > $P/menubar-timer/Sources/main.swift
blob $P/menubar-timer/.build/debug/menubar-timer 75
repo $P/menubar-timer 30 .build/
age 30 $P/menubar-timer
# Site you're working on right now: its node_modules needs review.
echo '{"name":"portfolio"}' > $P/portfolio/package.json
blob $P/portfolio/node_modules/astro/dist.bin 60
echo 'body {}' > $P/portfolio/src/style.css
repo $P/portfolio 3 node_modules/
age 3 $P/portfolio/node_modules
touch $P/portfolio/src/style.css

echo "→ Caches"
blob .npm/_cacache/content-v2/sha512/blob 80
blob Library/Caches/pip/http/blob 35
blob Library/Developer/Xcode/DerivedData/MenubarTimer-abcdefg/Build/blob 100
blob .gradle/caches/modules-2/blob 30
blob Library/Caches/com.example.PhotoStudio/Cache.db 20
age 10 .npm Library/Caches Library/Developer .gradle

echo "→ Old logs, downloads, leftovers"
blob Library/Logs/SyncHelper/sync.log 10
age 60 Library/Logs
blob "Downloads/Quarterly Report.zip" 12
mkdir -p "Downloads/Quarterly Report" && echo x > "Downloads/Quarterly Report/report.pdf"
blob "Downloads/dataset (1).csv" 8
blob "Downloads/dataset.csv" 8
age 120 Downloads
blob "Library/Application Support/com.example.FormerEditor/index.db" 25
mkdir -p Library/{Containers,"Group Containers","Saved Application State",HTTPStorages,WebKit,Preferences}
echo '<plist/>' > Library/Preferences/com.example.FormerEditor.plist
age 150 "Library/Application Support" Library/Preferences

echo "✓ Demo home ready: $DEMO ($(du -sh . | cut -f1))"
