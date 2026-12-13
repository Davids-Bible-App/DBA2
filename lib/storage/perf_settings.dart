import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Remembers whether the user wants lighter visual effects.
class PerfSettings extends ChangeNotifier {
  PerfSettings(this._prefs)
    : _lite = _prefs.getBool(_key) ?? false; // off by default

  static const _key = 'perf.liteEffects';
  final SharedPreferences _prefs;
  bool _lite;

  bool get lite => _lite;

  void setLite(bool value) {
    _lite = value;
    _prefs.setBool(_key, value);
    notifyListeners();
  }
}

extension PerfContext on BuildContext {
  /// True when the optimiser is on. Use inside build().
  bool get lite => select<PerfSettings, bool>((s) => s.lite);

  /// The normal blur, or 0 when the optimiser is on.
  double blur(double normal) => lite ? 0 : normal;
}
