# MacWod

Clear-glass copies of the macOS Calendar, Battery and Weather desktop widgets, so your widgets can look "clear" while your app icons stay on the Default style.

macOS uses one style for every widget, and third-party widgets can't opt out of it. So MacWod doesn't use WidgetKit. It draws its own panels just above the wallpaper, with clear Liquid Glass (`NSGlassEffectView`). On macOS 27 Apple's own clear style is blurred, so there it picks a see-through variant instead (see `Glass.checkClear`).

## Install
1. Download `MacWod.zip` from the **Releases** page (tag `latest`) and unzip it.
2. Move `MacWod.app` to **Applications**.
3. Open it the first time with right-click → **Open**. The app is ad-hoc signed, not notarized. If macOS still blocks it, go to System Settings → Privacy & Security → **Open Anyway**, or run `xattr -cr /Applications/MacWod.app`.
4. Allow location access for local weather, or set a city from the menu.

## Use
A grid icon in the menu bar controls everything:
- **Edit Mode** (⌘E): drag widgets in from the gallery sidebar, move and resize them (they snap to Apple's widget grid unless Free Edit is on), remove them with −, change their look with ….
- Show or hide each widget, **Slightly Darker Glass**, **Weather Location** (current location or a city), **Refresh Weather**, **Open at Login**.

You'll probably want to remove the matching Apple widgets from your desktop, and turn off "Dim widgets on desktop" if you turned it on.

Weather data: [Open-Meteo](https://open-meteo.com) (free, no key). Battery: IOKit.

## Build
GitHub Actions builds on every push to `main` (`.github/workflows/build.yml`). To build locally on a Mac with Xcode 26: `./build.sh`, which writes `build/MacWod.zip`.

## MacMod's plug-in

MacWod is also one of the tools in [MacMod's](https://github.com/Tcord360/MacMods), as **Desktop Widgets**.
Every push to `main` builds the plug-in (`macmod/build_module.sh`) and publishes it to the `macmod`
release; MacMod's update button installs it from there, without updating MacMod's itself.
The plug-in and the app share their settings and widget layout.
