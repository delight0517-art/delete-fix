import 'dart:convert';
import 'dart:io';

class AutoDebugModelPrefs {
  const AutoDebugModelPrefs({
    this.primaryModel = defaultPrimaryModel,
    this.primaryEffort = 'medium',
    this.fallbackModel = defaultFallbackModel,
  });

  static const String defaultPrimaryModel = 'gpt-6-luna';
  static const String defaultFallbackModel = 'gemini-4-hydrogen-medium';
  static const List<String> primaryModels = <String>[
    'gpt-6-luna',
    'gpt-6-sol',
    'gpt-6-astra',
  ];
  static const List<String> fallbackModels = <String>[
    'gemini-4-hydrogen-medium',
    'gemini-4-hydrogen-high',
    'gemini-pro-orchestrator-neon',
  ];

  final String primaryModel;
  final String primaryEffort;
  final String fallbackModel;

  static File get _file {
    final String home = Platform.environment['HOME'] ?? '';
    return File(
      '$home/Library/Application Support/Delete Fix/auto_debug_models.json',
    );
  }

  static Future<AutoDebugModelPrefs> load() async {
    try {
      final Object? decoded = jsonDecode(await _file.readAsString());
      if (decoded is Map<String, dynamic>) {
        final String primary = decoded['primaryModel'] is String
            ? decoded['primaryModel'] as String
            : '';
        final String effort = decoded['primaryEffort'] is String
            ? decoded['primaryEffort'] as String
            : '';
        final String fallback = decoded['fallbackModel'] is String
            ? decoded['fallbackModel'] as String
            : '';
        return AutoDebugModelPrefs(
          primaryModel: primaryModels.contains(primary)
              ? primary
              : defaultPrimaryModel,
          primaryEffort: effort == 'low' || effort == 'high'
              ? effort
              : 'medium',
          fallbackModel: fallbackModels.contains(fallback)
              ? fallback
              : defaultFallbackModel,
        );
      }
    } on FormatException {
      // Keep the safe defaults when the shared settings file is malformed.
    } on FileSystemException {
      // The first run has no file yet.
    }
    return const AutoDebugModelPrefs();
  }

  static Future<void> save(AutoDebugModelPrefs prefs) async {
    if (!primaryModels.contains(prefs.primaryModel) ||
        !fallbackModels.contains(prefs.fallbackModel) ||
        !<String>{'low', 'medium', 'high'}.contains(prefs.primaryEffort)) {
      throw ArgumentError('Unsupported automatic-debug model selection');
    }
    final File file = _file;
    await file.parent.create(recursive: true);
    final File temp = File('${file.path}.tmp');
    await temp.writeAsString(
      '${const JsonEncoder.withIndent('  ').convert(<String, String>{'primaryModel': prefs.primaryModel, 'primaryEffort': prefs.primaryEffort, 'fallbackModel': prefs.fallbackModel})}\n',
      flush: true,
    );
    await temp.rename(file.path);
  }
}
