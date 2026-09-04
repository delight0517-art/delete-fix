import 'dart:async';
import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../desktop/app_build_identity.dart';
import '../desktop/jobs.dart';
import '../desktop/ui/safe_bottom_sheet.dart';
import 'ai_api_service.dart';
import 'ai_chat_window_launcher.dart';
import 'ai_diag_log.dart';
import 'ai_job_context.dart';
import 'ai_models.dart';
import 'ai_settings_sheet.dart';
import 'ai_storage_service.dart';
import 'project_context_reader.dart';

const String _kDeleteFixSystem = '''
You are an expert Flutter, Dart, iOS, Xcode, and CocoaPods assistant. The user runs builds from a macOS app called "Delete Fix" (reinstall / devicectl workflows).

Rules:
- Prefer short Korean replies when the user writes Korean; otherwise match their language.
- Give numbered steps and copy-paste shell commands when useful.
- You cannot edit files or run commands on the user's machine from here; they apply changes locally. Never claim you already modified their disk.
- If logs mention missing Xcode iOS platform, say they must install it in Xcode Settings → Platforms or run `xcodebuild -downloadPlatform iOS`.
- Every assistant reply in this app ends with a fixed footer showing the exact Delete Fix **version+build** that generated the answer. Tell the user they can compare that footer to the strip under the main app bar (or under this chat title) to confirm they are on the latest build.
''';

/// In-app chat using the user's API keys; history persisted ~30 days.
class AiChatScreen extends StatefulWidget {
  const AiChatScreen({
    super.key,
    this.resume,
    this.seedPrompt,
    this.seedTitle,
    this.projectRoot,
    this.autoSendSeed = false,
    this.standaloneWindow = false,
  });

  final ChatHistoryEntry? resume;
  final String? seedPrompt;
  final String? seedTitle;
  final String? projectRoot;
  final bool autoSendSeed;

  /// When `true`, this instance runs in a secondary macOS [WindowController]
  /// engine (not a full-screen route on the main window).
  final bool standaloneWindow;

  /// Open chat prefilled from a failed [Job].
  static Future<void> openForJob(
    BuildContext context,
    Job job, {
    bool attachProjectSnapshot = true,
    bool autoSend = true,
  }) async {
    final StringBuffer seed = StringBuffer()..write(_buildPromptFromJob(job));
    final String? root = inferProjectRootFromJob(job);
    if (attachProjectSnapshot && root != null) {
      seed.writeln();
      seed.writeln(await ProjectContextReader.buildSnapshot(root));
    }
    final bool hasKey = await AiStorageService.instance.hasAnyKey();
    final bool send = autoSend && hasKey;
    if (Platform.isMacOS) {
      await AiChatWindowLauncher.openSpec(
        AiChatWindowSpec(
          seedPrompt: seed.toString(),
          seedTitle: job.title,
          projectRoot: root,
          autoSendSeed: send,
        ),
      );
      return;
    }
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AiChatScreen(
          seedPrompt: seed.toString(),
          seedTitle: job.title,
          projectRoot: root,
          autoSendSeed: send,
        ),
      ),
    );
  }

  @override
  State<AiChatScreen> createState() => _AiChatScreenState();
}

String _buildPromptFromJob(Job job) {
  final List<String> tail = job.log.length <= 120
      ? List<String>.from(job.log)
      : job.log.sublist(job.log.length - 120);
  final String platform =
      '${Platform.operatingSystem} ${Platform.operatingSystemVersion}';
  final StringBuffer buf = StringBuffer()
    ..writeln('# Delete Fix 작업 — 분석 & 수정 요청')
    ..writeln()
    ..writeln('## 컨텍스트')
    ..writeln('- 작업: ${job.title}')
    ..writeln('- 대상: ${job.subtitle}')
    ..writeln('- 상태: ${job.status}')
    ..writeln('- 머신: $platform')
    ..writeln()
    ..writeln('## 콘솔 로그')
    ..writeln('```')
    ..writeln(tail.join('\n'))
    ..writeln('```')
    ..writeln()
    ..writeln('위 로그를 보고 원인과 해결 단계를 알려줘.');
  return buf.toString();
}

class _AiChatScreenState extends State<AiChatScreen> {
  final AiStorageService _store = AiStorageService.instance;
  final AiApiService _api = AiApiService.instance;
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();

  late String _sessionId;
  late String _createdIso;
  String _modelId = AiCatalog.defaultModelId;
  List<AiModelOption> _options = AiCatalog.all;
  List<ChatHistoryMessage> _msgs = <ChatHistoryMessage>[];
  double _sessionCost = 0;
  bool _loading = false;
  bool _bootDone = false;
  bool _aiLogExpanded = false;
  String _aiDiagTail = '';
  final PageStorageBucket _scrollBucket = PageStorageBucket();

  @override
  void initState() {
    super.initState();
    if (widget.resume != null) {
      final ChatHistoryEntry e = widget.resume!;
      _sessionId = e.id;
      _createdIso = e.createdAtIso;
      _modelId = e.modelId;
      _msgs = List<ChatHistoryMessage>.from(e.messages);
      _sessionCost = e.totalCostUsd;
    } else {
      _sessionId = '${DateTime.now().millisecondsSinceEpoch}';
      _createdIso = DateTime.now().toIso8601String();
    }
    unawaited(_bootstrap());
  }

  Future<void> _reloadModelCatalog({required bool initialBootstrap}) async {
    await AppBuildIdentity.instance.ensureLoaded();
    final bool ha = (await _store.getApiKey('anthropic'))?.trim().isNotEmpty ??
        false;
    final bool ho = (await _store.getApiKey('openai'))?.trim().isNotEmpty ??
        false;
    final bool hg = (await _store.getApiKey('google'))?.trim().isNotEmpty ??
        false;
    final List<AiModelOption> opts = AiCatalog.modelsForKeys(
      hasAnthropic: ha,
      hasOpenAi: ho,
      hasGoogle: hg,
    );
    String def = await _store.getDefaultModelId();
    if (opts.isEmpty) {
      def = AiCatalog.defaultModelId;
    } else if (!opts.any((AiModelOption o) => o.id == def)) {
      def = opts.first.id;
    }

    String next = _modelId;
    if (initialBootstrap) {
      if (widget.resume == null) {
        next = def;
      } else if (!opts.any((AiModelOption o) => o.id == _modelId)) {
        next = opts.isNotEmpty ? opts.first.id : def;
      }
    } else {
      if (!opts.any((AiModelOption o) => o.id == _modelId)) {
        next = opts.isNotEmpty ? opts.first.id : def;
      }
    }

    if (!mounted) return;
    setState(() {
      _options = opts;
      _modelId = next;
    });
  }

  Future<void> _bootstrap() async {
    await _reloadModelCatalog(initialBootstrap: true);
    if (widget.resume == null &&
        widget.seedPrompt != null &&
        widget.seedPrompt!.trim().isNotEmpty) {
      final String now = DateTime.now().toIso8601String();
      _msgs.add(
        ChatHistoryMessage(
          role: 'user',
          content: widget.seedPrompt!.trim(),
          timeIso: now,
        ),
      );
      await _persist();
      if (widget.autoSendSeed && mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_sendInternal(skipUserAppend: true));
        });
      }
    }

    if (!mounted) return;
    setState(() => _bootDone = true);
    final String tail = await AiDiagLog.readTail(56);
    if (mounted) setState(() => _aiDiagTail = tail);
  }

  Future<void> _reloadAiDiagTail() async {
    final String tail = await AiDiagLog.readTail(56);
    if (mounted) setState(() => _aiDiagTail = tail);
  }

  Future<void> _persist() async {
    final String now = DateTime.now().toIso8601String();
    final ChatHistoryEntry entry = ChatHistoryEntry(
      id: _sessionId,
      promptId: 'delete_fix',
      promptTitle: widget.seedTitle ??
          (widget.resume?.promptTitle ?? 'Delete Fix AI'),
      categoryLabel: widget.projectRoot,
      modelId: _modelId,
      createdAtIso: _createdIso,
      updatedAtIso: now,
      totalCostUsd: _sessionCost,
      messages: _msgs,
    );
    await _store.upsertChatHistory(entry);
  }

  List<ApiMessage> _toApiMessages() {
    final List<ApiMessage> out = <ApiMessage>[];
    for (final ChatHistoryMessage m in _msgs) {
      if (m.role == 'system') continue;
      if (m.role != 'user' && m.role != 'assistant') continue;
      out.add(ApiMessage(role: m.role, content: m.content));
    }
    return out;
  }

  Future<void> _send() => _sendInternal(skipUserAppend: false);

  Future<void> _sendInternal({required bool skipUserAppend}) async {
    if (_loading) return;
    final String text = _input.text.trim();
    if (!skipUserAppend && text.isEmpty) return;

    if (!skipUserAppend) {
      _msgs.add(
        ChatHistoryMessage(
          role: 'user',
          content: text,
          timeIso: DateTime.now().toIso8601String(),
        ),
      );
      _input.clear();
      setState(() {});
      await _persist();
    }

    setState(() => _loading = true);
    final ApiResponse r = await _api.sendMessage(
      model: _modelId,
      messages: _toApiMessages(),
      systemPrompt: _kDeleteFixSystem,
      maxTokens: 4096,
      promptTitle: widget.seedTitle ?? 'Delete Fix AI',
    );
    if (!mounted) return;

    if (r.success) {
      _sessionCost += r.costUsd;
      final String tail =
          '\n\n— tokens in:${r.inputTokens} out:${r.outputTokens} · est \$${r.costUsd.toStringAsFixed(4)}';
      _msgs.add(
        ChatHistoryMessage(
          role: 'assistant',
          content: '${r.text}$tail${AppBuildIdentity.instance.chatTurnFooter}',
          timeIso: DateTime.now().toIso8601String(),
        ),
      );
      await _store.setDefaultModelId(_modelId);
    } else {
      _msgs.add(
        ChatHistoryMessage(
          role: 'system',
          content:
              '오류: ${r.error}  ${AppBuildIdentity.instance.chatErrorStamp}',
          timeIso: DateTime.now().toIso8601String(),
        ),
      );
    }
    setState(() => _loading = false);
    await _persist();
    unawaited(_reloadAiDiagTail());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  Future<void> _attachProjectSnapshot() async {
    final String? root = widget.projectRoot;
    if (root == null || root.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('이 세션에 프로젝트 경로가 없어요')),
      );
      return;
    }
    setState(() => _loading = true);
    final String snap = await ProjectContextReader.buildSnapshot(root);
    if (!mounted) return;
    setState(() => _loading = false);
    _msgs.add(
      ChatHistoryMessage(
        role: 'user',
        content: '(프로젝트 폴더 스냅샷 첨부)\n$snap',
        timeIso: DateTime.now().toIso8601String(),
      ),
    );
    setState(() {});
    await _persist();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('스냅샷을 메시지로 추가했어요. 전송을 눌러 모델에 보내세요.')),
    );
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Widget? leading = widget.standaloneWindow
        ? IconButton(
            tooltip: '창 닫기',
            icon: const Icon(Icons.close),
            onPressed: () async {
              await _persist();
              final WindowController c =
                  await WindowController.fromCurrentEngine();
              await c.closeDeleteFixWindow();
            },
          )
        : (Navigator.of(context).canPop()
            ? IconButton(
                tooltip: '뒤로',
                icon: const Icon(Icons.arrow_back),
                onPressed: () => Navigator.of(context).pop(),
              )
            : null);

    return Scaffold(
      appBar: AppBar(
        leading: leading,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Text('Delete Fix AI'),
            Text(
              _bootDone
                  ? (widget.standaloneWindow
                      ? '별도 창 · 메인 앱과 함께 사용'
                      : '키로만 호출 · 대화는 기기에 저장(약 30일)')
                  : '불러오는 중…',
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w400,
              ),
            ),
          ],
        ),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(26),
          child: AppBuildIdentityFooter(dense: true),
        ),
        actions: <Widget>[
          IconButton(
            tooltip: 'API 설정',
            onPressed: () async {
              await showAiSettingsSheet(context);
              if (mounted) {
                await _reloadModelCatalog(initialBootstrap: false);
              }
            },
            icon: const Icon(Icons.vpn_key_rounded),
          ),
          if (_options.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: _options.any((AiModelOption o) => o.id == _modelId)
                      ? _modelId
                      : _options.first.id,
                  items: _options
                      .map(
                        (AiModelOption o) => DropdownMenuItem<String>(
                          value: o.id,
                          child: Text(
                            o.label,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: _loading
                      ? null
                      : (String? v) {
                          if (v == null) return;
                          setState(() => _modelId = v);
                        },
                ),
              ),
            ),
          IconButton(
            tooltip: '프로젝트 스냅샷 첨부',
            onPressed: _loading ? null : _attachProjectSnapshot,
            icon: const Icon(Icons.folder_open_rounded),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          if (_bootDone)
            DeleteFixCollapsibleCard(
              expanded: _aiLogExpanded,
              onToggle: () =>
                  setState(() => _aiLogExpanded = !_aiLogExpanded),
              leading: const Icon(Icons.receipt_long_rounded, size: 18),
              title: Text(
                _aiDiagTail.trim().isEmpty
                    ? 'AI 통신 로그 (아직 없음 — 전송하면 쌓입니다)'
                    : 'AI 통신 로그 (이 기기, ~/Library/Logs/Delete Fix/ai.log)',
                style:
                    const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                '상단 「미해결 복사」번들에도 ai.log 꼬리가 포함됩니다.',
                style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
              ),
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: _aiDiagTail.trim().isEmpty
                      ? Text(
                          'API 요청·성공·거부만 기록합니다. 키와 전체 프롬프트는 저장하지 않아요.',
                          style: TextStyle(
                              fontSize: 12, color: Colors.grey.shade800),
                        )
                      : SelectableText(
                          _aiDiagTail,
                          style: TextStyle(
                            fontSize: 11,
                            height: 1.25,
                            color: Colors.grey.shade900,
                          ),
                        ),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: _aiDiagTail.trim().isEmpty
                        ? null
                        : () async {
                            await Clipboard.setData(
                              ClipboardData(text: _aiDiagTail),
                            );
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('AI 통신 로그 꼬리를 복사했어요.'),
                                behavior: SnackBarBehavior.floating,
                              ),
                            );
                          },
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    label: const Text('보이는 부분 복사'),
                  ),
                ),
              ],
            ),
          Expanded(
            child: PageStorage(
              bucket: _scrollBucket,
              child: ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.all(12),
              itemCount: _msgs.length + (_loading ? 1 : 0),
              itemBuilder: (BuildContext _, int i) {
                if (i == _msgs.length && _loading) {
                  return const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                final ChatHistoryMessage m = _msgs[i];
                final bool user = m.role == 'user';
                final bool err = m.role == 'system';
                return Align(
                  alignment:
                      user ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(12),
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.sizeOf(context).width * 0.92,
                    ),
                    decoration: BoxDecoration(
                      color: err
                          ? Colors.red.shade50
                          : (user
                              ? Colors.lightBlue.shade100
                              : Colors.grey.shade200),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: SelectableText(
                      m.content,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.35,
                        color: err ? Colors.red.shade900 : Colors.black87,
                      ),
                    ),
                  ),
                );
              },
            ),
            ),
          ),
          if (_bootDone && _options.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Card(
                color: Colors.amber.shade50,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: Colors.amber.shade200),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Icon(
                            Icons.vpn_key_off_rounded,
                            color: Colors.amber.shade900,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'API 키가 없어요',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 15,
                                color: Colors.amber.shade900,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Anthropic / OpenAI / Google 중 하나 이상의 키를 저장하면 '
                        '이 창에서 바로 질문할 수 있어요. 아래 버튼은 이 창 위에 '
                        '설정 시트만 엽니다 — 메인 Delete Fix 화면은 그대로입니다.',
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.35,
                          color: Colors.grey.shade900,
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: () async {
                          await showAiSettingsSheet(context);
                          if (mounted) {
                            await _reloadModelCatalog(initialBootstrap: false);
                          }
                        },
                        icon: const Icon(Icons.settings_rounded),
                        label: const Text('API 설정 열기'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _input,
                    minLines: 1,
                    maxLines: 6,
                    decoration: const InputDecoration(
                      hintText: '메시지 입력…',
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => unawaited(_send()),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: (_loading || _options.isEmpty) ? null : _send,
                  child: const Text('전송'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
