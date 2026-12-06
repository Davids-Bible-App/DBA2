import 'dart:io' show Platform;

import 'package:flutter/widgets.dart';

/// True while the user can plausibly SEE the app and should get live updates.
bool appIsVisible(AppLifecycleState? s) {
  if (s == AppLifecycleState.resumed) return true;
  // Desktop: "inactive" only means the window lost focus but is still on
  // screen ("hidden" = minimized). null = lifecycle event not delivered yet.
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    return s == null || s == AppLifecycleState.inactive;
  }
  return false; // phones: inactive is a brief transition,
}
