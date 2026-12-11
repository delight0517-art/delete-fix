import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

@immutable
class GlobalErrorReport {
  const GlobalErrorReport({
    required this.id,
    required this.title,
    required this.message,
  });

  final String id;
  final String title;
  final String message;
}

/// Shows a persistent recovery entry point when a live uncaught error is
/// recorded. The full diagnostic stays in the existing failure log sheet.
class GlobalErrorDebuggerBanner extends StatefulWidget {
  const GlobalErrorDebuggerBanner({
    super.key,
    required this.report,
    required this.messengerKey,
    required this.onOpenRecovery,
    required this.child,
  });

  final ValueListenable<GlobalErrorReport?> report;
  final GlobalKey<ScaffoldMessengerState> messengerKey;
  final VoidCallback onOpenRecovery;
  final Widget child;

  @override
  State<GlobalErrorDebuggerBanner> createState() =>
      _GlobalErrorDebuggerBannerState();
}

class _GlobalErrorDebuggerBannerState extends State<GlobalErrorDebuggerBanner> {
  String? _shownReportId;
  int _messengerAttempts = 0;

  @override
  void initState() {
    super.initState();
    widget.report.addListener(_onReportChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _showLatestReport());
  }

  @override
  void didUpdateWidget(covariant GlobalErrorDebuggerBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.report != widget.report) {
      oldWidget.report.removeListener(_onReportChanged);
      widget.report.addListener(_onReportChanged);
      WidgetsBinding.instance.addPostFrameCallback((_) => _showLatestReport());
    }
  }

  void _onReportChanged() {
    _messengerAttempts = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) => _showLatestReport());
  }

  void _showLatestReport() {
    if (!mounted) return;
    final GlobalErrorReport? report = widget.report.value;
    if (report == null || report.id == _shownReportId) return;
    final ScaffoldMessengerState? messenger = widget.messengerKey.currentState;
    if (messenger == null) {
      if (_messengerAttempts++ < 8) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _showLatestReport(),
        );
      }
      return;
    }
    _messengerAttempts = 0;
    _shownReportId = report.id;
    messenger.showMaterialBanner(
      MaterialBanner(
        leading: Icon(Icons.error_outline_rounded, color: Colors.red.shade700),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[Text(report.title), Text(report.message)],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () {
              messenger.hideCurrentMaterialBanner();
              widget.onOpenRecovery();
            },
            child: const Text('복구 화면 열기'),
          ),
          TextButton(
            onPressed: messenger.hideCurrentMaterialBanner,
            child: const Text('닫기'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    widget.report.removeListener(_onReportChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
