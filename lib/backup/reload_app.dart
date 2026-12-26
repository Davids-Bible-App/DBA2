import 'package:dba2/components/markdown_editor/md_controller.dart';
import 'package:dba2/components/streak/streak_controller.dart';
import 'package:dba2/core.dart';
import 'package:dba2/main/addons/addon_controller.dart';
import 'package:dba2/main/gallery/documents/docs_controller.dart';
import 'package:dba2/main/gallery/bookmarks/bookmark_store.dart';
import 'package:dba2/main/gallery/gallery_controller.dart';
import 'package:dba2/main/search/search_sheet.dart';
import 'package:dba2/storage/profile/profile_settings.dart';
import 'package:dba2/storage/shared_state.dart';
import 'package:dba2/ui/controlbox/text_highlight_store.dart';
import 'package:dba2/ui/controlbox/verse_selection.dart';
import 'package:dba2/ui/navigation/bar_gesture_settings.dart';
import 'package:dba2/ui/translations/controllers/translation_controller.dart';

/// Refreshes what it can without a restart. Call it BEFORE any await to
/// collect the controllers, then run the returned function after restoring.
Future<void> Function() prepareReload(BuildContext context) {
  final settings = context.read<ProfileSettings>();
  final app = context.read<AppSettings>();
  final theme = context.read<ThemeProvider>();
  final gestures = context.read<BarGestureSettings>();
  final highlights = context.read<HighlightStore>();
  final textHl = context.read<TextHighlightStore>();
  final gallery = context.read<GalleryController>();
  final bookmarks = context.read<BookmarkStore>();
  final md = context.read<MarkdownEditorController>();
  final translations = context.read<TranslationController>();
  final addons = context.read<AddonController>();
  final streak = context.read<StreakController>();
  final docs = context.read<DocsController>();

  return () async {
    await settings.reload();
    app.reload();
    streak.reload(); // or the old streak in memory would overwrite it
    theme.reload();
    gestures.reload();
    await highlights.load();
    await textHl.load();
    await gallery.selectTopic(null);
    await gallery.refreshAll();
    await bookmarks.load();
    await md.reloadFromStorage();
    await reloadSearchSession();
    await translations.refresh();
    await addons.refresh();
    await docs
        .reloadFromPrefs(); // see the small change to docs_controller.dart
  };
}
