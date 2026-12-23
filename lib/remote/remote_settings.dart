/// Settings > 遠端 server management: list, add, edit, delete,
/// test connection. The on/off switch itself is a normal settings
/// row above this section (settings_categories.dart).
library;

import 'package:material_ui/material_ui.dart';

import '../crash_log.dart';
import '../l10n.dart';
import 'server_form.dart';
import 'webdav_client.dart';
import 'webdav_store.dart';

class RemoteServerList extends StatefulWidget {
  const RemoteServerList({super.key, this.storeOverride});

  @visibleForTesting
  final WebDavStore? storeOverride;

  @override
  State<RemoteServerList> createState() => _RemoteServerListState();
}

class _RemoteServerListState extends State<RemoteServerList> {
  WebDavStore? _store;
  List<WebDavServer> _servers = const [];
  String? _testingId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final store = widget.storeOverride ?? await WebDavStore.load();
    if (!mounted) return;
    setState(() {
      _store = store;
      _servers = store.servers;
    });
  }

  void _refresh() {
    final store = _store;
    if (store == null) return;
    setState(() => _servers = store.servers);
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _test(WebDavServer server) async {
    final store = _store;
    if (store == null || _testingId != null) return;
    setState(() => _testingId = server.id);
    try {
      final password = await store.passwordFor(server.id);
      await WebDavClient(server, password).testConnection();
      _snack(tr('連線成功'));
    } on WebDavException catch (e) {
      _snack(trf('連線失敗：{0}', [e.message]));
    } catch (e, st) {
      CrashLog.recordCaught('webdav-settings-test', e, st);
      _snack(tr('無法讀取已儲存密碼，請重新輸入密碼'));
    } finally {
      if (mounted) setState(() => _testingId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = _store;
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tr('WebDAV 伺服器'),
                          style: const TextStyle(
                              fontSize: 13.5, fontWeight: FontWeight.w500)),
                      Text(
                        tr('密碼儲存在系統安全儲存，不會寫入設定備份'),
                        style: TextStyle(
                            fontSize: 11.5, color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  onPressed: store == null
                      ? null
                      : () async {
                          if (await showWebDavServerForm(context,
                              store: store)) {
                            _refresh();
                          }
                        },
                  icon: const Icon(Icons.add, size: 16),
                  label: Text(tr('新增伺服器')),
                ),
              ],
            ),
          ),
        ),
        if (store != null && _servers.isEmpty)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                tr('尚未新增伺服器。PikPak 位址是 https://dav.mypikpak.com/'),
                style:
                    TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
              ),
            ),
          ),
        for (final server in _servers)
          Card(
            key: Key('webdavSettingsServer:${server.id}'),
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              contentPadding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
              minVerticalPadding: 0,
              leading: const Icon(Icons.cloud_outlined, size: 22),
              title: Text(server.name, style: const TextStyle(fontSize: 13.5)),
              subtitle: Text(
                server.username.isEmpty
                    ? server.url
                    : '${server.username} · ${server.url}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton(
                    onPressed: _testingId == null ? () => _test(server) : null,
                    child:
                        Text(_testingId == server.id ? tr('測試中…') : tr('測試連線')),
                  ),
                  IconButton(
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    onPressed: store == null
                        ? null
                        : () async {
                            if (await showWebDavServerForm(context,
                                store: store, existing: server)) {
                              _refresh();
                            }
                          },
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline, size: 18),
                    onPressed: store == null
                        ? null
                        : () async {
                            if (await confirmDeleteWebDavServer(context,
                                store: store, server: server)) {
                              _refresh();
                            }
                          },
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
