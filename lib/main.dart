import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'screens/swipe_cleaner_screen.dart';
import 'theme/app_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.light);
  runApp(const GalleryCleanerApp());
}

/// Root application widget configuring the dark obsidian glass theme.
class GalleryCleanerApp extends StatelessWidget {
  const GalleryCleanerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Swipe Clean',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.buildDarkTheme(),
      home: const SwipeCleanerScreen(),
    );
  }
}
