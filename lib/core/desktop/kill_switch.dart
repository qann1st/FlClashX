import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/common/system.dart';
import 'package:fl_clash/core/desktop/helper_client.dart';
import 'package:fl_clash/enum/enum.dart';

const killSwitchPresets = ['codex', 'claude', 'gemini', 'custom'];

final class KillSwitchSettings {
  const KillSwitchSettings({
    this.enabled = false,
    this.presets = const {},
    this.domains = const [],
  });

  factory KillSwitchSettings.fromJson(Map<String, Object?> json) {
    return KillSwitchSettings(
      enabled: json['enabled'] as bool,
      presets: {
        for (final preset in killSwitchPresets)
          if (json[preset] as bool) preset,
      },
      domains: (json['domains'] as List<Object?>).cast<String>(),
    );
  }

  final bool enabled;
  final Set<String> presets;
  final List<String> domains;

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    for (final preset in killSwitchPresets) preset: presets.contains(preset),
    'domains': domains,
  };
}

Future<KillSwitchSettings> readKillSwitch() async {
  if (system.isMacOS) {
    return _macResult(
      await Process.run(appPath.helperPath, ['kill-switch-status']),
    );
  }
  final state = await helperClient.readiness(
    timeout: const Duration(seconds: 2),
  );
  if (state == HelperReadiness.notReady) return const KillSwitchSettings();
  if (state != HelperReadiness.ready) throw StateError(state.name);
  return KillSwitchSettings.fromJson(await helperClient.getKillSwitch());
}

Future<void> saveKillSwitch(KillSwitchSettings settings) async {
  if (system.isMacOS) {
    _macResult(
      await Process.run('/usr/bin/osascript', [
        '-e',
        'on run argv',
        '-e',
        'set cmd to quoted form of (item 1 of argv) & " kill-switch-set " & quoted form of (item 2 of argv)',
        '-e',
        'do shell script cmd with administrator privileges',
        '-e',
        'end run',
        appPath.helperPath,
        jsonEncode(settings.toJson()),
      ]),
    );
    return;
  }
  if (await system.authorizeCore() == AuthorizeCode.error) {
    throw StateError('The privileged Helper is unavailable');
  }
  await helperClient.setKillSwitch(settings.toJson());
}

KillSwitchSettings _macResult(ProcessResult result) {
  if (result.exitCode != 0) {
    throw StateError(result.stderr.toString().trim());
  }
  return KillSwitchSettings.fromJson(
    jsonDecode(result.stdout as String) as Map<String, Object?>,
  );
}
