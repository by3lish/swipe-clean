<div align="center">
  <img src="ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png" alt="Swipe Clean App Icon" width="128" height="128" />
  <h1>Swipe Clean</h1>
  <p><strong>A dark-glass swipe cleaner for iOS photo and video libraries.</strong></p>
  <p>
    <a href="https://github.com/by3lish/swipe-clean/actions/workflows/ios-build.yml">
      <img src="https://github.com/by3lish/swipe-clean/actions/workflows/ios-build.yml/badge.svg" alt="Build Unsigned iOS IPA" />
    </a>
    <img src="https://img.shields.io/badge/Platform-iOS%2012.0%2B-0A84FF?style=flat" alt="iOS 12.0+" />
    <img src="https://img.shields.io/badge/Flutter-Material%203-02569B?style=flat&logo=flutter&logoColor=white" alt="Flutter" />
    <img src="https://img.shields.io/badge/Dart-%5E3.5.4-0175C2?style=flat&logo=dart&logoColor=white" alt="Dart ^3.5.4" />
  </p>
</div>

Swipe Clean turns camera-roll cleanup into a fast, tactile card-deck workflow. Review photos, Live Photos, and videos one at a time with spring-physics gestures, stage unwanted items safely in a reviewable trash queue, and batch-delete them together through Apple Photos.

---

## Key Features

* **Spring-Physics Swipe Deck** — Drag left to queue for deletion or right to keep, with velocity-aware curved fly-off animations, spring snap-back on release, and an advancing 3-card stack.
* **Dynamic Dark-Glass UI** — Deep obsidian canvas (`#08080C`) with a swipe-reactive radial backdrop, frosted top album/counter pills, single-color media frames, and a floating bottom action dock.
* **Inline & Fullscreen Video Playback** — Videos auto-play muted directly on the active deck card (with a mute toggle and `mixWithOthers` audio behavior), and open into a fullscreen player with audio, play/pause, and timeline scrubbing.
* **Pinch-to-Zoom Media Inspection** — Tap any active card to open a high-resolution (`2048×2048`) viewer supporting pinch-to-zoom, double-tap zoom toggle, hideable frosted chrome, and direct Keep/Trash actions.
* **Photos, Videos & Live Photos** — Displays duration badges for videos and `LIVE` indicators for iOS Live Photos across all non-empty albums.
* **Kept & Trash Review Sheets** — Inspect kept items (move to trash, long-press to return to the deck, or reset history) and review queued deletions before confirming.
* **Safe Batch Deletion** — Shows an in-app photo/video breakdown dialog before presenting the iOS system confirmation prompt to move items to *Recently Deleted*, preserving the queue on cancellation.
* **Atomic Persistence & Smart Recovery** — Saves kept and trash IDs atomically in the iOS sandbox, prunes externally deleted assets on startup, supports iOS Limited Photo Library selection, and auto-refreshes permissions when returning from Settings.
* **Tiered LRU Thumbnail Caching** — Separate bounded caches (`grid`, `card`, `preview`) with in-flight deduplication keep scrolling smooth and prevent low-res thumbnails from degrading deck previews.

---

## Controls & Workflow

### Main Review Deck
| Interaction | Action |
| :--- | :--- |
| **Swipe right** or tap **Heart** | Mark item as kept and advance |
| **Swipe left** or tap **Cross** | Stage item in the trash queue and advance |
| **Tap card** | Open fullscreen pinch-to-zoom preview / video player |
| **Tap speaker icon** (video card) | Toggle audio on the active deck video |
| **Tap Undo** | Reverse the previous swipe in the current album session |

### Kept Items Sheet
* **Tap item** — Move from *Kept* to the *Trash Queue*
* **Long-press item** — Return item directly to the top of the active deck
* **Reset All** — Confirm clearing kept history so items reappear in the deck

### Trash Queue Sheet
* **Tap item** — Restore item to *Kept*
* **Keep All** — Restore every queued item to *Kept*
* **Delete** — Confirm summary dialog, then confirm in the iOS system prompt

---

## Project Architecture

```text
lib/
├── main.dart                           # Entry point & dark theme setup
├── models/
│   └── gallery_models.dart             # SwipeAction, AlbumInfo, DeletionSummary & formatters
├── screens/
│   └── swipe_cleaner_screen.dart       # Gallery lifecycle, permissions, pagination, undo & modals
├── services/
│   ├── asset_video_loader.dart         # AssetEntity.getMediaUrl() / .file VideoPlayer loader
│   ├── gallery_storage.dart            # Atomic sandbox persistence & batched ID validation
│   └── thumbnail_cache.dart            # Tiered LRU thumbnail cache with request deduplication
├── theme/
│   └── app_theme.dart                  # Obsidian glass color palette & panel decorations
└── widgets/
    ├── fullscreen_preview_page.dart    # Zoomable image viewer & fullscreen video player
    ├── glass_widgets.dart              # Frosted pills, media badges & flicker-free grid thumbnails
    ├── review_sheets.dart              # KeptReviewSheet & TrashReviewSheet modals
    └── swipe_deck.dart                 # 3-card spring deck, inline muted video & swipe stamps
```

---

## Privacy & Persistence

Swipe Clean operates entirely on-device with zero networking or cloud upload code:

* **Local-only state**: Writes only asset identifiers (never image/video copies) to `kept_ids.txt` and `trash_ids.txt` inside the app sandbox `Documents` directory using atomic temp-file replacement.
* **Startup cleanup**: Validates saved IDs against `PHPhotoLibrary` in bounded batches and removes identifiers that were deleted outside the app.
* **Permission-respecting**: Handles full access, iOS 14+ Limited Access (`presentLimited`), and denied/Settings recovery cleanly.

---

## Getting Started

### Prerequisites
* **Flutter SDK** compatible with **Dart `^3.5.4`**
* **macOS + Xcode + CocoaPods** for building and running the iOS target
* An iOS simulator or physical device with photo/video library media

### Installation & Local Verification

```bash
git clone https://github.com/by3lish/swipe-clean.git
cd swipe-clean
flutter pub get
flutter analyze
flutter test
flutter run
```

### iOS Configuration & Release Build

Photo library access is declared in [`ios/Runner/Info.plist`](ios/Runner/Info.plist) via `NSPhotoLibraryUsageDescription`.

* **Unsigned release build**:
  ```bash
  flutter build ios --release --no-codesign
  ```
* **Signed device/App Store build**: Configure your Apple Developer Team and signing profile in `ios/Runner.xcworkspace`, then run:
  ```bash
  flutter build ios --release
  ```

---

## CI / CD

Every push to `main`/`master` (and manual workflow dispatches) triggers [`.github/workflows/ios-build.yml`](.github/workflows/ios-build.yml) on `macos-latest`:

1. Sets up stable Flutter and fetches dependencies (`flutter pub get`)
2. Runs static analysis (`flutter analyze --no-fatal-infos`) and unit tests (`flutter test`)
3. Compiles `Runner.app` (`flutter build ios --release --no-codesign`)
4. Packages and uploads `SwipeClean-Unsigned-IPA` (`swipe_clean_unsigned.ipa`) as a 14-day workflow artifact

---

## Dependencies

* [`photo_manager`](https://pub.dev/packages/photo_manager) (`^3.12.0`) — Photo/video library access, album queries, thumbnails, Limited Access picker, and batch deletion
* [`video_player`](https://pub.dev/packages/video_player) (`^2.9.5`) — Native `AVPlayer`-backed inline and fullscreen video playback
* [`cupertino_icons`](https://pub.dev/packages/cupertino_icons) (`^1.0.8`) — iOS icon assets
* [`flutter_lints`](https://pub.dev/packages/flutter_lints) (`^4.0.0`) — Recommended Flutter/Dart lint rules

---

## License

No license file has been specified for this repository yet. Add a `LICENSE` file before distributing or accepting third-party contributions under specific terms.
