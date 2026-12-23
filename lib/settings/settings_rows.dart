part of 'settings_page.dart';

extension _SettingsRows on _SettingsPageState {
  Widget _row(String title, Widget control) {
    return Card(
      key: Key('settingsSegmentedCard:$title'),
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        // Control inset settingsRowInset on left/right/bottom so
        // its radius is concentric with the card; title aligns
        // with the other rows' 14dp text inset (6 + 8).
        padding: const EdgeInsets.fromLTRB(
            settingsRowInset, 10, settingsRowInset, settingsRowInset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(title,
                  style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      height: 1.3)),
            ),
            const SizedBox(height: 10),
            SizedBox(width: double.infinity, child: control),
          ],
        ),
      ),
    );
  }

  /// One switch-row layout for every bool setting, with or without
  /// (Card keys are unique per title: identical keys among
  /// ListView siblings break sliver child matching on rebuild —
  /// tapping a player-display switch threw the list back to the
  /// fixed section, 2026-12-23.)
  /// the ? button: identical padding, switch size and right edge,
  /// so switches line up down the whole settings page.
  Widget _boolRow({
    required String title,
    required bool value,
    required ValueChanged<bool>? onChanged,
    String? subtitleText,
    VoidCallback? onHelp,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      key: Key('settingsBoolCard:$title'),
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        // Left title inset 14; switch sits settingsRowInset from
        // the top, bottom and right edges (concentric corners).
        padding: const EdgeInsets.fromLTRB(
            14, settingsRowInset, settingsRowInset, settingsRowInset),
        // Single-line rows are exactly switch-height so the top
        // and bottom gaps equal the right inset; subtitle rows
        // grow and the switch centres.
        child: SizedBox(
          height: subtitleText == null ? 32 : null,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(title,
                        style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            height: 1.3)),
                    if (subtitleText != null)
                      Text(subtitleText,
                          style: TextStyle(
                              fontSize: 11.5, color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
              if (onHelp != null)
                IconButton(
                  icon: const Icon(Icons.help_outline, size: 16),
                  color: scheme.onSurfaceVariant,
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints.tightFor(width: 32, height: 32),
                  style: IconButton.styleFrom(
                    minimumSize: const Size(32, 32),
                    maximumSize: const Size(32, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  visualDensity: VisualDensity.compact,
                  onPressed: onHelp,
                ),
              Switch(value: value, onChanged: onChanged),
            ],
          ),
        ),
      ),
    );
  }

  Widget _switchRow(String title, bool value, ValueChanged<bool> onChanged,
      {bool unsupported = false, String? subtitleText, bool enabled = true}) {
    return _boolRow(
      title: title,
      value: value,
      onChanged: (unsupported || !enabled) ? null : onChanged,
      subtitleText: unsupported ? tr('系統播放器不支援') : subtitleText,
    );
  }

  Widget _sliderRow(String title, String valueLabel, double value, double min,
      double max, ValueChanged<double> onChanged,
      {bool unsupported = false}) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(
            14, settingsRowInset, settingsRowInset, settingsRowInset),
        minVerticalPadding: 0,
        title: Text(title,
            style: const TextStyle(
                fontSize: 13.5, fontWeight: FontWeight.w500, height: 1.3)),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (unsupported)
              Text(tr('系統播放器不支援'), style: TextStyle(fontSize: 11.5)),
            Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              divisions: ((max - min) * 2).round(),
              onChanged: unsupported ? null : onChanged,
            ),
          ],
        ),
        trailing: Text(valueLabel),
      ),
    );
  }

  /// Dropdown row: name left, small ? help button, option right-aligned.
  /// Tapping the option expands a drawer of choices below the row
  /// (custom, not the native DropdownButton menu).
  Widget _explainDropdownRow({
    required String title,
    required String value,
    required List<(String, String)> options,
    required ValueChanged<String> onChanged,
    required String what,
    required String diff,
    required String who,
    required String perf,
    bool unsupported = false,
  }) {
    return _ExplainDropdownRow(
      title: title,
      value: value,
      options: options,
      onChanged: onChanged,
      unsupported: unsupported,
      onHelp: () => _showSettingHelp(title, what, diff, who, perf),
    );
  }

  /// Bool row: name left, ? hugging the switch, Switch right
  /// (never a menu for on/off).
  Widget _explainSwitchRow({
    required String title,
    required bool value,
    required ValueChanged<bool> onChanged,
    required String what,
    required String diff,
    required String who,
    required String perf,
    bool unsupported = false,
  }) {
    return _boolRow(
      title: title,
      value: value,
      onChanged: unsupported ? null : onChanged,
      subtitleText: unsupported ? tr('系統播放器不支援') : null,
      onHelp: () => _showSettingHelp(title, what, diff, who, perf),
    );
  }

  Future<void> _showSettingHelp(
      String title, String what, String diff, String who, String perf) {
    Widget section(String heading, String body) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(heading,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(body, style: const TextStyle(fontSize: 13, height: 1.45)),
            ],
          ),
        );
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                section(tr('是什麼'), what),
                section(tr('選項差別'), diff),
                section(tr('適合誰'), who),
                section(tr('效能影響'), perf),
              ],
            ),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(tr('知道了')),
          ),
        ],
      ),
    );
  }
}

/// Expandable drawer dropdown: header row (name left, ? , current option
/// right with chevron); tapping expands the option list full-width below.
/// Selected option = bright background + primary outline, no checkmark.
class _ExplainDropdownRow extends StatefulWidget {
  const _ExplainDropdownRow({
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
    required this.onHelp,
    this.unsupported = false,
  });

  final String title;
  final String value;
  final List<(String, String)> options;
  final ValueChanged<String> onChanged;
  final VoidCallback onHelp;
  final bool unsupported;

  @override
  State<_ExplainDropdownRow> createState() => _ExplainDropdownRowState();
}

class _ExplainDropdownRowState extends State<_ExplainDropdownRow> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final current = widget.options.firstWhere(
      (o) => o.$1 == widget.value,
      orElse: () => widget.options.first,
    );
    return Card(
      key: Key('settingsDropdownCard:${widget.title}'),
      margin: const EdgeInsets.only(bottom: 8),
      child: Column(
        children: [
          Padding(
            // Chip inset settingsRowInset top/bottom/right,
            // concentric with the card radius.
            padding: const EdgeInsets.fromLTRB(
                14, settingsRowInset, settingsRowInset, settingsRowInset),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.title,
                          style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                              height: 1.3)),
                      if (widget.unsupported)
                        Text(tr('系統播放器不支援'),
                            style: TextStyle(
                                fontSize: 11.5,
                                color: scheme.onSurfaceVariant)),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.help_outline, size: 16),
                  color: scheme.onSurfaceVariant,
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints.tightFor(width: 32, height: 32),
                  style: IconButton.styleFrom(
                    minimumSize: const Size(32, 32),
                    maximumSize: const Size(32, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onHelp,
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(settingsInnerRadius),
                  onTap: widget.unsupported
                      ? null
                      : () => setState(() => _open = !_open),
                  child: Container(
                    key: Key('settingsOptionChip:${widget.title}'),
                    // Same 32dp height as the switch / ? button so
                    // the top and bottom gaps are exactly the inset.
                    height: 32,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(settingsInnerRadius),
                      border: Border.all(
                          color: _open ? scheme.primary : scheme.outline,
                          width: _open ? 1.2 : 0.7),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(current.$2,
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: widget.unsupported
                                    ? scheme.onSurfaceVariant
                                    : scheme.onSurface)),
                        const SizedBox(width: 2),
                        AnimatedRotation(
                          turns: _open ? 0.5 : 0,
                          duration: const Duration(milliseconds: 160),
                          child: Icon(Icons.expand_more,
                              size: 18, color: scheme.onSurface),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          // AnimatedSize + conditional child: AnimatedCrossFade
          // kept the hidden options' height in the card, making
          // the chip's bottom gap larger than the top.
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            alignment: Alignment.topCenter,
            child: !_open
                ? const SizedBox(width: double.infinity, height: 0)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(settingsRowInset, 0,
                        settingsRowInset, settingsRowInset),
                    child: Column(
                      children: [
                        for (final (v, label) in widget.options)
                          Padding(
                            padding:
                                const EdgeInsets.only(top: settingsRowInset),
                            child: InkWell(
                              key: Key('settingsOptionItem:${widget.title}:$v'),
                              borderRadius:
                                  BorderRadius.circular(settingsInnerRadius),
                              onTap: () {
                                widget.onChanged(v);
                                setState(() => _open = false);
                              },
                              child: Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 10),
                                decoration: BoxDecoration(
                                  color: v == current.$1
                                      ? scheme.primaryContainer
                                      : scheme.surfaceContainerHighest,
                                  borderRadius: BorderRadius.circular(
                                      settingsInnerRadius),
                                  border: Border.all(
                                    color: v == current.$1
                                        ? scheme.primary
                                        : scheme.outlineVariant,
                                    width: v == current.$1 ? 1.2 : 0.7,
                                  ),
                                ),
                                child: Text(label,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: v == current.$1
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: scheme.onSurface,
                                    )),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
