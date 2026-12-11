import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import 'error_actions.dart';

/// Decodes a **base64-wrapped JSON backup** (e.g. MemoSquare `MemoBackupCode`)
/// or plain JSON / arbitrary text, then saves UTF-8 to a user-chosen path.
Future<void> showBackupCodePasteDialog(BuildContext context) async {
  await showDialog<void>(
    context: context,
    builder: (BuildContext ctx) => const _BackupCodePasteDialog(),
  );
}

class _BackupCodePasteDialog extends StatefulWidget {
  const _BackupCodePasteDialog();

  @override
  State<_BackupCodePasteDialog> createState() => _BackupCodePasteDialogState();
}

class _BackupCodePasteDialogState extends State<_BackupCodePasteDialog> {
  final TextEditingController _input = TextEditingController();
  bool _busy = false;
  String? _previewError;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _previewError = null;
    });
    try {
      final String normalized =
          _input.text.replaceAll(RegExp(r'\s+'), '').trim();
      if (normalized.isEmpty) {
        setState(() => _previewError = '내용이 비어 있어요.');
        return;
      }
      String decoded;
      try {
        final List<int> bytes = base64Decode(normalized);
        decoded = utf8.decode(bytes);
      } on FormatException {
        decoded = _input.text.trim();
      }
      String out;
      String ext;
      try {
        out = _tryPrettyJson(decoded);
        ext = 'json';
      } catch (_) {
        out = decoded;
        ext = 'txt';
      }
      if (!context.mounted) return;
      final String? dir = await FixShortcuts.pickFolder(
        prompt: '저장할 폴더를 선택하세요',
      );
      if (dir == null || !context.mounted) return;
      final String d = dir.replaceAll(RegExp(r'/+$'), '');
      final String path = '$d/deletefix_decoded_backup.$ext';
      final File f = File(path);
      await f.writeAsString(out, flush: true);
      await FixShortcuts.revealInFinder(path);
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('저장했어요: $path'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      setState(() => _previewError = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _tryPrettyJson(String raw) {
    final dynamic decoded = jsonDecode(raw);
    return const JsonEncoder.withIndent('  ').convert(decoded);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('백업 코드 / JSON 붙여넣기'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                '앱에서 복사한 base64 백업 문자열이나, 그대로의 JSON을 붙여 넣으세요. '
                'MemoSquare처럼 보내기로 base64만 복사한 경우에도 디코드해 '
                '`deletefix_decoded_backup.json`(또는 JSON이 아니면 `.txt`)으로 저장합니다.',
                style: TextStyle(fontSize: 13, color: Colors.grey.shade800),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _input,
                maxLines: 10,
                minLines: 6,
                decoration: InputDecoration(
                  hintText: '여기에 붙여넣기…',
                  filled: true,
                  fillColor: Colors.grey.shade50,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                style: const TextStyle(fontFamily: 'Menlo', fontSize: 11),
              ),
              if (_previewError != null) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  _previewError!,
                  style: TextStyle(color: Colors.red.shade800, fontSize: 12),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('닫기'),
        ),
        FilledButton.icon(
          onPressed: _busy ? null : _save,
          icon: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.save_alt_rounded, size: 18),
          label: const Text('저장…'),
        ),
      ],
    );
  }
}
