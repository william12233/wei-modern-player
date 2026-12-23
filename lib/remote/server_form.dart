/// Add/edit WebDAV server dialog, shared by Settings > 遠端 and
/// the remote page's empty state.
library;

import 'package:material_ui/material_ui.dart';

import '../crash_log.dart';
import '../l10n.dart';
import 'webdav_client.dart';
import 'webdav_store.dart';

/// Returns true when a server was saved.
Future<bool> showWebDavServerForm(
  BuildContext context, {
  required WebDavStore store,
  WebDavServer? existing,
}) async {
  final saved = await showDialog<bool>(
    context: context,
    builder: (_) => _ServerFormDialog(store: store, existing: existing),
  );
  return saved ?? false;
}

class _ServerFormDialog extends StatefulWidget {
  const _ServerFormDialog({required this.store, this.existing});

  final WebDavStore store;
  final WebDavServer? existing;

  @override
  State<_ServerFormDialog> createState() => _ServerFormDialogState();
}

class _ServerFormDialogState extends State<_ServerFormDialog> {
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _url = TextEditingController(text: widget.existing?.url ?? '');
  late final _username =
      TextEditingController(text: widget.existing?.username ?? '');
  final _password = TextEditingController();
  String? _error;
  String? _status;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  /// Validate the form into a server + password-to-store
  /// (null password = keep stored one when editing).
  ({WebDavServer server, String? password})? _validated() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = tr('名稱不能空白'));
      return null;
    }
    if (_url.text.trim().isEmpty) {
      setState(() => _error = tr('位址不能空白'));
      return null;
    }
    final url = normalizeWebDavUrl(_url.text);
    if (url == null) {
      setState(() =>
          _error = const WebDavException(WebDavErrorKind.invalidUrl).message);
      return null;
    }
    return (
      server: WebDavServer(
        id: widget.existing?.id ?? newWebDavServerId(),
        name: name,
        url: url,
        username: _username.text.trim(),
      ),
      password: _password.text.isEmpty && widget.existing != null
          ? null
          : _password.text,
    );
  }

  Future<String> _effectivePassword(String? entered, String serverId) async {
    if (entered != null) return entered;
    return widget.store.passwordFor(serverId);
  }

  Future<void> _test() async {
    final form = _validated();
    if (form == null) return;
    setState(() {
      _busy = true;
      _error = null;
      _status = tr('測試中…');
    });
    try {
      final password = await _effectivePassword(form.password, form.server.id);
      await WebDavClient(form.server, password).testConnection();
      if (mounted) setState(() => _status = tr('連線成功'));
    } on WebDavException catch (e) {
      if (mounted) {
        setState(() {
          _status = null;
          _error = trf('連線失敗：{0}', [e.message]);
        });
      }
    } catch (e, st) {
      CrashLog.recordCaught('webdav-test', e, st);
      if (mounted) {
        setState(() {
          _status = null;
          _error = tr('無法讀取已儲存密碼，請重新輸入密碼');
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    final form = _validated();
    if (form == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.store.upsert(form.server, password: form.password);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e, st) {
      CrashLog.recordCaught('webdav-save', e, st);
      if (mounted) {
        setState(() => _error = tr('無法儲存密碼，請重試'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    String? hint,
    bool obscure = false,
    TextInputType? keyboardType,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: controller,
        obscureText: obscure,
        keyboardType: keyboardType,
        autocorrect: false,
        enableSuggestions: !obscure,
        style: const TextStyle(fontSize: 13.5),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          isDense: true,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(
        widget.existing == null ? tr('新增伺服器') : tr('編輯伺服器'),
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _field(_name, tr('名稱')),
              _field(_url, tr('位址'),
                  hint: 'https://dav.mypikpak.com/',
                  keyboardType: TextInputType.url),
              _field(_username, tr('帳號')),
              _field(
                _password,
                tr('密碼'),
                hint: widget.existing == null ? null : tr('留空表示不修改'),
                obscure: true,
              ),
              Text(
                tr('密碼儲存在系統安全儲存，不會寫入設定備份'),
                style:
                    TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
              ),
              if (_status != null) ...[
                const SizedBox(height: 10),
                Text(_status!, style: const TextStyle(fontSize: 12.5)),
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(_error!,
                    style: TextStyle(fontSize: 12.5, color: scheme.error)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: Text(tr('取消')),
        ),
        TextButton(
          onPressed: _busy ? null : _test,
          child: Text(tr('測試連線')),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(tr('儲存')),
        ),
      ],
    );
  }
}

/// Delete confirmation shared by settings and the remote page.
/// Returns true when deleted (password removed with the server).
Future<bool> confirmDeleteWebDavServer(
  BuildContext context, {
  required WebDavStore store,
  required WebDavServer server,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (_) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(tr('刪除伺服器？'),
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
      content: Text(trf('確定刪除「{0}」？儲存的密碼也會刪除。', [server.name]),
          style: const TextStyle(fontSize: 13)),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(tr('取消')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(tr('刪除')),
        ),
      ],
    ),
  );
  if (confirmed != true) return false;
  await store.remove(server.id);
  return true;
}
