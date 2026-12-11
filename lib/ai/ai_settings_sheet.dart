import 'dart:async';

import 'package:flutter/material.dart';
import 'package:deletefix_ai_feature/deletefix_ai_feature.dart'
    show ChatGptPlanAuthService;
import 'ai_storage_service.dart';

Future<void> showAiSettingsSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (BuildContext ctx) => const _AiSettingsBody(),
  );
}

class _AiSettingsBody extends StatefulWidget {
  const _AiSettingsBody();

  @override
  State<_AiSettingsBody> createState() => _AiSettingsBodyState();
}

class _AiSettingsBodyState extends State<_AiSettingsBody>
    with SingleTickerProviderStateMixin {
  late TabController _tabs;
  final AiStorageService _store = AiStorageService.instance;
  final TextEditingController _c = TextEditingController();
  final TextEditingController _budget = TextEditingController();
  int _tab = 0;
  bool _chatGptConnected = false;
  String? _chatGptEmail;
  bool _chatGptBusy = false;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this);
    _tabs.addListener(() {
      if (_tabs.indexIsChanging) return;
      setState(() => _tab = _tabs.index);
      unawaited(_loadKey());
    });
    unawaited(_loadBudget());
    unawaited(_loadKey());
    unawaited(_loadChatGpt());
  }

  Future<void> _loadBudget() async {
    final double b = await _store.getBudgetLimitUsd();
    if (!mounted) return;
    setState(() => _budget.text = b.toStringAsFixed(2));
  }

  @override
  void dispose() {
    _tabs.dispose();
    _c.dispose();
    _budget.dispose();
    super.dispose();
  }

  String _providerForTab() {
    switch (_tab) {
      case 0:
        return 'anthropic';
      case 1:
        return 'google';
      default:
        return 'openai';
    }
  }

  String _providerTitle() {
    switch (_tab) {
      case 0:
        return 'Anthropic (Claude)';
      case 1:
        return 'Google (Gemini)';
      default:
        return 'OpenAI';
    }
  }

  Future<void> _loadKey() async {
    final String? k = await _store.getApiKey(_providerForTab());
    if (!mounted) return;
    _c.text = k ?? '';
    setState(() {});
  }

  Future<void> _loadChatGpt() async {
    final ChatGptPlanAuthService auth = ChatGptPlanAuthService.instance;
    final bool connected = await auth.hasSession;
    final String? email = connected ? await auth.email : null;
    if (mounted) {
      setState(() {
        _chatGptConnected = connected;
        _chatGptEmail = email;
      });
    }
  }

  Future<void> _connectChatGpt() async {
    setState(() => _chatGptBusy = true);
    try {
      await ChatGptPlanAuthService.instance.signIn();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('ChatGPT 연결 실패: $e')));
      }
    } finally {
      if (mounted) setState(() => _chatGptBusy = false);
      await _loadChatGpt();
    }
  }

  Future<void> _disconnectChatGpt() async {
    final bool confirmed =
        await showDialog<bool>(
          context: context,
          builder: (BuildContext context) => AlertDialog(
            title: const Text('ChatGPT 연결 해제'),
            content: const Text(
              'Delete Fix의 저장된 로그인 토큰을 지우고 가능한 경우 ChatGPT에서 이 연결을 취소합니다.',
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('취소'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('연결 해제'),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed) return;
    setState(() => _chatGptBusy = true);
    try {
      await ChatGptPlanAuthService.instance.disconnect();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('로컬 연결 정보 삭제 실패: $e')));
      }
    } finally {
      if (mounted) setState(() => _chatGptBusy = false);
      await _loadChatGpt();
    }
  }

  Future<void> _saveKey() async {
    await _store.saveApiKey(_providerForTab(), _c.text.trim());
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('API 키를 저장했어요')));
  }

  Future<void> _clearKey() async {
    await _store.deleteApiKey(_providerForTab());
    _c.clear();
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _saveBudget() async {
    final double? v = double.tryParse(_budget.text.trim());
    if (v == null || v < 0) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('예산 숫자가 올바르지 않아요')));
      return;
    }
    await _store.setBudgetLimitUsd(v);
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('예산 한도: \$${v.toStringAsFixed(2)}')));
  }

  Future<void> _resetSpent() async {
    await _store.resetTotalSpent();
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('누적 사용액을 0으로 초기화했어요')));
  }

  @override
  Widget build(BuildContext context) {
    final double h = MediaQuery.sizeOf(context).height * 0.85;
    return SafeArea(
      child: SizedBox(
        height: h,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.key_rounded),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'AI API 키 · 예산',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            TabBar(
              controller: _tabs,
              onTap: (int i) {
                setState(() => _tab = i);
                unawaited(_loadKey());
              },
              tabs: const <Tab>[
                Tab(text: 'Claude'),
                Tab(text: 'Gemini'),
                Tab(text: 'OpenAI'),
              ],
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: ListView(
                  children: <Widget>[
                    Text(
                      _providerTitle(),
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _c,
                      obscureText: true,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        labelText: 'API 키',
                        hintText: '붙여 넣은 뒤 저장',
                      ),
                      maxLines: 1,
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: <Widget>[
                        FilledButton(
                          onPressed: _saveKey,
                          child: const Text('저장'),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: _clearKey,
                          child: const Text('삭제'),
                        ),
                      ],
                    ),
                    if (_tab == 2) ...<Widget>[
                      const SizedBox(height: 20),
                      const Divider(),
                      const Text(
                        'ChatGPT 플랜으로 로그인',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '로그인 후 이 채팅의 프롬프트와 사용자가 요청해 제공한 앱 목록이 OpenAI Responses API로 전송됩니다. ChatGPT 대화 기록이나 메모리는 읽지 않습니다. 토큰은 macOS 키체인에 저장됩니다.',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey.shade700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _chatGptConnected
                            ? '연결됨${_chatGptEmail?.isNotEmpty == true ? ' · $_chatGptEmail' : ''}'
                            : '연결되지 않음',
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          FilledButton.icon(
                            onPressed: _chatGptBusy ? null : _connectChatGpt,
                            icon: const Icon(Icons.login_rounded),
                            label: Text(
                              _chatGptBusy
                                  ? '연결 중…'
                                  : _chatGptConnected
                                  ? 'ChatGPT 다시 연결'
                                  : 'Continue with ChatGPT',
                            ),
                          ),
                          if (_chatGptConnected)
                            OutlinedButton(
                              onPressed: _chatGptBusy
                                  ? null
                                  : _disconnectChatGpt,
                              child: const Text('연결 해제'),
                            ),
                          TextButton(
                            onPressed: () => ChatGptPlanAuthService.instance
                                .openUsageSettings(),
                            child: const Text('사용량 관리'),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 28),
                    const Text(
                      '예산 (USD)',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '대략적인 토큰 요금을 합산해 차단합니다. 키는 macOS 키체인(또는 OS 보안 저장소)에만 저장됩니다.',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey.shade700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _budget,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        labelText: '한도 (USD)',
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: <Widget>[
                        FilledButton.tonal(
                          onPressed: _saveBudget,
                          child: const Text('예산 저장'),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: _resetSpent,
                          child: const Text('누적 사용 초기화'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    const Divider(),
                    const SizedBox(height: 12),
                    Text(
                      '한계',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: Colors.orange.shade900,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '이 앱은 원격 모델에 질문만 보냅니다. 프로젝트 파일을 자동으로 고치거나 터미널 명령을 대신 실행하지 않습니다. 제안은 항상 직접 검증하세요.',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey.shade800,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
