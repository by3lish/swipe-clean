Swipe Clean

A minimal, swipe-based photo gallery cleaner built with Flutter and Dart. Review your photos one at a time, keep the ones you want, and queue unwanted images for deletion.

Swipe Clean uses a card-based interface with gesture controls, haptic feedback, album selection, and persistent review state to make gallery cleanup more manageable.

Features

* Swipe to organize — Swipe right to keep a photo or left to mark it for deletion.
* Button controls — Use the on-screen buttons instead of gestures.
* Undo — Reverse your most recent swipe.
* Album selection — Browse available non-empty image albums.
* Keep review — Review kept photos, move them to the trash queue, or return them to the review deck.
* Trash review — Inspect queued photos, restore individual images, or keep all queued images.
* Batch deletion — Confirm queued deletions together instead of deleting photos immediately after swiping.
* Persistent state — Remember kept and queued photo IDs across app restarts.
* Haptic feedback — Receive tactile feedback during swipe interactions and other actions.
* Thumbnail caching — Cache image thumbnails to improve the browsing experience.
* Progressive loading — Load images in batches to avoid loading an entire album into memory at once.
* Dark interface — Use a dark Material 3 interface designed around photo cards.

How It Works

1. Review Photos

Photos are presented individually as cards. Drag a card horizontally to choose what to do with it.

Action	Result
Swipe right	Keep the photo
Swipe left	Add the photo to the trash queue
Tap the green heart button	Keep the photo
Tap the red cross button	Add the photo to the trash queue
Tap the undo button	Reverse the last swipe

A photo is classified according to the selected action, but swiping left does not immediately delete it.

2. Review Kept Photos

Open the kept photos panel to review images marked for keeping.

* Tap a photo: Move it to the trash queue.
* Long-press a photo: Return it to the active review deck.
* Reset All: Clear the kept-photo history for the current review state.

The most recently kept photos appear first.

3. Review the Trash Queue

Before deleting anything, open the trash queue to inspect your selections.

* Tap a photo: Remove it from the trash queue and keep it.
* Keep All: Restore all queued photos to the kept collection.
* Delete Photos: Submit the queued photo IDs for deletion through the platform’s photo library API.

On iOS, successfully deleted photos are reported as moved to Recently Deleted. Verify the platform’s permission behavior and deletion semantics for your target OS before relying on this workflow.

Data Persistence

Swipe Clean stores two text files in its application documents directory:

File	Purpose
kept_ids.txt	Stores IDs of photos marked as kept
trash_ids.txt	Stores IDs of photos queued for deletion

The app saves this state after swipe actions and other changes, and when the application enters an inactive or paused lifecycle state.

On startup, it attempts to restore the saved photo IDs. IDs that no longer resolve to accessible photo assets are removed from the trash state.

Important: These files store photo identifiers, not copies of the images. The application depends on the photo library and its permission model to resolve those identifiers.

Tech Stack

* Flutter — Cross-platform UI framework.
* Dart — Programming language.
* photo_manager — Photo library access, asset browsing, thumbnail generation, and deletion.
* Flutter Material 3 — UI components and theming.
* Flutter HapticFeedback — Native haptic feedback.

Requirements

* Flutter SDK compatible with the project’s dependencies.
* Dart SDK compatible with the installed Flutter version.
* Xcode and the iOS SDK for building the iOS application.
* An iOS device or simulator with access to a photo library for testing photo-related functionality.

Android support depends on the relevant platform configuration and permissions. The provided implementation specifically includes iOS-oriented sandbox storage handling, so other platforms should be tested separately.

Getting Started

1. Clone the Repository

git clone https://github.com/YOUR_USERNAME/swipe-clean.git
cd swipe-clean

Replace YOUR_USERNAME and swipe-clean with your actual GitHub username and repository name.

2. Install Dependencies

flutter pub get

3. Configure Photo Library Permissions

The application requests photo library access through photo_manager.

For iOS, ensure that the application’s ios/Runner/Info.plist contains the appropriate photo library usage description:

<key>NSPhotoLibraryUsageDescription</key>
<string>Swipe Clean needs access to your photo library to help you review and organize photos.</string>

Check the installed version of photo_manager for any additional platform-specific configuration requirements.

4. Run the Application

flutter run

For an iOS release build:

flutter build ios --release

Building and installing the iOS application requires the appropriate Apple development tools and signing configuration.

Privacy

Swipe Clean is designed to operate on the device’s accessible photo library.

* Photo review state is stored in the application’s documents directory.
* The persisted text files contain photo identifiers rather than image copies.
* The implementation does not include networking or a remote photo-upload mechanism.
* Photo access and deletion are mediated by the platform and the photo_manager package.

These statements describe the provided implementation; they do not constitute an audit of the complete application or its dependencies.

Current Limitations

* The application currently requests image assets, not videos.
* Deletion is deferred until the user explicitly confirms it in the trash review panel.
* The app relies on platform-provided asset identifiers, which may become unavailable when photos are deleted or access changes.
* Swipe history is maintained in memory and is not restored after restarting the app.
* The implementation does not include automated tests or a dedicated settings screen.
* Platform-specific permission handling and deletion behavior should be tested on physical devices.

Contributing

Contributions, bug reports, and suggestions are welcome.

1. Fork the repository.
2. Create a feature branch.
3. Make your changes.
4. Test the application on your target platform.
5. Open a pull request describing the changes.

License

No license has been specified yet.

Before publishing the repository, add a LICENSE file that states how others may use, modify, and distribute the project.
