#!/bin/sh

# Fail this script if any subcommand fails.
set -e

FLUTTER_VERSION="${FLUTTER_VERSION:-3.44.8}"

# The default execution directory of this script is the ci_scripts directory.
cd "$CI_PRIMARY_REPOSITORY_PATH" # change working directory to the root of your cloned repo.

/bin/sh ios/ci_scripts/check_ios_toolchain.sh

# Materialize the Xcode Cloud secret before Xcode evaluates build settings.
/bin/sh tool/configure_apple_signing.sh

# Export environment variables
export STRAVA_CLIENT_ID=$STRAVA_CLIENT_ID
export STRAVA_CLIENT_SECRET=$STRAVA_CLIENT_SECRET
export INTERVALS_CLIENT_ID=$INTERVALS_CLIENT_ID
export INTERVALS_CLIENT_SECRET=$INTERVALS_CLIENT_SECRET

# Create env.local.dart
mkdir -p lib/config
cat > lib/config/env.local.dart <<EOF
class Environment {
  static const String stravaClientId = '$STRAVA_CLIENT_ID';
  static const String stravaClientSecret = '$STRAVA_CLIENT_SECRET';
  static const String intervalsClientId = '$INTERVALS_CLIENT_ID';
  static const String intervalsClientSecret = '$INTERVALS_CLIENT_SECRET';

  static bool get hasStravaConfig =>
    stravaClientId.isNotEmpty && stravaClientSecret.isNotEmpty;

  static bool get hasIntervalsConfig =>
    intervalsClientId.isNotEmpty && intervalsClientSecret.isNotEmpty;
}
EOF

# Install Flutter using git.
git clone https://github.com/flutter/flutter.git --depth 1 -b "$FLUTTER_VERSION" $HOME/flutter
export PATH="$HOME/flutter/bin:$PATH"

flutter config --enable-swift-package-manager

# Install Flutter artifacts for iOS (--ios), or macOS (--macos) platforms.
flutter precache --ios

# Install Flutter dependencies
flutter pub get

# Bundle small previews of the current screens before the archive build.
flutter test tool/generate_device_previews_test.dart

# Prepare the Xcode configuration, Swift package, and CocoaPods before
# Xcode Cloud resolves packages. A scheme pre-action only runs at build time.
echo "Preparing Flutter iOS build configuration and dependencies"
flutter build ios --config-only --release --no-codesign

# Retain the deployment-floor workaround for the generated package.
echo "Checking generated Flutter SwiftPM deployment target"
/bin/sh ios/ci_scripts/patch_flutter_spm_deployment_target.sh

exit 0
