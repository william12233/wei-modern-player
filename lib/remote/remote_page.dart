/// Remote (WebDAV) page: server list -> folder hierarchy ->
/// streaming playback. Same-name remote subtitles are resolved
/// from the folder listing and handed to the player.
library;

import 'package:material_ui/material_ui.dart';

import '../app/navigation.dart';
import '../crash_log.dart';
import '../l10n.dart';
import '../library/scan.dart' show libraryBatchSize, nextBatchCount;
import '../library/video_thumb.dart' show previewSizeFor;
import '../open_request.dart';
import '../player/player_page.dart';
import '../player/subtitle_sidecar.dart';
import '../settings/settings_page.dart';
import '../settings_store.dart';
import 'remote_thumb.dart';
import 'server_form.dart';
import 'webdav_client.dart';
import 'webdav_store.dart';

class RemotePage extends StatefulWidget {
  const RemotePage(
      {super.key,
      required this.settings,
      this.storeOverride,
      this.clientOverride});

  final SettingsStore settings;

  /// Test seam: fake store/vault for the UI self-check.
  @visibleForTesting
  final WebDavStore? storeOverride;

  /// Test seam: fake WebDAV client for listing tests.
  @visibleForTesting
  final WebDavClient Function(WebDavServer server, String password)?
      clientOverride;

  @override
  State<RemotePage> createState() => _RemotePageState();
}

class _RemotePageState extends State<RemotePage> {
  WebDavStore? _store;
  List<WebDavServer> _servers = const [];

  /// Browsing state: null server = server list. [_path] is the
  /// folder stack of (url, display name), root first.
  WebDavServer? _server;
  String _password = '';
  final List<({String url, String name})> _path = [];
  List<WebDavEntry> _entries = const [];
  bool _loading = false;
  String? _error;

  // Progressive batch loading: one screenful first, grow on
  // scroll, reset per folder.
  final ScrollController _scroll = ScrollController();
  int _visibleLimit = libraryBatchSize;
  String _visibleKey = '';

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (!_scroll.hasClients) return;
      final pos = _scroll.position;
      if (pos.pixels > pos.maxScrollExtent - 800) {
        final total = _entries.length;
        if (_visibleLimit < total) {
          setState(() => _visibleLimit = nextBatchCount(total, _visibleLimit));
        }
      }
    });
    _loadStore();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadStore() async {
    final store = widget.storeOverride ?? await WebDavStore.load();
    if (!mounted) return;
    setState(() {
      _store = store;
      _servers = store.servers;
    });
  }

  void _refreshServers() {
    final store = _store;
    if (store == null) return;
    setState(() => _servers = store.servers);
  }

  /// Pull-to-refresh at every level: server list reloads the
  /// store; a folder reloads that folder's listing.
  Future<void> _pullRefreshServers() async {
    final store = widget.storeOverride ?? await WebDavStore.load();
    if (!mounted) return;
    setState(() {
      _store = store;
      _servers = store.servers;
    });
  }

  Widget _pullable(Future<void> Function() onRefresh, Widget child) =>
      RefreshIndicator(onRefresh: onRefresh, child: child);

  /// Non-list states (loading / error / empty) still need a
  /// scrollable surface or pull-to-refresh cannot trigger.
  Widget _scrollableCenter(Widget child) => ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.6,
            child: Center(child: child),
          ),
        ],
      );

  bool _navBack() {
    if (!mounted || _server == null) return false;
    if (_path.length > 1) {
      setState(() => _path.removeLast());
      _list(_path.last.url);
    } else {
      setState(() {
        _server = null;
        _password = '';
        _path.clear();
        _entries = const [];
        _error = null;
      });
      _refreshServers();
    }
    return true;
  }

  Future<void> _openServer(WebDavServer server) async {
    final store = _store;
    if (store == null) return;
    String password;
    try {
      password = await store.passwordFor(server.id);
    } catch (e, st) {
      CrashLog.recordCaught('webdav-password-read', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tr('無法讀取已儲存密碼，請重新輸入密碼'))));
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _server = server;
      _password = password;
      _path
        ..clear()
        ..add((url: server.url, name: server.name));
    });
    await _list(server.url);
  }

  Future<void> _list(String url) async {
    final server = _server;
    if (server == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final client = widget.clientOverride?.call(server, _password) ??
          WebDavClient(server, _password);
      final entries = await client.list(url);
      if (!mounted || _server != server) return;
      setState(() {
        _entries = entries;
        _loading = false;
      });
    } on WebDavException catch (e) {
      if (!mounted || _server != server) return;
      setState(() {
        _loading = false;
        _error = e.message;
        _entries = const [];
      });
    } catch (e, st) {
      CrashLog.recordCaught('webdav-list', e, st);
      if (!mounted || _server != server) return;
      setState(() {
        _loading = false;
        _error = const WebDavException(WebDavErrorKind.network).message;
        _entries = const [];
      });
    }
  }

  void _openFolder(WebDavEntry entry) {
    setState(() => _path.add((url: entry.url, name: entry.name)));
    _list(entry.url);
  }

  void _play(WebDavEntry entry) {
    final server = _server;
    if (server == null) return;
    final headers = webDavStreamHeaders(server, _password);
    final media = [
      for (final e in _entries)
        if (e.isMedia) e,
    ];
    final subtitleUrls = [
      for (final e in _entries)
        if (e.isSubtitle) e.url,
    ];
    OpenItem itemFor(WebDavEntry e) {
      final sidecars = sidecarSubtitlePaths(
        e.name,
        subtitleUrls,
        preferZhTw: widget.settings.boolOf('preferZhTw', true),
      );
      return OpenItem(
        source: e.url,
        title: e.name,
        identity: webDavIdentity(server.id, e.url),
        sizeBytes: e.sizeBytes,
        httpHeaders: headers,
        subtitleSource: sidecars.isEmpty ? null : sidecars.first,
      );
    }

    final items = [for (final e in media) itemFor(e)];
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PlayerPage(
        settings: widget.settings,
        path: entry.url,
        title: entry.name,
        items: items,
      ),
    ));
  }

  Future<void> _addServer() async {
    final store = _store;
    if (store == null) return;
    if (await showWebDavServerForm(context, store: store)) {
      _refreshServers();
    }
  }

  String _sizeLabel(int? bytes) {
    if (bytes == null) return '';
    if (bytes >= 1 << 30) {
      return '${(bytes / (1 << 30)).toStringAsFixed(2)} GB';
    }
    if (bytes >= 1 << 20) {
      return '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1 << 10) return '${(bytes / (1 << 10)).round()} KB';
    return '$bytes B';
  }

  @override
  Widget build(BuildContext context) {
    PageNav.onBack = _navBack;
    final browsing = _server != null;
    return PopScope(
      canPop: !browsing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _navBack();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(browsing ? _path.last.name : tr('遠端')),
          leading: browsing
              ? IconButton(
                  icon: const Icon(Icons.arrow_back_ios_new, size: 18),
                  onPressed: _navBack,
                )
              : null,
          actions: [
            if (browsing)
              IconButton(
                icon: const Icon(Icons.refresh, size: 20),
                onPressed: _loading ? null : () => _list(_path.last.url),
              )
            else
              IconButton(
                icon: const Icon(Icons.add, size: 20),
                onPressed: _addServer,
              ),
            settingsButton(context, widget.settings),
          ],
        ),
        body: contentCap(browsing ? _browserBody() : _serverListBody()),
      ),
    );
  }

  Widget _serverListBody() {
    if (_store == null) {
      return _pullable(_pullRefreshServers,
          _scrollableCenter(const CircularProgressIndicator()));
    }
    if (_servers.isEmpty) {
      return _pullable(
        _pullRefreshServers,
        _scrollableCenter(Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_outlined, size: 40),
              const SizedBox(height: 12),
              Text(tr('還沒有伺服器'),
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Text(
                tr('新增 WebDAV 伺服器後，就能在這裡瀏覽並串流播放。PikPak 位址是 https://dav.mypikpak.com/'),
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 12.5,
                    color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _addServer,
                child: Text(tr('新增伺服器')),
              ),
            ],
          ),
        )),
      );
    }
    return _pullable(
      _pullRefreshServers,
      ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(12),
        children: [
          for (final server in _servers)
            Card(
              key: Key('webdavServer:${server.id}'),
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                contentPadding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                minVerticalPadding: 0,
                leading: const Icon(Icons.cloud_outlined, size: 22),
                title:
                    Text(server.name, style: const TextStyle(fontSize: 13.5)),
                subtitle: Text(
                  server.username.isEmpty
                      ? server.url
                      : '${server.username} · ${server.url}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11.5),
                ),
                trailing: const Icon(Icons.chevron_right, size: 18),
                onTap: () => _openServer(server),
              ),
            ),
        ],
      ),
    );
  }

  Widget _browserBody() {
    if (_loading) {
      return _pullable(() => _list(_path.last.url),
          _scrollableCenter(const CircularProgressIndicator()));
    }
    if (_error != null) {
      return _pullable(
        () => _list(_path.last.url),
        _scrollableCenter(Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13.5)),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => _list(_path.last.url),
                child: Text(tr('重試')),
              ),
            ],
          ),
        )),
      );
    }
    final visible = [
      for (final e in _entries)
        if (e.isDirectory || e.isMedia) e,
    ];
    if (visible.isEmpty) {
      return _pullable(
        () => _list(_path.last.url),
        _scrollableCenter(
            Text(tr('這個資料夾沒有可播放的影片'), style: const TextStyle(fontSize: 13.5))),
      );
    }
    final key = _path.last.url;
    if (key != _visibleKey) {
      _visibleKey = key;
      _visibleLimit = libraryBatchSize;
    }
    final shown = visible.take(_visibleLimit).toList();
    // Same preview toggle as the library: off means no remote
    // frame grabs at all (they cost bandwidth), icon rows instead.
    final showThumb = widget.settings.boolOf('fieldThumb', true);
    return RefreshIndicator(
      onRefresh: () => _list(_path.last.url),
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        controller: _scroll,
        padding: const EdgeInsets.all(12),
        // Small cache extent: thumbnails are only generated for
        // rows on (or just below) the screen, in batches as the
        // user scrolls — never for the whole folder up front.
        scrollCacheExtent: const ScrollCacheExtent.pixels(120),
        itemCount: shown.length,
        itemBuilder: (_, i) {
          final entry = shown[i];
          final isVideo = !entry.isDirectory && !isAudioSource(entry.name);
          return Card(
            key: Key('webdavEntry:${entry.url}'),
            margin: const EdgeInsets.only(bottom: 8),
            clipBehavior: Clip.antiAlias,
            child: isVideo && showThumb
                ? _videoRow(entry)
                : ListTile(
                    contentPadding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                    minVerticalPadding: 0,
                    leading: Icon(
                      entry.isDirectory
                          ? Icons.folder_outlined
                          : isAudioSource(entry.name)
                              ? Icons.music_note_outlined
                              : Icons.movie_outlined,
                      size: 22,
                    ),
                    title: Text(entry.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13.5)),
                    subtitle: entry.isDirectory || entry.sizeBytes == null
                        ? null
                        : Text(_sizeLabel(entry.sizeBytes),
                            style: const TextStyle(fontSize: 11.5)),
                    trailing: entry.isDirectory
                        ? const Icon(Icons.chevron_right, size: 18)
                        : null,
                    onTap: () =>
                        entry.isDirectory ? _openFolder(entry) : _play(entry),
                  ),
          );
        },
      ),
    );
  }

  /// Video row with a real stream frame preview, same density
  /// as the library list (previewSizeFor). While the frame is
  /// grabbed — or if it fails — the placeholder icon shows;
  /// nothing is faked.
  Widget _videoRow(WebDavEntry entry) {
    final server = _server!;
    return InkWell(
      onTap: () => _play(entry),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
        child: LayoutBuilder(
          builder: (_, constraints) {
            final preview = previewSizeFor(constraints.maxWidth);
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: preview.width,
                  height: preview.height,
                  child: RemoteThumb(
                    serverId: server.id,
                    entry: entry,
                    httpHeaders: webDavStreamHeaders(server, _password),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: SizedBox(
                    height: preview.height,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(entry.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style:
                                const TextStyle(fontSize: 13.5, height: 1.3)),
                        if (entry.sizeBytes != null) ...[
                          const Spacer(),
                          Text(_sizeLabel(entry.sizeBytes),
                              style: TextStyle(
                                  fontSize: 11.5,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant)),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
