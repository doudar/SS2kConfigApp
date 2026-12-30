# Intervals.icu Integration

This document describes the Intervals.icu integration added to the SmartSpin2k configuration app.

## Features

### 1. OAuth Authentication
- Secure OAuth 2.0 flow for connecting to Intervals.icu
- Protected credentials and connection status for each rider
- Reauthorization through the browser when access ends

### 2. Today's Workout Loading
- Fetch today's planned workout from Intervals.icu
- Automatic conversion from Intervals.icu format to ZWO format
- Support for structured workouts with intervals, ramps, and steady states

### 3. Workout Upload
- Upload completed workouts to Intervals.icu as FIT files
- Integration with existing workout export dialog
- Automatic workout metadata (name, description)

### 4. UI Integration
- Connected Accounts dialog for authentication management
- Workout menu option to load today's workout
- Status indicators for connection state

## Setup

### 1. API Credentials
To use Intervals.icu integration, you need to obtain API credentials:

1. Go to [Intervals.icu API Settings](https://intervals.icu/settings/developer)
2. Create a new OAuth application
3. Set the redirect URI to: `smartspin2k://intervals_redirect`
4. Note down your Client ID and Client Secret

### 2. Environment Configuration
Add your credentials to the environment configuration:

**For local development:**
1. Copy `lib/config/env.template.dart` to `lib/config/env.local.dart`
2. Replace the placeholder values:
```dart
static const String intervalsClientId = 'your_actual_client_id';
static const String intervalsClientSecret = 'your_actual_client_secret';
```

**For CI/CD builds:**
Set environment variables:
- `INTERVALS_CLIENT_ID`
- `INTERVALS_CLIENT_SECRET`

## Usage

### Connecting to Intervals.icu
1. In the workout screen, tap the menu (⋮) button
2. Select "Connected apps"
3. Tap "Connect with Intervals.icu"
4. Complete the OAuth flow in your browser
5. Return to the app when prompted

### Disconnecting from Intervals.icu
Disconnecting removes the current rider's tokens and the data the app copied from Intervals.icu, including activity history, wellness, power profile, planned calendar, workout library and previews. Rides recorded in the app and workouts the rider added to their own library stay on the device. Other riders keep their own connections and data.

If Intervals.icu rejects the authorization, the app performs the same local cleanup and asks that rider to reconnect. Open **Connected apps** to authorize again. A previously saved ride can be uploaded from **Past rides**.

### Loading Today's Workout
1. Ensure you're connected to Intervals.icu
2. In the workout screen, tap the menu (⋮) button
3. Select "Today's Workout (Intervals.icu)"
4. The workout will be loaded automatically if available

### Uploading Completed Workouts
1. Complete a workout session
2. When the workout ends, tap "Export"
3. Select "UPLOAD TO INTERVALS.ICU"
4. The workout will be uploaded as a FIT file

## API Endpoints Used

- **Authentication:** `https://intervals.icu/oauth/authorize` and `https://intervals.icu/api/oauth/token`
- **Today's Events:** `GET /api/v1/athlete/{id}/events/{date}`
- **Upload Activity:** `POST /api/v1/athlete/{id}/activities`
- **Workout Library:** `GET /api/v1/athlete/{id}/folders`

## Supported Workout Formats

The integration supports:
- Structured workouts from Intervals.icu
- ZWO format files
- Automatic conversion between formats
- Workout metadata (name, description, duration, TSS, IF)

## Credentials and revocation

- Each rider has one OAuth record in `flutter_secure_storage`. Startup migrates every household member, including inactive riders. Reads also retry migration. The app verifies the protected record before removing legacy fields from preferences. While storage is unavailable, the app skips remote operations and leaves local rides accessible.
- Preferences hold a rider-specific connection state. Pending credential deletions are retried at startup. A fresh installation cannot adopt a previous primary rider's keychain record without its link state.
- The app checks authorization during normal API calls. Opening **Connected apps** also makes a single current-day request when the grant permits a calendar, activity or wellness read. There is no background polling.
- HTTP 401 or an explicit `invalid_token` error invalidates only the grant that sent that request. A late rejection cannot remove a replacement token. A scope-only 403, rate limit, service outage or lost network connection does not invalidate an otherwise usable grant.

See the [Intervals.icu API terms](https://www.intervals.icu/api-terms/) and [OAuth guide](https://forum.intervals.icu/t/intervals-icu-oauth-support/2759).

## Two-rider device check

1. Connect two rider profiles to separate Intervals.icu test accounts in the previous build. Save a ride for each rider and open each workout library.
2. Upgrade in place. Verify that both profiles can still sync. Check that the old Intervals.icu preference keys are gone without logging any credentials.
3. Revoke the first account's authorization in Intervals.icu. Open **Connected apps** for that rider or refresh their calendar. Verify the reconnect action appears and the recorded ride remains available in **Past rides**.
4. Switch to the second rider and verify their connection, calendar, library and saved ride still work. Restart the app and verify only the first rider needs to reconnect.
5. Reconnect the first rider and retry the saved ride from **Past rides**. Confirm that a manual disconnect removes the connection without prompting for reauthorization.
