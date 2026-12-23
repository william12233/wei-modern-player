/// In-app update popup: version + scrollable change list, live
/// download status, SHA-256 verified install (update_service).
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../crash_log.dart';
import '../l10n.dart';
import '../settings_store.dart';
import '../update_service.dart';

/// and split the width evenly, button radius concentric with
/// the 16dp dialog radius (16 - 6 inset = 10).
const double updateDialogButtonHeight = 40;
const double updateDialogButtonRadius = 10;

/// Shows the update popup. With [known] (auto check already
/// found a build) it opens straight on the version + change
/// list; without it, it checks first with live status. Never
/// auto-downloads: the user confirms on the button.
Future<void> showUpdateDialog(BuildContext context, SettingsStore settings,
    {UpdateInfo? known}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => UpdateDialog(settings: settings, known: known),
  );
}

/// Popup update window (never the bottom notification bar):
/// simple version title, scrollable bullet list of the release
/// notes in the middle, equal-size 關閉 / 下載更新 buttons.
class UpdateDialog extends StatefulWidget {
  const UpdateDialog({super.key, required this.settings, this.known});

  final SettingsStore settings;

  /// Update already found by the silent launch check.
  final UpdateInfo? known;

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

enum _UpdatePhase { checking, confirm, latest, downloading, done, failed }

class _UpdateDialogState extends State<UpdateDialog> {
  _UpdatePhase _phase = _UpdatePhase.checking;
  UpdateInfo? _update;
  double? _progress;

  @override
  void initState() {
    super.initState();
    _update = widget.known;
    if (_update != null) {
      _phase = _UpdatePhase.confirm;
    } else {
      _check();
    }
  }

  Future<void> _check() async {
    try {
      final update = await UpdateService.check(widget.settings.updateChannel);
      if (!mounted) return;
      setState(() {
        _update = update;
        _phase = update == null ? _UpdatePhase.latest : _UpdatePhase.confirm;
      });
    } catch (e, st) {
      CrashLog.recordCaught('main.dart:1250', e, st);
      if (mounted) setState(() => _phase = _UpdatePhase.failed);
    }
  }

  Future<void> _download() async {
    final update = _update;
    if (update == null) return;
    setState(() {
      _phase = _UpdatePhase.downloading;
      _progress = 0;
    });
    try {
      await UpdateService.downloadAndInstall(update, onProgress: (p) {
        if (mounted) setState(() => _progress = p);
      });
      if (mounted) {
        setState(() {
          _phase = _UpdatePhase.done;
          _progress = 1;
        });
      }
    } catch (e, st) {
      CrashLog.recordCaught('main.dart:1272', e, st);
      if (mounted) setState(() => _phase = _UpdatePhase.failed);
    }
  }

  String get _title => switch (_phase) {
        _UpdatePhase.confirm => trf('新版本 {0}{1}',
            [_update!.version, _update!.isPreview ? tr('（預覽版）') : '']),
        _UpdatePhase.downloading => trf('下載更新 {0}', [_update!.version]),
        _ => tr('更新'),
      };

  Widget _body() {
    switch (_phase) {
      case _UpdatePhase.checking:
        return Row(children: [
          SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2)),
          SizedBox(width: 12),
          Text(tr('檢查更新中…')),
        ]);
      case _UpdatePhase.latest:
        return Text(tr('已是最新版本'));
      case _UpdatePhase.failed:
        return Text(tr('更新失敗，請稍後再試'));
      case _UpdatePhase.downloading:
        final p = _progress ?? 0;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(trf('下載中… {0}%', [(p * 100).round()])),
            const SizedBox(height: 12),
            LinearProgressIndicator(value: p),
          ],
        );
      case _UpdatePhase.done:
        return Text(tr('下載完成，正在開啟安裝程式…'));
      case _UpdatePhase.confirm:
        final notes = parseReleaseNotes(_update!.notes);
        // Scrollable change list: long notes scroll inside the
        // dialog instead of stretching it off screen.
        return ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 320),
          child: SingleChildScrollView(
            key: const Key('updateNotesScroll'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (notes.isEmpty) Text(tr('（無更新說明）')),
                for (final note in notes)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('•  '),
                        Expanded(
                            child: Text(note,
                                style: const TextStyle(
                                    fontSize: 13.5, height: 1.4))),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
    }
  }

  Widget _button(String label, VoidCallback? onPressed,
      {bool filled = false, required Key key}) {
    final style = ButtonStyle(
      minimumSize:
          const WidgetStatePropertyAll(Size(0, updateDialogButtonHeight)),
      maximumSize: const WidgetStatePropertyAll(
          Size(double.infinity, updateDialogButtonHeight)),
      shape: WidgetStatePropertyAll(RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(updateDialogButtonRadius))),
      textStyle: const WidgetStatePropertyAll(
          TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
    );
    return SizedBox(
      height: updateDialogButtonHeight,
      child: filled
          ? FilledButton(
              key: key, style: style, onPressed: onPressed, child: Text(label))
          : OutlinedButton(
              key: key, style: style, onPressed: onPressed, child: Text(label)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final downloading = _phase == _UpdatePhase.downloading;
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
      contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      actionsPadding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      title: Text(_title),
      content: SizedBox(
        width: 420,
        child: _body(),
      ),
      actions: [
        Row(
          children: [
            Expanded(
              child: _button(
                tr('關閉'),
                downloading ? null : () => Navigator.pop(context),
                key: const Key('updateCloseButton'),
              ),
            ),
            if (_phase == _UpdatePhase.confirm) ...[
              const SizedBox(width: 8),
              Expanded(
                child: _button(tr('下載更新'), _download,
                    filled: true, key: const Key('updateDownloadButton')),
              ),
            ],
          ],
        ),
      ],
    );
  }
}
