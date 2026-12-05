import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/desktop/kill_switch.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:material_ui/material_ui.dart';

class KillSwitchItem extends StatelessWidget {
  const KillSwitchItem({super.key});

  @override
  Widget build(BuildContext context) => ListItem(
    title: Text(context.appLocalizations.killSwitch),
    trailing: const GlyphIcon(AppGlyphs.chevronForward),
    onTap: () => dialogs.showCommonDialog<void>(
      context: context,
      dismissible: false,
      child: const _KillSwitchDialog(),
    ),
  );
}

class _KillSwitchDialog extends StatefulWidget {
  const _KillSwitchDialog();

  @override
  State<_KillSwitchDialog> createState() => _KillSwitchDialogState();
}

class _KillSwitchDialogState extends State<_KillSwitchDialog> {
  final _domains = TextEditingController();
  final _presets = <String>{};
  bool _enabled = false;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final settings = await readKillSwitch();
      if (!mounted) return;
      setState(() {
        _enabled = settings.enabled;
        _presets.addAll(settings.presets);
        _domains.text = settings.domains.join('\n');
      });
    } catch (error) {
      if (mounted) setState(() => _error = compactError(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await saveKillSwitch(
        KillSwitchSettings(
          enabled: _enabled,
          presets: _presets,
          domains: _domains.text
              .split(RegExp(r'[\s,]+'))
              .where((item) => item.isNotEmpty)
              .toList(),
        ),
      );
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) setState(() => _error = compactError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _domains.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    final busy = _saving || _loading;
    return PopScope(
      canPop: !busy,
      child: CommonDialog(
        title: l10n.killSwitch,
        hasFields: true,
        actions: [
          TextButton(
            onPressed: busy ? null : () => Navigator.of(context).pop(),
            child: Text(l10n.cancel),
          ),
          TextButton(onPressed: busy ? null : _save, child: Text(l10n.confirm)),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Text(l10n.killSwitchDescription),
            generateSection(
              items: [
                ListItem.toggle(
                  title: Text(l10n.killSwitch),
                  value: _enabled,
                  onChanged: busy
                      ? null
                      : (value) => setState(() => _enabled = value),
                ),
              ],
            ),
            generateSection(
              items: [
                for (final (id, name) in [
                  ('codex', 'Codex'),
                  ('claude', 'Claude'),
                  ('gemini', 'Gemini'),
                  ('custom', l10n.killSwitchCustom),
                ])
                  ListItem.checkbox(
                    title: Text(name),
                    value: _presets.contains(id),
                    onChanged: busy
                        ? null
                        : (value) => setState(() {
                            if (value == true) {
                              _presets.add(id);
                            } else {
                              _presets.remove(id);
                            }
                          }),
                  ),
              ],
            ),
            if (_presets.contains('custom'))
              TextField(
                controller: _domains,
                enabled: !busy,
                minLines: 2,
                maxLines: 5,
                keyboardType: TextInputType.multiline,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: l10n.killSwitchDomains,
                  hintText: 'example.com',
                ),
              ),
            if (busy) const LinearProgressIndicator(),
            if (_error case final error?)
              Text(error, style: TextStyle(color: context.colorScheme.error)),
          ],
        ),
      ),
    );
  }
}
