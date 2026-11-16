import 'package:dba2/components/ai/ai_prefs.dart';
import 'package:dba2/core.dart';
import 'package:dba2/ui/navigation/bar_gesture_settings.dart';
import 'package:dba2/ui/settings/settings_kit.dart';

/// Drop-in section for the settings page: one dropdown per bar gesture.
class BarGestureSettingsSection extends StatelessWidget {
  const BarGestureSettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<BarGestureSettings>();
    // visible = device can run the AI AND the user has it switched on.
    final aiOn = context.watch<AiPrefs>().visible;

    // Hide AI-only actions (BibleChat) unless the chat is usable.
    final choices = BarAction.values.where((a) => aiOn || !a.needsAi).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final side in BarSide.values)
          SettingsSection(
            title: side == BarSide.top
                ? 'Top bar gestures'
                : 'Bottom bar gestures',
            children: [
              for (final g in BarGesture.values)
                SettingsDropdownTile<BarAction>(
                  title: g.label(side),
                  // Never pass a value that isn't in `items`, or Flutter
                  // throws an assertion error (e.g. a saved BibleChat gesture
                  // imported from another device).
                  value: choices.contains(settings.actionFor(side, g))
                      ? settings.actionFor(side, g)
                      : BarAction.none,
                  items: choices,
                  labelOf: (a) => a.label,
                  onChanged: (a) => settings.setAction(side, g, a),
                ),
            ],
          ),
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: SettingsSection(
            children: [
              SettingsButtonTile(
                color: Colors.black12,
                icon: Icons.clear_all,
                title: 'Clear gestures',
                subtitle: 'Set every gesture to Nothing',
                buttonLabel: 'Clear',
                onPressed: settings.clearAll,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
