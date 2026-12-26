import 'package:dba2/components/ai/ai_prefs.dart';
import 'package:dba2/components/audio/controllers/audio_controller.dart';
import 'package:dba2/main/controllers/bible_controller.dart';
import 'package:dba2/core.dart';
import 'package:dba2/ui/controlbox/verse_selection.dart';
import 'package:dba2/ui/widgets/overlay_lock.dart';
import 'package:dba2/storage/shared_state.dart';
import 'package:dba2/ui/navigation/bar_gesture_settings_section.dart';
import 'package:dba2/ui/settings/about_page.dart';
import 'package:dba2/ui/settings/settings_kit.dart';
import 'package:dba2/ui/widgets/toast.dart';
// import 'package:dba2/storage/perf_settings.dart';

// Backup/Restore replaced by Centralised Backup, Info Docs split and downloadable, not packaged.
// import 'package:dba2/storage/profile/profile_settings_section.dart';
// import 'package:dba2/main/gallery/documents/docs_controller.dart';
// import 'package:dba2/main/gallery/common.dart';
// import 'package:dba2/components/markdown_editor/markdown_editor.dart';
// import 'package:dba2/ui/widgets/toast.dart';

import 'package:flutter/foundation.dart';
import 'package:dba2/services/update_dialog.dart';
import 'package:dba2/backup/backup_page.dart';

/// Full-screen settings (pushed as a route).
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.controller});

  final BibleController controller;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.colorScheme.secondary,
      body: SettingsBody(
        controller: controller,
        header: const SliverAppBar.large(title: Text('Settings')),
      ),
    );
  }
}

/// Settings as a *locked* bottom sheet (sidebar gestures disabled while open).
/// This opens the sheet itself: just call it, don't wrap it in another sheet.
Future<void> showSettingsSheet(
  BuildContext context, {
  required BibleController controller,
}) {
  return showLockedBottomSheet<void>(
    context: context,
    overshootExtent: MediaQuery.sizeOf(context).height * 0.12,
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.65,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (context, scrollController) => SettingsBody(
        controller: controller,
        scrollController: scrollController, // lets the sheet drag + scroll
        header: SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              'Settings',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
          ),
        ),
      ),
    ),
  );
}

/// The actual content. No Scaffold, so it works in a page OR a sheet.
/// Add new sections to the list below.
class SettingsBody extends StatelessWidget {
  const SettingsBody({
    super.key,
    required this.controller,
    required this.header,
    this.scrollController,
  });

  final BibleController controller;
  final Widget header; // a sliver
  final ScrollController? scrollController;

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context); // listens
    final audio = context.watch<AudioController>(); // listens
    final app = context.watch<AppSettings>();
    final hl = context.watch<HighlightStore>();
    final ai = context.watch<AiPrefs>();
    // final perf = context.watch<PerfSettings>();

    final sections = <Widget>[
      SettingsSection(
        title: 'Personalization',
        children: [
          SettingsTextTile(
            icon: Icons.person_outline,
            title: 'Your name',
            subtitle: 'Shown in the bottom bar',
            hint: 'e.g. David',
            value: app.userName,
            onChanged: app.setUserName,
          ),
        ],
      ),

      SettingsSection(
        title: 'Appearance',
        children: [
          SettingsSwitchTile(
            icon: Icons.brightness_auto_outlined,
            title: 'Use system theme',
            value: theme.followsSystem,
            onChanged: (useSystem) {
              if (useSystem) {
                theme.setThemeMode(ThemeMode.system);
              } else {
                theme.setThemeMode(
                  theme.isDark(context) ? ThemeMode.dark : ThemeMode.light,
                );
              }
            },
          ),
          SettingsSwitchTile(
            icon: Icons.dark_mode_outlined,
            title: 'Dark mode',
            value: theme.isDark(context),
            onChanged: (dark) =>
                theme.setThemeMode(dark ? ThemeMode.dark : ThemeMode.light),
          ),
          SettingsSwitchTile(
            icon: Icons.texture_rounded,
            title: 'Top NavBar Texture',
            value: app.navTTexture,
            onChanged: app.setNavTTexture,
          ),
          SettingsSwitchTile(
            icon: Icons.texture_rounded,
            title: 'Body Texture',
            value: app.bodyTexture,
            onChanged: app.setBodyTexture,
          ),
          SettingsSwitchTile(
            icon: Icons.texture_rounded,
            title: 'Bottom NavBar Texture',
            value: app.navBTexture,
            onChanged: app.setNavBTexture,
          ),
          // SettingsSwitchTile(
          //   icon: Icons.speed,
          //   title: 'Optimiser',
          //   subtitle: 'Helps remove some stutter, when opening the Navigation Sidebar',
          //   value: perf.lite,
          //   onChanged: perf.setLite,
          // ),
        ],
      ),
      SettingsSection(
        title: 'Reading',
        children: [
          ListenableBuilder(
            listenable: controller,
            builder: (context, _) => SettingsSwitchTile(
              icon: Icons.push_pin_outlined,
              title: 'Sticky chapter title',
              subtitle: 'Alternate Title placement',
              value: context.watch<AppSettings>().stickyHeader,
              onChanged: context.read<AppSettings>().setStickyHeader,
            ),
          ),
          SettingsSwitchTile(
            icon: Icons.text_fields,
            title: 'Select words to color',
            subtitle: 'Drag over words and add color.\nSwitching off hides word colors',
            value: app.textSelect,
            onChanged: app.setTextSelect,
          ),
          SettingsSwitchTile(
            icon: Icons.palette_outlined,
            title: 'Keep color bar open',
            subtitle: 'Stay open after choosing a color, so you can try other colors without re-selecting',
            value: app.keepColorOpen,
            onChanged: app.setKeepColorOpen,
          ),
          SettingsDropdownTile<TextHlStyle>(
            icon: Icons.format_underlined,
            title: 'Word color style',
            subtitle: 'How colored words are drawn',
            value: app.textHlStyle,
            items: TextHlStyle.values,
            labelOf: (s) => switch (s) {
              TextHlStyle.background => 'Background',
              TextHlStyle.underline => 'Underline',
            },
            // TextHlStyle.overline => 'Overline',
            // TextHlStyle.both => 'Underline + overline',
            onChanged: app.setTextHlStyle,
          ),
          SettingsDropdownTile<HighlightStyle>(
            icon: Icons.format_color_fill_outlined,
            title: 'Highlight style',
            subtitle: 'How highlighted verses are drawn',
            value: app.highlightStyle,
            items: HighlightStyle.values,
            labelOf: (s) => switch (s) {
              HighlightStyle.box => 'Containing box',
              HighlightStyle.textBackground => 'Text background',
              HighlightStyle.sideLight => 'Curved side light',
            },
            onChanged: app.setHighlightStyle,
          ),
          SettingsSwitchTile(
            icon: Icons.link,
            title: 'Same highlights in every translation',
            subtitle: 'Verse colors are shared by all translations.',
            value: hl.common,
            onChanged: hl.setCommon,
            footer: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(0, 36),
                  visualDensity: VisualDensity.compact,
                ),
                icon: const Icon(Icons.copy_all, size: 18),
                label: Text('Copy ${controller.edition} colors to shared'),
                onPressed: () => _copyToShared(context, controller, hl),
              ),
            ),
          ),
        ],
      ),

      // Only shown when an audio Bible is installed. The restart choices
      // are limited to the books that audio actually contains.
      if (audio.author != null)
        SettingsSection(
          title: 'Audio',
          children: [
            SettingsSwitchTile(
              icon: Icons.all_inclusive,
              title: 'On Bible End - keep playing?',
              subtitle: audio.bibleEndContinue
                  ? 'Restarts after last chapter ends.'
                  : 'Playback stops on bible end.',
              value: audio.bibleEndContinue,
              onChanged: audio.setBibleEndContinue,
            ),
            if (audio.bibleEndContinue)
              SettingsDropdownTile<BibleEndTarget>(
                icon: Icons.restart_alt,
                title: 'Continue from',
                value: audio.effectiveEndTarget,
                items: audio.availableEndTargets,
                labelOf: (t) => t.label,
                onChanged: audio.setBibleEndTarget,
              ),
          ],
        ),
      if (ai.available)
        SettingsSection(
          title: 'Bible AI',
          children: [
            SettingsSwitchTile(
              icon: Icons.auto_awesome,
              title: 'Use AI Bible Chat',
              subtitle: ai.enabled
                  ? 'Runs fully on this device'
                  : 'Hidden from menus, model unloaded',
              value: ai.enabled,
              onChanged: ai.setEnabled,
            ),
            if (ai.enabled)
              SettingsSwitchTile(
                icon: Icons.timer_outlined,
                title: 'Unload model when idle',
                subtitle: 'Frees memory after a period of inactivity',
                value: ai.idleUnload,
                onChanged: ai.setIdleUnload,
              ),
            if (ai.enabled && ai.idleUnload)
              SettingsDropdownTile<int>(
                icon: Icons.hourglass_bottom,
                title: 'Unload after',
                value: ai.idleMinutes,
                items: AiPrefs.idleChoices,
                labelOf: (m) => '$m min',
                onChanged: ai.setIdleMinutes,
              ),
          ],
        ),

      const BarGestureSettingsSection(),
      // SettingsSection(
      //   title: 'Documents',
      //   children: [
      //     SettingsTile(
      //       icon: Icons.restore,
      //       title: 'Reset preset documents',
      //       subtitle: 'Restores deleted or edited info sheets. Your own documents are kept.',
      //       onTap: () async {
      //         final docs = context.read<DocsController>();
      //         final md = context.read<MarkdownEditorController>();
      //         final ok = await confirmDialog(
      //           context,
      //           title: 'Reset preset documents?',
      //           message:
      //               'Preset sheets go back to their original content. '
      //               'Documents you created are not touched.',
      //           confirmLabel: 'Reset',
      //         );
      //         if (!ok) return;
      //         await md.closeDoc(); // so an open preset isn't autosaved over the reset
      //         await docs.resetPresets();
      //         showToast('Preset documents restored');
      //       },
      //     ),
      //     SettingsTile(
      //       icon: Icons.archive_outlined,
      //       title: 'Export my documents',
      //       subtitle: 'Saves your own documents as a .zip',
      //       onTap: () async {
      //         final docs = context.read<DocsController>();
      //         final md = context.read<MarkdownEditorController>();
      //         await md.saveNow(); // make sure the open doc is on disk first
      //         try {
      //           final where = await docs.exportBackup();
      //           if (where != null) showToast('Exported to $where');
      //         } on StateError catch (e) {
      //           showToast(e.message);
      //         } catch (e) {
      //           showToast('Export failed: $e');
      //         }
      //       },
      //     ),
      //     SettingsTile(
      //       icon: Icons.unarchive_outlined,
      //       title: 'Import documents',
      //       subtitle: 'Adds documents from a .zip. Nothing is overwritten.',
      //       onTap: () async {
      //         try {
      //           final n = await context.read<DocsController>().importBackup();
      //           if (n != null) {
      //             showToast('Imported $n document${n == 1 ? '' : 's'}');
      //           }
      //         } catch (e) {
      //           showToast('Import failed: $e');
      //         }
      //       },
      //     ),
      //   ],
      // ),
      SettingsSection(
        title: 'Backup centre',
        children: [
          SettingsNavTile(
            icon: Icons.backup_outlined,
            title: 'Back up your data',
            subtitle: 'Choose what to include',
            pageBuilder: (_) => const BackupPage(),
          ),
        ],
      ),
      // const ProfileBackupSection(),

      SettingsSection(
        title: 'About',
        children: [
          if (defaultTargetPlatform == TargetPlatform.android)
            SettingsTile(
              icon: Icons.system_update_outlined,
              title: 'Check for updates',
              subtitle: 'Download the latest version',
              onTap: () => checkForUpdateManually(context),
            ),
          SettingsNavTile(
            icon: Icons.info_outline,
            title: 'About this app',
            subtitle: 'Version, licences',
            pageBuilder: (_) => const AboutPage(),
          ),
        ],
      ),
    ];

    return CustomScrollView(
      controller: scrollController,
      slivers: [
        header,
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            32 + MediaQuery.viewPaddingOf(context).bottom,
          ),
          sliver: SliverList.list(
            children: [
              for (final (i, s) in sections.indexed)
                SpringIn(index: i, child: s),
            ],
          ),
        ),
      ],
    );
  }
}

Future<void> _copyToShared(
  BuildContext context,
  BibleController controller,
  HighlightStore hl,
) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Copy to shared colors?'),
      content: Text(
        'Every verse you colored in ${controller.edition} is copied to '
        'the shared set. Shared colors on the same verses are replaced. '
        'Nothing else changes.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Copy'),
        ),
      ],
    ),
  );
  if (ok != true) return;
  final n = await hl.copyToCommon(controller.translationId);
  showToast(
    n == 0
        ? 'No colored verses in ${controller.edition}'
        : 'Copied $n verse${n == 1 ? '' : 's'}',
  );
}
