# Musaic

Where Music Becomes Mosaic.

Flutter app for Android, iOS, macOS, Windows, Linux, and Web with the application ID `com.deskbtm.musaic`.

```sh
mise install
mise exec -- flutter pub get
mise exec -- dart run build_runner build
mise exec -- flutter run
```

## iOS App Clip

After the Flutter setup above, run `mise exec -- flutter build ios --config-only --no-codesign`.
Open `ios/Runner.xcworkspace`, select **MusaicClip**, choose an iOS 17 or newer
device or simulator, and press Run. The Clip uses the bundled demo catalog,
portrait Canvas, landscape Cover Flow and their first-use gesture previews.

For a device build, select the same signing team for **Runner** and **MusaicClip**.
The Clip ID is `com.deskbtm.musaic.Clip`, associated with `com.deskbtm.musaic`.
Archive **Runner** to embed the Clip. Its target builds a separate Flutter
asset bundle and registers only its own SwiftPM plugins. The size budget assumes
an iOS 17+ digital invocation.

## Application configuration

Use Envied for application environment settings. Declare fields in
[`lib/config/env.dart`](lib/config/env.dart). For local or release overrides,
copy the annotated [`.env.example`](.env.example) to `.env.local` in the project
root and uncomment the settings you need. Envied loads `.env` first and applies
the values in `.env.local` on top. Keep `.env.local` out of version control.

After changing `.env.local`, including when switching release variants, clear
the generator cache and regenerate before running or building the app.

```sh
mise exec -- dart run build_runner clean
mise exec -- dart run build_runner build
```

Settings → Support shares `https://musaic.deskbtm.com` and opens the store
listing for reviews. For iOS and macOS release builds, set `MUSAIC_APP_STORE_ID`
to the numeric app ID from App Store Connect.

Settings → Troubleshooting exports a local diagnostic report and can attach it
to a feedback email. Set `MUSAIC_FEEDBACK_EMAIL` to the address you want to
prefill in the native mail composer.

## Performance tests

Connect a phone and run `./scripts/perf.py` to benchmark canvas gestures, Cover Flow, Audius source switching, layout transitions, and the settings sheet. Results are written to `build/performance/all.json`. See the [performance test guide](test/performance/README.md) for individual suites and live Audius runs.

## Third-party music sources

Musaic builds its music source SDK, signed `.musaic` format and runtime on Extension Runtime. To build the equivalent for another product, follow the worked example from SDK design through a signed plugin running in two hosts. [Build a product-specific plugin system](packages/extrt/docs/custom-runtime.md) · [Extension Runtime reference](packages/extrt/README.md)

On Android, iOS, and macOS, open Settings → Laboratory and turn on Music source extensions. Install a signed `.musaic` file and tap its name to grant network access, connect an account, and browse its catalog. The [catalog and account guide](musaic_extension/docs/catalog-and-accounts.md) covers installation, authoring, the public Deezer example, and a self-hosted private music library.

Each source controls its local data and can publish tracks, albums, and playlists to its source playlist. The portrait canvas and landscape Cover Flow both display the selected source’s playlist. [Extension development guide](musaic_extension/docs/extension-development.md) · [Source playlist API and example](musaic_extension/docs/extension-development.md#音乐源播放列表)

## Audius music source

Choose Audius in Settings → Music source to browse trending public albums.
Set `AUDIUS_API_KEY` in `.env.local` to use your own Audius developer app.
Envied generates the configuration used by both account login and the public catalog.
The public catalog can also load without a key.

The Audius tab appears in Settings while Audius is selected. Its optional account
connection runs on Android, iOS, and macOS. In Audius Developer Apps, register
`com.deskbtm.musaic.audius://oauth/callback` for the developer app whose public
API key is configured for the build.
My Audius displays favorite tracks, favorite albums, and
public playlists. Choose the favorite-albums canvas explicitly to replace the
trending catalog. The first favorite or unfavorite prompts for write access.
Audius stays connected across music-source changes and app restarts. Disconnect
from the Audius tab to remove the stored session.

## Indiebase client

The Dart SDK is pinned to a source revision. Dependency resolution requires
read access to the Indiebase Git repository. The app defaults to the Musaic
Sandbox storefront and its `pro.yearly` plan in Debug and Release. To use a
different Project, set `MUSAIC_INDIEBASE_BASE_URL` to the Project Runtime URL
and `MUSAIC_INDIEBASE_API_KEY` to its client API key in `.env.local`. Keep admin
credentials server-side.

In the Indiebase Project, enable email authentication and configure email
delivery if verification is required. Map the Apple subscription and Paddle
sales plan to the same entitlement. The app uses `pro` by default. Use the same
Project and sign in with the same Musaic account on every device.

Set these values in `.env.local` when you need a different plan or distribution.

| Build | Payment | Build settings |
| --- | --- | --- |
| iOS | Apple StoreKit | `MUSAIC_PRO_APPLE_PRODUCT_ID=<annual-product-id>` |
| Mac App Store | Apple StoreKit | `MUSAIC_MACOS_DISTRIBUTION=app-store` and `MUSAIC_PRO_APPLE_PRODUCT_ID=<annual-product-id>` |
| macOS website download | Paddle in the default browser | `MUSAIC_MACOS_DISTRIBUTION=website` and `MUSAIC_PRO_PADDLE_OFFER_KEY=<annual-offer-key>` |
| Windows and supported Android builds | Paddle in the default browser | `MUSAIC_PRO_PADDLE_OFFER_KEY=<annual-offer-key>` |

For Mac App Store releases, add macOS to the existing iOS app record in App Store
Connect and use the shared annual product ID. StoreKit provides the localized
price and recovers unfinished purchases for the signed-in account. A Mac build
without a distribution value can only read account membership. Use the app's
provisioning profile so its private Keychain can persist sign-in. Sign and
notarize the website build with Developer ID.

On iOS, Pro queries StoreKit first and falls back to Indiebase for the same
App Store storefront. On Android, a Google Play install uses Play Billing
first when `MUSAIC_PRO_GOOGLE_PRODUCT_ID` and `MUSAIC_PRO_GOOGLE_BASE_PLAN_ID`
are configured. Indiebase can supply the same Play base plan price as a
fallback. Other Android installs load the Paddle storefront through
Indiebase. The Google Play price is labeled separately from Paddle checkout.

For Paddle, link the sales plan to the configured entitlement. The default
payment link must open a page that loads Paddle.js. After payment, return to
Musaic to refresh membership. Indiebase grants access when it verifies payment.

The Pro page reads membership status and expiration from the Project Runtime.
It links to subscription management and accepts redemption codes in builds
configured for Paddle. Set `MUSAIC_PRO_ENTITLEMENT_KEY` if the Project uses a
different key. Use a Sandbox Project to test purchases and refunds.

## Android variants

Debug and Release can be installed side by side, following Loive's build-type setup:

| Build | Launcher name | Application ID | Signing |
| --- | --- | --- | --- |
| Debug | Musaic Debug | `com.deskbtm.musaic.debug` | Android debug key |
| Release | Musaic | `com.deskbtm.musaic` | Existing project keystore via `android/key.properties` |

Use `mise exec -- flutter run` for Debug, or `mise exec -- flutter build apk --release`
for the signed release APK. Icon aliases use `${applicationId}` and labels use
`@string/app_name`, so switching either app's icon does not affect the other.
Their app data is separate. The keystore and `android/key.properties` remain local
and Git-ignored; retain backups of both for future release updates.

An older Debug install used the release application ID. If installing Release
over it reports a signing mismatch, preserve any needed data before uninstalling
that old build; the new `.debug` app does not migrate its data automatically.

## macOS

```sh
mise exec -- flutter run -d macos
mise exec -- flutter build macos --release
```

The release app is `build/macos/Build/Products/Release/Musaic.app`. macOS opens the album canvas, including in wide windows. Playback controls
currently simulate playback. macOS keeps album tick sounds but does not use the
mobile haptics plugin or device-tilt sensors.

Choose **Set as Wallpaper** from the Musaic tray menu to move the current
album view behind Finder’s desktop icons on the same display. The view keeps
rendering while Finder receives desktop clicks. Choose **Restore Window** from
the tray menu to exit wallpaper mode.

## Windows

Install Flutter as pinned in `mise.toml` and Visual Studio with **Desktop development with C++**. Keep the `apple_music_kit` checkout beside `musaic` to resolve the existing path dependency.

```powershell
flutter pub get
flutter run -d windows
flutter build windows --release
```

Run `musaic.exe` from `build/windows/x64/runner/Release/` together with its bundled DLLs and `data/` directory. Windows uses the sample catalogs and simulated playback.

Right-click the Musaic notification-area icon and choose **Set as Wallpaper**. The album view covers the current display behind the desktop icons. Choose **Restore Window** from the tray menu to return to the app. Explorer and display changes can end wallpaper mode.

## Linux

### Install the Debian package

Open the downloaded `.deb` in the software installer on a compatible Debian or Ubuntu desktop. To install the Ubuntu 24.04 amd64 build from a terminal, run the following command in the download directory.

```sh
sudo apt install ./musaic_1.0.0+1_amd64.deb
```

APT installs the GStreamer runtime and playback plugins, OpenAL Soft, and the GStreamer libav AAC decoder alongside Musaic. Launch **Musaic** from the applications menu or run `musaic`.

### Build from source

Use the Flutter version pinned in `mise.toml` and the application configuration described above. The following commands install the build tools and produce a release package on Ubuntu 24.04.

```sh
sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev libstdc++-13-dev \
  liblzma-dev libxi-dev libsecret-1-dev libwebkit2gtk-4.1-dev \
  libgstreamer-plugins-base1.0-dev libopenal-dev dpkg-dev
mise install
mise exec -- flutter pub get
mise exec -- dart run build_runner build
mise exec -- scripts/build_linux_deb.sh
```

The script builds the complete release bundle and writes `build/linux/deb/musaic_<version>_<architecture>.deb`. Build on the target distribution and CPU architecture (amd64 or arm64) so the generated system library dependencies match the release target. For development, use `mise exec -- flutter run -d linux`.

Linux uses the localized tray menu for **Set as Wallpaper**, **Restore Window**,
and **Quit Musaic**. Wallpaper mode is enabled only on supported X11 window
managers; Wayland keeps the normal window and tray features, with wallpaper
disabled. Closing the window keeps the app in the background only when a usable
StatusNotifier tray host is available. If that host disappears, Musaic restores
its window automatically. GNOME needs an AppIndicator/StatusNotifier extension.

## Web

```sh
mise exec -- flutter run -d chrome --wasm
python3 scripts/build_pwa.py
```

The release build enables Skwasm for Chromium 137+, Safari 26.2+, and Firefox
147+. Browsers that lack the required Wasm features use JavaScript with CanvasKit.

Deploy `build/web/` to a static web host. For a subdirectory, build with
`python3 scripts/build_pwa.py --base-href /your-path/`. Web supports the bundled Demo audio and
the public Audius catalog. The selected source and session are saved in the browser.
After a reload, press **Play** to continue at the saved position. System music, local
directories, Apple Music, and Audius account sign-in are unavailable on Web.
Desktop browsers start on the canvas. Enable **Show layout switch button** under
**Settings → Appearance & display** to switch between the canvas and Cover Flow,
including in portrait. In the iOS and Android apps, landscape opens Cover Flow.
Press and hold the layout button to rotate to landscape. Tap the rotate button
to return to the portrait canvas.

PWA builds bundle the rendering engine locally and generate a versioned offline
cache. A [custom Flutter bootstrap](https://docs.flutter.dev/platform-integration/web/initialization)
leaves service-worker registration exclusively to Musaic, avoiding Flutter's legacy
worker replacing the offline cache on later visits. Serve over HTTPS (localhost also works), then use the browser toolbar or menu install action. The app does not add an
Install button or intercept the browser's installation prompt. Safari/iOS uses
Add to Home Screen instead. The first complete cache download requires a connection;
subsequent launches can use the bundled sample catalog offline. New versions take
over after all existing app tabs/windows close, avoiding mixed build assets.
Serve `index.html`, `pwa.js`, and `service-worker.js` with revalidation/no-cache;
deploy the complete output together. Every downloaded asset is checked against its
build SHA-256 integrity; an incomplete/mixed deployment rolls back the new cache.
Upgrades reuse unchanged cached assets instead of downloading the whole bundle.
The worker does not claim already-loading pages; the first fully cached visit makes
subsequent navigations available offline. Cache storage may be evicted by the browser.
The worker caches only this build's files, never external music, API responses or
user files. `flutter run -d chrome --wasm` remains a development build without offline setup.

In Cover Flow, horizontal two-finger trackpad scrolling moves the albums; browser
inertia is used directly without adding another fling. macOS native trackpad pans
reuse the existing drag physics. Left/right arrow keys select the previous/next album
while Cover Flow has focus; modified browser shortcuts and dialogs keep their keys.
Web browsers that support fullscreen expose Enter/Exit fullscreen in the existing
bottom menu. Browser fullscreen changes update the label, and unavailable APIs
hide the entry. Native Android/iOS do not include this control.
Click Cover Flow to restore focus after using another control. macOS retains its
canvas default; switch to Cover Flow using the existing layout button.

On iOS and Android, long-press the Cover Flow title to toggle a rear-camera
background. Tap empty space while the camera is active to save a photo containing
the camera view, title, album covers and reflections to Photos/Gallery. Album taps
and swipes keep their existing behavior. Saving combines a camera photo with the
current Flutter overlay at screen resolution; it does not capture system UI.
Camera access is requested on first use and photo-library access when saving.
The camera closes when leaving Cover Flow or putting the app in the background.

### Cloudflare deployment

The assets-only Worker is configured in `cloudflare.config.ts` for
`https://musaic.deskbtm.com` (deployed 2026-11-16). Authenticate with the Cloudflare account that owns
`deskbtm.com`, then deploy:

```sh
npx --yes cf@1.0.0-beta.32 auth login
python3 scripts/build_pwa.py
npx --yes cf@1.0.0-beta.32 deploy build/web --dry-run
npx --yes cf@1.0.0-beta.32 deploy build/web
```

`web/_headers` requires browser cache revalidation. HTML normalization is disabled
so `/index.html` remains a direct response for the offline integrity check.
Deployment configuration files are excluded from the PWA manifest; source maps,
debug symbols and Flutter's legacy worker are excluded from uploads. No backend
or business database is deployed. Account authorization and an active Cloudflare
zone are required to bind the custom domain.

Live verification on 2026-11-16 passed HTTPS, direct `/index.html` responses,
revalidation headers, Chrome installability and the install button, keyboard and
horizontal scroll, and Chrome offline reload. First-time cache population over the
validation network exceeded 90 seconds; the full offline bundle is about 39.5 MiB.
An actual OS installation and mobile hardware were not tested.

### PWA and input validation

```sh
node --test test/web/pwa_install_test.mjs test/web/pwa_worker_test.mjs
python3 -m unittest discover -s test/web -p 'test_*.py'
# Set CHROME_EXECUTABLE to your Chrome executable first:
node test/web/pwa_browser_smoke.mjs
```

The browser check opens a temporary Chrome window against `build/web`,
checks menu fullscreen entry/exit and external state changes, checks installability and the absence of a custom
install button, sends keyboard/horizontal scroll events, rejects a mixed deployment,
verifies an upgrade downloads only its changed asset and preserves the old tab,
then disables the origin and reloads from the offline cache. It does not install an app on your machine.
Bundled audio Range requests are served from the cache. Downloads have four workers;
source maps and debug symbols are excluded (current offline bundle: about 39.5 MiB).

2026-11-16: 176 Flutter tests, ten PWA unit tests, Web/macOS/Android/iOS simulator
builds and Web hot restart passed. Real headless Chrome also passed installability,
install-button, keyboard/scroll, mixed-deployment rejection, old-tab isolation,
upgrade activation and offline-reload checks. With one asset changed, the upgrade
requested only that asset (85 of 86 assets reused, excluding the worker update check).
Native Android/iOS input
is explicitly excluded and covered by touch regression tests. Physical trackpad,
phone hardware and an installed standalone OS window were not verified.

## Code structure

```text
lib/
  main.dart                    # Entry point
  app/                         # App assembly, lifecycle, shared sheet host
  pages/home/
    home_page.dart             # Home orchestration and state ownership
    home_sheet.dart            # Bottom handle and icon picker
    glass_icon_button.dart     # Button shared within the home page
    canvas/                    # Album grid, selection, sensor tilt, snapshots
    coverflow/                # CoverFlow rendering and scroll physics
    playback/                  # Mock playback state and playback button
    layout/                    # Canvas/CoverFlow transitions and switch overlay
  services/                    # Album cache, haptics, tick audio, logging
  ui/                          # Reusable UI and design tokens
    bottom_sheet/              # Sheet engine, controller, presentation widgets
    dialogs/
    theme/
    thinking_orbs/
    widgets/
  l10n/                        # Translations and generated localization code
test/                          # Mirrors the owning source directories
```

Home owns the playback state and passes it to both the canvas and CoverFlow.
Page-specific UI stays with its page; reusable UI has no dependency on pages.
Services do not import pages, UI, or app assembly. iOS and Android share the Dart
implementation; platform integrations stay in the platform projects or services.
App startup and localization tests live in `test/app/`; home interactions live in
`test/pages/home/`, and haptics/cache tests live in `test/services/`.

## App icons

`ios/Runner/musaic.icon` is the primary Icon Composer resource, included in the
Runner resource phase and selected by `ASSETCATALOG_COMPILER_APPICON_NAME` for
Debug, Profile, and Release. Preserve its layers and appearance settings.

Icon switching uses `dynamic_app_icon_flutter_plus`, matching Loive.
`AppIconService.read()` returns `supported` and the current `AppIconChoice`, matching
Loive. `change(AppIconChoice.classic)` restores the primary icon.
Like Loive, reads first discover native icon names with `getAvailableIcons()` and
check every non-primary `AppIconChoice` against that configuration. The snapshot
contains only `supported` and `current`.
The bottom sheet offers the default icon, album collage (`MusaicMosaic`), and vinyl artwork (`MusaicVinyl`).
Both Apple projects include `MusaicMosaic.icon`, preserving the primary Icon Composer
settings. Android supplies a matching adaptive/legacy icon and disabled launcher alias.
To add an iOS alternative, add its `.icon` file to Runner's resources and list its
base name in `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES` for all three build
configurations, and add its native name to `AppIconChoice`. Xcode generates the
alternate icon metadata consumed by the plugin.

Android retains the supplied adaptive/legacy launcher resources. The default and
mosaic icons use `.MainActivity.default` and `.MainActivity.MusaicMosaic` aliases;
the plugin only toggles aliases, leaving the real activity enabled. Flutter reads
the real activity's MAIN/LAUNCHER filter and launches it explicitly. That filter
requires the `musaic-tooling` URI scheme, so ordinary launcher queries (without
data) only match the icon aliases. This keeps Flutter launches independent of the
currently selected icon, without adding a second desktop icon. Existing installs affected by the old layout
need MainActivity re-enabled once with `adb shell pm enable
com.deskbtm.musaic/.MainActivity`; app data does not need to be cleared.

macOS uses `macos/Runner/musaic.icon` as its primary app icon. Since the mobile
plugin has no macOS implementation, `AppIconPlugin.swift` implements its channel
contract for Finder and Dock icons. It discovers alternate image asset names from a
`MusaicAlternateIcons` dictionary in the macOS Info.plist (icon name → bundled
image asset name). Add the corresponding `AppIconChoice` when supplying an
alternative. Selection is saved in UserDefaults. Startup restoration and explicit
changes share the same Finder/Dock update path; a removed alternate resets both
to the primary icon. Pending or failed startup synchronization is returned as an
error when reading the current icon, rather than reporting an unsynchronized
selection. Restoring the default clears the saved choice. A change first sets the application bundle's Finder custom
icon through NSWorkspace, then updates the Dock and saved selection. Restoring
the default removes the Finder custom icon as well. If direct writing fails,
a system file panel requests access to this exact running application; cancellation
or a failed write is returned as an error without committing the new selection.
The sandbox remains enabled with user-selected read/write access. Finder custom
icons persist independently of the running app; replacing the app during an update
may remove them. `MusaicMosaicPreview` supplies the collage for Finder and Dock.

2026-11-16 update: removed the custom Install overlay; browser installation remains available.
Added fullscreen to the existing Web menu. Analyze, 177 Flutter tests, Web release
build and Web hot restart passed. Native platforms do not display the entry.
