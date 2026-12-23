# MagicKeyCatcher

Native SwiftUI Disneyland Magic Key reservation availability monitor and quick-booker for iPhone and iPhone Duo.

**Version 2.0.5** rebuilds availability around your signed-in Magic Key party. Watch, Passes, and the poller share one Disney session state, and watch dates stay on the calendar until midnight Pacific Time. The Disney Account / Passes browser stays open until you close it, and pass sync reads visible Create Your Party text, shadow roots, frames, and reservation API responses. A date is **Verified Available** only when every selected pass can book the chosen park. The public blockout calendar is optional preview data and is always labeled **Public Calendar (Unverified)**.

MagicKeyCatcher is unofficial and is not affiliated with The Walt Disney Company.

## Why pass-first availability

Disney’s public Magic Key calendar (`/passes/blockout-dates/api/get-availability/`) can show a date as open even when the signed-in reservation flow later crosses that date out for your party. v1-style public polling therefore produced false positives.

v2 keeps a persistent Disney session in `WKWebView` (`WKWebsiteDataStore.default()`), pointed at:

`https://disneyland.disney.go.com/entry-reservation/add/select-party`

After you sign in once, the app:

1. Detects linked Magic Key passes (`visualId` / SKU) and lets you toggle which passes to check. **Select All** is the default.
2. Queries Disney’s signed-in availability API with those pass identifiers:
   - `POST https://cme-dlr.wdprapps.disney.com/availability/api/v3/availabilities` with `products: [{ sku, quantity }]` and `visualIds`
   - `GET` v2 fallback if v3 is unavailable
3. Intersects calendars across the selected party. Disneyland Park (`DLR_DP`), Disney California Adventure (`DLR_CA`), or Either must be open for **every** selected pass.
4. Fires a local notification only when a watched date flips to **Verified Available**.

If you are signed out or the Disney session expires, the home screen shows **Sign In Required for Verified Pass Availability**. You can still preview the public calendar, but it is badged unverified and never treated as a booking alert.

## Features

- **Watch Today** for same-day drop hunting, plus a multi-date watchlist with park preference
- Configurable polling (30s / 60s / 2m / 5m) with jitter, foreground refresh, and `BGAppRefreshTask`
- Quick Book opens the signed-in reservation page and can auto-select your passes and jump to the target date
- Adaptive two-pane layout on the unfolded iPhone Duo display, full-bleed edge-to-edge chrome, and System / Light / Dark appearance
- Optional self-hosted companion watcher URL in Settings (empty by default)

## Requirements

- iOS 17.0 or later
- Xcode 27.1 / `iphoneos27.1` SDK for native iPhone Duo full-screen layout
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)

## Build from source

```bash
brew install xcodegen
xcodegen generate
open MagicKeyCatcher.xcodeproj
```

Bundle ID: `co.taney.magickeycatcher`

The app uses no third-party Swift packages.

## Sideloading

GitHub Actions builds an unsigned IPA named `MagicKeyCatcher-v<version>-b<build>-unsigned.ipa` and attaches that `.ipa` directly to the release (no zip wrapper).

1. Download the `.ipa` from the latest GitHub Release.
2. Install it with AltStore, Sideloadly, or another IPA installer you already use.
3. Trust the developer certificate on the device if iOS asks.
4. Open **Passes**, sign in to Disney, then confirm the detected Magic Key party.

## First-run checklist

1. Open **Passes** and sign in on the Disneyland reservation page.
2. Tap **Detect Passes** and leave **Select All** on unless you want a subset.
3. Tap **Watch Today** or add dates on **Calendar**.
4. Allow notifications so verified openings can alert you.
5. When a watched date is **Verified Available**, tap **Book** to jump into the signed-in reservation flow.

## Companion watcher

Settings can point at an optional companion watcher you host yourself. Leave the field empty unless you run one. This repository does not include a default server address.

## Tests

Unit tests cover:

- v2 / v3 / public-calendar response parsing
- 4-pass intersection
- public-open vs signed-in sold-out false positives
- watchlist date and park matching
- settings persistence
- Disney browser presentation staying open across navigation, capture, and refresh
- offline sheet-presentation invariants with no live WebKit or network calls
- Create Your Party HTML and party API pass extraction
- signed-in cookie detection that does not depend on finding passes

```bash
xcodebuild -scheme MagicKeyCatcher -destination 'platform=iOS Simulator,name=iPhone 16' test
```

## Privacy

Disney credentials stay in the on-device WebKit cookie store. Pass identifiers are stored locally so the watchlist can be checked later. Do not commit personal pass IDs, cookies, or private watcher URLs.
