import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'launcher_ipc.dart';
import 'only_chat_job_repair_launcher.dart';

class OnlyChatJobRepairWindow extends StatefulWidget {
  const OnlyChatJobRepairWindow({super.key, required this.spec});

  final OnlyChatJobRepairWindowSpec spec;

  @override
  State<OnlyChatJobRepairWindow> createState() =>
      _OnlyChatJobRepairWindowState();
}

class _OnlyChatRepairMessage {
  const _OnlyChatRepairMessage(this.role, this.text);

  final String role;
  final String text;
}

class _OnlyChatJobRepairWindowState extends State<OnlyChatJobRepairWindow> {
  static final Uri _turnUri = Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: 8899,
    path: '/api/turn',
  );
  static final Uri _approvalUri = Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: 8899,
    path: '/api/tool-approval',
  );

  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final List<_OnlyChatRepairMessage> _messages = <_OnlyChatRepairMessage>[];
  final Set<String> _successfulEdits = <String>{};
  http.Client? _activeClient;
  String _sessionId = 'session_${DateTime.now().microsecondsSinceEpoch}';
  bool _hasInternalSessionId = false;
  bool _running = false;
  bool _retryRequested = false;
  String _status = 'Only Chat에 실패 로그를 전달합니다.';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_sendText(widget.spec.initialPrompt));
    });
  }

  @override
  void dispose() {
    _activeClient?.close();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _addMessage(String role, String text) {
    if (!mounted || text.trim().isEmpty) return;
    setState(() => _messages.add(_OnlyChatRepairMessage(role, text.trim())));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  Future<void> _sendFromInput() async {
    final String text = _input.text.trim();
    if (_running || text.isEmpty) return;
    _input.clear();
    await _sendText(text);
  }

  Future<void> _sendText(String text) async {
    if (_running || !mounted) return;
    setState(() {
      _running = true;
      _status = 'Only Chat 작업 진행 중 · 파일 읽기/수정은 지정 프로젝트 안으로 제한';
      _messages.add(_OnlyChatRepairMessage('user', text));
      _messages.add(const _OnlyChatRepairMessage('assistant', ''));
    });
    final int assistantIndex = _messages.length - 1;
    final http.Client client = http.Client();
    _activeClient = client;
    bool turnComplete = false;
    bool streamDone = false;
    try {
      final http.Request request = http.Request('POST', _turnUri)
        ..headers.addAll(<String, String>{
          HttpHeaders.acceptHeader: 'text/event-stream',
          HttpHeaders.contentTypeHeader: 'application/json; charset=utf-8',
          HttpHeaders.hostHeader: '127.0.0.1:8899',
        })
        ..followRedirects = false
        ..body = jsonEncode(<String, Object?>{
          'prompt': text,
          'workspaceDir': widget.spec.projectRoot,
          'workspaceWriteApproval': true,
          'sessionId': _sessionId,
          'modelSelection': 'auto',
          'reasoningEffort': 'medium',
          'toolProfile': 'file-edit',
          'fullAccess': false,
          'managerMode': false,
        });
      final http.StreamedResponse response = await client
          .send(request)
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != HttpStatus.ok) {
        throw StateError('Only Chat 요청 거부 · HTTP ${response.statusCode}');
      }
      await for (final String line
          in response.stream
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .timeout(const Duration(minutes: 8))) {
        if (!line.startsWith('data:')) continue;
        final String payload = line.substring(5).trimLeft();
        if (payload == '[DONE]') {
          streamDone = true;
          continue;
        }
        final Object? decoded;
        try {
          decoded = jsonDecode(payload);
        } on FormatException {
          throw StateError('Only Chat에서 읽을 수 없는 진행 메시지를 받았습니다.');
        }
        if (decoded is! Map<String, dynamic>) continue;
        switch (decoded['type']) {
          case 'session_started':
            final String? serverSession = decoded['sessionId'] as String?;
            if (serverSession != null && serverSession.isNotEmpty) {
              _sessionId = serverSession;
              _hasInternalSessionId = true;
            }
          case 'tier_resolved':
            final Map<String, dynamic>? tier =
                decoded['tier'] as Map<String, dynamic>?;
            final String model = tier?['model'] as String? ?? '자동 라우팅';
            if (mounted) setState(() => _status = 'Only Chat 응답 중 · $model');
          case 'message_delta':
            final String? delta = decoded['delta'] as String?;
            if (delta != null && mounted) {
              setState(() {
                final _OnlyChatRepairMessage current =
                    _messages[assistantIndex];
                _messages[assistantIndex] = _OnlyChatRepairMessage(
                  'assistant',
                  '${current.text}$delta',
                );
              });
            }
          case 'tool_start':
            final Map<String, dynamic>? call =
                decoded['call'] as Map<String, dynamic>?;
            final String name = call?['name'] as String? ?? '도구';
            final Map<String, dynamic> args =
                call?['args'] as Map<String, dynamic>? ?? <String, dynamic>{};
            _addMessage('progress', '$name 실행 중 · ${_summarizeArgs(args)}');
          case 'tool_output':
            _addMessage('progress', '파일 도구 결과를 받았습니다.');
          case 'tool_end':
            final Map<String, dynamic>? end =
                decoded['result'] as Map<String, dynamic>?;
            final Map<String, dynamic>? call =
                end?['call'] as Map<String, dynamic>?;
            final String name = call?['name'] as String? ?? '';
            final Object? result = end?['result'];
            final bool failed =
                result is Map<String, dynamic> &&
                (result['error'] != null || result['blocked'] == true);
            if (name == 'edit_file') {
              final Map<String, dynamic> args =
                  call?['args'] as Map<String, dynamic>? ?? <String, dynamic>{};
              final String? filePath =
                  (args['path'] ?? args['filePath']) as String?;
              if (filePath != null) {
                final bool modified =
                    result is Map<String, dynamic> &&
                    result['modified'] == true;
                if (failed || !modified) {
                  _successfulEdits.remove(filePath);
                } else {
                  // Only the explicit modified=true result proves a source
                  // change. Merely completing or mentioning edit_file is not
                  // enough to start another build/install attempt.
                  _successfulEdits.add(filePath);
                }
              }
            }
            _addMessage(
              'progress',
              failed ? '$name 실패 · Only Chat 결과를 확인하세요.' : '$name 완료',
            );
          case 'tool_approval_required':
            final String name = decoded['name'] as String? ?? '';
            final String requestId = decoded['requestId'] as String? ?? '';
            final String sessionId = decoded['sessionId'] as String? ?? '';
            if (sessionId.isNotEmpty) {
              _sessionId = sessionId;
              _hasInternalSessionId = true;
            }
            if (name == 'read_file' || name == 'edit_file') {
              await _decideTool(requestId, sessionId, 'approve');
              _addMessage('progress', '$name 허용 · 현재 프로젝트 안의 파일만 처리');
            } else {
              await _decideTool(requestId, sessionId, 'reject');
              _addMessage('progress', '$name 거부 · 파일 읽기/수정 외 도구는 실행하지 않음');
            }
          case 'turn_complete':
            turnComplete = true;
          case 'error':
            final String category =
                decoded['category'] as String? ?? 'provider_failure';
            throw StateError('Only Chat 응답 실패 · $category');
        }
      }
      if (!turnComplete || !streamDone) {
        throw StateError('Only Chat 응답이 완료되지 않았습니다. 자동 재시도하지 않았습니다.');
      }
      if (!_hasInternalSessionId) {
        throw StateError('Only Chat 작업 세션을 확인하지 못해 후속 대화를 시작하지 않았습니다.');
      }
      if (_successfulEdits.isNotEmpty && !_retryRequested) {
        _retryRequested = true;
        if (mounted) {
          setState(
            () => _status = '수정 도구가 파일을 변경했습니다 · Delete Fix 재빌드/설치를 요청합니다.',
          );
        }
        final bool accepted = await LauncherIpcClient.instance.retryFailedJob(
          widget.spec.jobId,
        );
        _addMessage(
          'progress',
          accepted
              ? 'Delete Fix가 새 빌드·설치 작업을 받았습니다. 진행과 결과는 기본 작업 창에서 확인할 수 있어요.'
              : '수정은 적용됐지만 원래 실패 작업을 찾지 못해 자동 재빌드를 요청하지 못했습니다.',
        );
      }
      if (mounted) setState(() => _status = '응답 완료 · 아래 입력창에서 계속 대화할 수 있습니다.');
    } catch (error) {
      _addMessage('progress', '실패: $error');
      if (mounted) {
        setState(() => _status = '요청이 실패했습니다 · 같은 요청을 자동 반복하지 않았습니다.');
      }
    } finally {
      client.close();
      if (identical(_activeClient, client)) _activeClient = null;
      if (mounted) setState(() => _running = false);
    }
  }

  String _summarizeArgs(Map<String, dynamic> args) {
    final Object? raw = args['path'] ?? args['filePath'];
    if (raw is String && raw.isNotEmpty) return raw;
    return '프로젝트 파일';
  }

  Future<void> _decideTool(
    String requestId,
    String sessionId,
    String decision,
  ) async {
    if (requestId.isEmpty || sessionId.isEmpty) {
      throw StateError('도구 승인 식별자를 확인하지 못해 요청을 중단했습니다.');
    }
    final http.Response response = await http
        .post(
          _approvalUri,
          headers: <String, String>{
            HttpHeaders.contentTypeHeader: 'application/json; charset=utf-8',
          },
          body: jsonEncode(<String, String>{
            'requestId': requestId,
            'sessionId': sessionId,
            'decision': decision,
          }),
        )
        .timeout(const Duration(seconds: 8));
    if (response.statusCode != HttpStatus.ok) {
      throw StateError('Only Chat 도구 승인이 만료되었거나 거부됐습니다.');
    }
  }

  Future<void> _closeWindow() async {
    final WindowController controller =
        await WindowController.fromCurrentEngine();
    await controller.closeOnlyChatJobRepairWindow();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: '작업 채팅 닫기',
          onPressed: _closeWindow,
          icon: const Icon(Icons.close),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Only Chat · ${widget.spec.jobTitle}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              _status,
              style: Theme.of(context).textTheme.labelSmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
      body: Column(
        children: <Widget>[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            color: Colors.teal.withValues(alpha: 0.08),
            child: Text(
              '작업공간: ${widget.spec.projectRoot} · 파일 읽기/수정만 허용 · 명령 실행과 기존 변경 되돌리기는 차단',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ),
          Expanded(
            child: ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.all(14),
              itemCount: _messages.length,
              itemBuilder: (BuildContext context, int index) {
                final _OnlyChatRepairMessage message = _messages[index];
                if (message.text.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 10),
                    child: LinearProgressIndicator(),
                  );
                }
                final bool progress = message.role == 'progress';
                final bool user = message.role == 'user';
                return Align(
                  alignment: progress
                      ? Alignment.centerLeft
                      : user
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 680),
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: EdgeInsets.symmetric(
                      horizontal: progress ? 10 : 13,
                      vertical: progress ? 7 : 10,
                    ),
                    decoration: BoxDecoration(
                      color: progress
                          ? Colors.blueGrey.shade50
                          : user
                          ? Theme.of(context).colorScheme.primaryContainer
                          : Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.blueGrey.shade100),
                    ),
                    child: SelectableText(
                      message.text,
                      style: TextStyle(fontSize: progress ? 12 : 14),
                    ),
                  ),
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _input,
                      minLines: 1,
                      maxLines: 5,
                      onSubmitted: (_) => unawaited(_sendFromInput()),
                      decoration: const InputDecoration(
                        hintText: '진행 중에도 입력할 수 있어요. 응답이 끝나면 전송됩니다.',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    tooltip: 'Only Chat에 보내기',
                    onPressed: _running ? null : _sendFromInput,
                    icon: const Icon(Icons.send_rounded),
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
