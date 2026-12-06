#!/bin/sh
set -eu

xcode_version=$(xcodebuild -version | awk '$1 == "Xcode" {print $2}')
sdk_version=$(xcrun --sdk iphoneos --show-sdk-version)
echo "Building with Xcode $xcode_version and iOS SDK $sdk_version"

for version in "$xcode_version" "$sdk_version"; do
  major=${version%%.*}
  case "$major" in
    ''|*[!0-9]*) echo "error: Unrecognized toolchain version '$version'." >&2; exit 1 ;;
  esac
  if [ "$major" -lt 27 ]; then
    echo "error: Select Xcode 27 or later with the iOS 27 SDK or later in the build environment." >&2
    exit 1
  fi
done
