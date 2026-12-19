import 'dart:io';

import 'package:dba2/core.dart';
import 'package:restart_app/restart_app.dart';

import 'backup_restore.dart';

/// Shown after a restore or an undo. There is no "later": until the app
/// restarts, parts of it still hold old data and could overwrite the result.
Future<void> showRestartDialog(
  BuildContext context,
  String message, {
  String? discardPath,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (context) => PopScope(
    canPop: false,
    child: AlertDialog(
      title: const Text('Restart to finish'),
      content: Text(
        '$message\n\nThe app needs to restart to complete this.',
      ),
      actions: [
        FilledButton(
          onPressed: () async {
            if (discardPath != null) await discardPickedCopy(discardPath);
            final result = await Restart.restartApp(
              mode: Platform.isAndroid
                  ? RestartMode
                        .process // a completely fresh start
                  : RestartMode.platformDefault,
            );
            if (!result.success) exit(0); // could not relaunch: reopen by hand
          },
          child: const Text('Restart to complete'),
        ),
      ],
    ),
  ),
);
