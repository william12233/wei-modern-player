/// Records page: continue watching + recent, delete/undo.
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app/navigation.dart';
import '../app/shared_widgets.dart';
import '../l10n.dart';
import '../player/player_page.dart';
import '../settings/settings_page.dart';
import '../settings_store.dart';
import 'video_thumb.dart';
import '../open_coordinator.dart';
import '../crash_log.dart';
import '../open_request.dart';
import '../remote/webdav_client.dart';
import '../remote/webdav_store.dart';

class HistoryPage extends StatelessWidget {
  const HistoryPage({super.key, required this.settings});

  final SettingsStore settings;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings,
      builder: (_, __) {
        // Local files must still exist; content:// and stream
        // identities stay (re-resolved on tap, error shown if the
        // grant is gone).
        final recent = settings.recentFiles
            .where((p) =>
                classifySource(p) != OpenSourceKind.file ||
                File(p).existsSync())
            .toList();
        final resume = settings.resumePositions;
        final continuing = recent.where((p) => (resume[p] ?? 0) > 5).toList();
        // One entry per video: continuing items are not repeated
        // again under 最近播放.
        final rest = recent.where((p) => !continuing.contains(p)).toList();
        return Scaffold(
          appBar: AppBar(
            title: Text(tr('紀錄')),
            actions: [
              if (recent.isNotEmpty)
                TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    minimumSize: const Size(0, 36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(tr('全部刪除'), style: TextStyle(fontSize: 13)),
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (_) => AlertDialog(
                        title: Text(tr('清除紀錄')),
                        content: Text(tr('繼續觀看與最近播放都會清除，續播位置一併刪除。')),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(context, false),
                              child: Text(tr('取消'))),
                          FilledButton(
                              onPressed: () => Navigator.pop(context, true),
                              child: Text(tr('清除'))),
                        ],
                      ),
                    );
                    if (ok == true) settings.clearHistory();
                  },
                ),
              settingsButton(context, settings),
            ],
          ),
          body: contentCap(RefreshIndicator(
            onRefresh: settings.reload,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              children: [
                if (continuing.isNotEmpty) ...[
                  SectionTitle(tr('繼續觀看')),
                  for (final p in continuing)
                    _historyTile(context, p,
                        subtitle: trf('看到 {0}:{1}', [
                          (resume[p]! ~/ 60),
                          (resume[p]! % 60).toString().padLeft(2, '0')
                        ]),
                        progress: (settings.resumeDurations[p] ?? 0) > 0
                            ? resume[p]! / settings.resumeDurations[p]!
                            : null),
                  const SizedBox(height: 10),
                ],
                if (rest.isNotEmpty) SectionTitle(tr('最近播放')),
                if (recent.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 48, 12, 12),
                    child: Column(children: [
                      Icon(Icons.history,
                          size: 36,
                          color: Theme.of(context)
                              .colorScheme
                              .onSurfaceVariant
                              .withValues(alpha: 0.5)),
                      const SizedBox(height: 12),
                      Text(tr('尚無紀錄'),
                          style: TextStyle(
                              fontSize: 13,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant)),
                    ]),
                  ),
                for (final p in rest) _historyTile(context, p),
              ],
            ),
          )),
        );
      },
    );
  }

  void _deleteEntry(BuildContext context, String path) {
    final index = settings.recentFiles.indexOf(path);
    final resumeSeconds = settings.resumePositions[path];
    final durationSeconds = settings.resumeDurations[path];
    settings.removeRecent(path);
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(
      content: Text(tr('已刪除紀錄')),
      duration: const Duration(seconds: 4),
      action: SnackBarAction(
        label: tr('復原'),
        onPressed: () => settings.restoreHistoryEntry(path,
            index: index < 0 ? 0 : index,
            resumeSeconds: resumeSeconds,
            durationSeconds: durationSeconds),
      ),
    ));
  }

  Widget _historyTile(BuildContext context, String path,
      {String? subtitle, double? progress}) {
    final scheme = Theme.of(context).colorScheme;
    final showThumb = settings.boolOf('fieldThumb', true);
    return Padding(
      padding: const EdgeInsets.only(bottom: libraryRowGap),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onLongPress: () => _deleteEntry(context, path),
        onTap: () async {
          // WebDAV identities carry no password; resolve the
          // server + secure-storage password again before playing.
          final webdav = parseWebDavIdentity(path);
          if (webdav != null) {
            final item = await _resolveWebDav(context, path, webdav);
            if (item == null || !context.mounted) return;
            Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => PlayerPage(
                settings: settings,
                path: item.source,
                title: item.title,
                items: [item],
              ),
            ));
            return;
          }
          // History may hold content:// / stream identities; resolve
          // them again (persisted grant / fd / copy) before playing.
          final item = await OpenCoordinator.instance.prepare(OpenItem(
              source: path, title: titleForSource(path), identity: path));
          if (!context.mounted) return;
          Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => PlayerPage(
              settings: settings,
              path: item.source,
              title: item.title,
              items: [item],
            ),
          ));
        },
        child: LayoutBuilder(
          builder: (_, constraints) {
            final preview = previewSizeFor(constraints.maxWidth - 8);
            return Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: 4, vertical: videoRowVerticalPadding),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (showThumb) ...[
                    SizedBox(
                      width: preview.width,
                      height: preview.height,
                      child: classifySource(path) == OpenSourceKind.file &&
                              !isAudioSource(path)
                          ? VideoThumb(path: path)
                          : Container(
                              decoration: BoxDecoration(
                                color: scheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Center(
                                  child: Icon(
                                      isAudioSource(path)
                                          ? Icons.music_note_outlined
                                          : Icons.movie_outlined,
                                      size: 26))),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: SizedBox(
                      height: showThumb ? preview.height : null,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_historyTitle(path),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  height: 1.3)),
                          if (showThumb)
                            const Spacer()
                          else
                            const SizedBox(height: 6),
                          if (subtitle != null)
                            Text(subtitle,
                                style: TextStyle(
                                    fontSize: 11.5,
                                    color: scheme.onSurfaceVariant)),
                          if (progress != null) ...[
                            const SizedBox(height: 5),
                            LinearProgressIndicator(
                                value: progress.clamp(0, 1), minHeight: 3),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    key: Key('historyDelete:$path'),
                    icon: Icon(Icons.delete_outline,
                        size: 18, color: scheme.onSurfaceVariant),
                    padding: EdgeInsets.zero,
                    constraints:
                        const BoxConstraints.tightFor(width: 32, height: 32),
                    onPressed: () => _deleteEntry(context, path),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

String _historyTitle(String path) {
  final webdav = parseWebDavIdentity(path);
  if (webdav == null) return titleForSource(path);
  final last = webdav.path.split('/').where((e) => e.isNotEmpty).lastOrNull;
  if (last == null) return path;
  try {
    return Uri.decodeComponent(last);
  } catch (_) {
    // Malformed %-escape in the stored name: show it raw rather
    // than failing the row. Runs per build, so no logging.
    return last;
  }
}

Future<OpenItem?> _resolveWebDav(
  BuildContext context,
  String identity,
  ({String serverId, String path}) webdav,
) async {
  void snack(String message) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  try {
    final store = await WebDavStore.load();
    final server = store.serverById(webdav.serverId);
    if (server == null) {
      snack(tr('這個遠端伺服器已被刪除'));
      return null;
    }
    final password = await store.passwordFor(server.id);
    return OpenItem(
      source: webDavUrlForPath(server, webdav.path),
      title: _historyTitle(identity),
      identity: identity,
      httpHeaders: webDavStreamHeaders(server, password),
    );
  } catch (e, st) {
    CrashLog.recordCaught('webdav-history-resolve', e, st);
    snack(tr('無法讀取已儲存密碼，請重新輸入密碼'));
    return null;
  }
}
