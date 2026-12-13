Swipe Clean

A minimal, swipe-based photo and video gallery cleaner built with Flutter and Dart. Review your media one item at a time, keep the ones you want, and queue unwanted items for batch deletion.

Swipe Clean pairs a dynamic dark-glass interface with spring-physics swipe gestures, a 3-card advancing stack, tap-to-zoom fullscreen inspection, album selection, haptic feedback, and persistent review state.

Features

* Swipe to organize — Swipe right to keep an item or left to queue it for deletion with spring snap-back and velocity-aware fly-off physics.
* Button controls — Use the frosted bottom action dock for Trash, Undo, or Keep.
* Fullscreen zoom & video player — Tap any active card to open a pinch-to-zoom / double-tap image preview or interactive video player with audio, scrubber, and quick Keep or Trash actions.
* Photos, videos, and Live Photos — Auto-play muted videos right on the swipe deck (with on-card mute toggle), plus duration and Live Photo badges across albums.
* Undo — Reverse recent swipes within the current album session, automatically staying synchronized with review-sheet changes.
* Album selection — Browse non-empty media albums with live progress and updated post-deletion counts.
* Keep review — Review kept items, move mistakes to the trash queue, return items to the active deck, or reset kept history.
* Trash review — Inspect queued deletions, restore individual items, restore all, or confirm batch deletion.
* Pre-delete confirmation — Review a photo/video breakdown before triggering the iOS system deletion prompt.
* Persistent state — Save kept and queued IDs atomically across restarts and clean up externally deleted IDs.
* Limited access support — Manage iOS Limited Photo Library selections directly from the app and auto-refresh when returning from Settings.
* Tiered thumbnail caching — Separate bounded LRU caches for grid, card, and fullscreen zoom tiers prevent flicker and keep previews crisp.

How It Works

1. Review Media

Items appear in a 3-card dark-glass deck. Drag horizontally or use the bottom dock:

Action	Result
Swipe right / tap green heart	Keep the item
Swipe left / tap red cross	Add the item to the trash queue
Tap the active card	Open pinch-to-zoom fullscreen preview
Tap the undo button	Reverse the last swipe in the current session

Swiping left stages items in the trash queue without deleting them immediately.

2. Review Kept Items

Open the green kept counter pill in the top bar:

* Tap an item: Move it to the trash queue.
* Long-press an item: Return it directly to the top of the active review deck.
* Reset All: Confirm clearing kept history so items reappear in the deck.

Most recently kept items appear first.

3. Review & Delete the Trash Queue

Open the red trash counter pill to inspect queued deletions:

* Tap an item: Restore it to the kept collection.
* Keep All: Restore all queued items to kept.
* Delete Items: Confirm the in-app summary, then confirm the iOS system prompt to move items to Recently Deleted.

Data Persistence

Swipe Clean stores two text files in the iOS sandbox Documents directory:

File	Purpose
kept_ids.txt	Stores IDs of items marked as kept
trash_ids.txt	Stores IDs of items queued for deletion

State is saved atomically after swipes and sheet edits, and when the app enters an inactive or paused lifecycle state. On startup, missing IDs that were deleted outside the app are pruned from both trash and kept state.

Tech Stack

* Flutter — Cross-platform UI framework (Material 3).
* Dart — Programming language (`^3.5.4`).
* photo_manager — Media permissions, album queries, thumbnail generation, and batch deletion (`^3.12.0`).
* video_player — Inline muted deck video previews and fullscreen video playback with scrubber and audio controls (`^2.9.5`).
* Flutter HapticFeedback — Tactile feedback on threshold crossing, swipes, and sheet actions.

Requirements

* Flutter SDK compatible with Dart `^3.5.4` (project metadata targets stable `3.24.5`+).
* Xcode and the iOS SDK for building the iOS application.
* An iOS device or simulator with access to a photo library for testing.

Getting Started

1. Clone the Repository

git clone https://github.com/YOUR_USERNAME/swipe-clean.git
cd swipe-clean

2. Install Dependencies

flutter pub get

3. Configure Photo Library Permissions

Ensure `ios/Runner/Info.plist` includes the photo library usage description:

<key>NSPhotoLibraryUsageDescription</key>
<string>Grant photo library access to review and delete unwanted photos and videos.</string>

4. Run or Build

flutter analyze
flutter run

For an unsigned or signed iOS release build:

flutter build ios --release --no-codesign
flutter build ios --release

Current Limitations

* Deletion is deferred until explicitly confirmed in the trash review sheet and iOS system dialog.
* Swipe undo history is maintained per session in memory and resets on app restart or album switch.
* Automated widget/unit tests are not yet included; `ios/RunnerTests/RunnerTests.swift` is a template stub.

License

No license has been specified yet.
