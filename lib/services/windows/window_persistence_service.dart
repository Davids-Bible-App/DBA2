// lib/services/windows/window_persistence_service.dart
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

class WindowPersistenceService with WindowListener {
  static final WindowPersistenceService _instance =
      WindowPersistenceService._internal();
  factory WindowPersistenceService() => _instance;
  WindowPersistenceService._internal();

  SharedPreferences? _prefs;
  Timer? _saveTimer;

  /// Initialize and restore window geometry and state
  static Future<void> initialize({
    required Size defaultSize,
    bool defaultCenter = true,
  }) async {
    WidgetsFlutterBinding.ensureInitialized();
    await windowManager.ensureInitialized();

    final prefs = await SharedPreferences.getInstance();
    _instance._prefs = prefs;

    final double? width = prefs.getDouble('window_width');
    final double? height = prefs.getDouble('window_height');
    final double? x = prefs.getDouble('window_x');
    final double? y = prefs.getDouble('window_y');
    final bool isMaximized = prefs.getBool('window_is_maximized') ?? false;

    // Fetch version info from the single source of truth (pubspec.yaml)
    PackageInfo packageInfo = await PackageInfo.fromPlatform();
    String version = packageInfo.version;
    String buildNumber = packageInfo.buildNumber;

    WindowOptions windowOptions = WindowOptions(
      size: Size(width ?? defaultSize.width, height ?? defaultSize.height),
      center: (x == null || y == null) && defaultCenter,
      backgroundColor: Colors.transparent,
      skipTaskbar: false,
      titleBarStyle: TitleBarStyle.normal,
      title: 'David\'s Bible App v$version ($buildNumber)',
    );

    windowManager.waitUntilReadyToShow(windowOptions, () async {
      if (x != null && y != null) {
        await windowManager.setPosition(Offset(x, y));
      }

      // Restore maximized state if it was saved as maximized
      if (isMaximized) {
        await windowManager.maximize();
      }

      await windowManager.show();
      await windowManager.focus();
    });

    // Start listening to window changes to save state
    windowManager.addListener(_instance);
  }

  // --- Saving -------------------------------------------------------------

  /// Resize/move fire many times per second while dragging, so wait until
  /// the window has stopped changing before touching the disk.
  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), _saveGeometry);
  }

  Future<void> _saveGeometry() async {
    // Maximized/minimized windows report geometry that must not be saved
    // (a minimized Windows window sits at about -32000, -32000).
    if (await windowManager.isMaximized()) return;
    if (await windowManager.isMinimized()) return;

    final prefs = _prefs ?? await SharedPreferences.getInstance();
    final size = await windowManager.getSize();
    final position = await windowManager.getPosition();
    await prefs.setDouble('window_width', size.width);
    await prefs.setDouble('window_height', size.height);
    await prefs.setDouble('window_x', position.dx);
    await prefs.setDouble('window_y', position.dy);
  }

  // --- WindowListener Callbacks ---

  @override
  void onWindowResize() => _scheduleSave();

  @override
  void onWindowMove() => _scheduleSave();

  @override
  void onWindowMaximize() async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    await prefs.setBool('window_is_maximized', true);
  }

  @override
  void onWindowUnmaximize() async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    await prefs.setBool('window_is_maximized', false);
    _scheduleSave(); // capture the restored size and position
  }
}
