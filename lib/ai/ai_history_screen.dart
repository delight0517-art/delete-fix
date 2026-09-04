import 'dart:async';

import 'package:flutter/material.dart';

import 'ai_chat_screen.dart';
import 'ai_models.dart';
import 'ai_storage_service.dart';
import '../desktop/app_build_identity.dart';

/// Lists persisted sessions (30-day prune in storage).
class AiHistoryScreen extends StatefulWidget {
  const AiHistoryScreen({super.key});

  @override
  State<AiHistoryScreen> createState() => _AiHistoryScreenState();
}

class _AiHistoryScreenState extends State<AiHistoryScreen> {
  final AiStorageService _store = AiStorageService.instance;
  List<ChatHistoryEntry> _items = <ChatHistoryEntry>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(AppBuildIdentity.instance.ensureLoaded());
    unawaited(_reload());
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    final List<ChatHistoryEntry> list = await _store.loadChatHistory();
    if (!mounted) return;
    setState(() {
      _items = list;
      _loading = false;
    });
  }

  Future<void> _delete(ChatHistoryEntry e) async {
    await _store.deleteChatHistory(e.id);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI 대화 기록'),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(26),
          child: AppBuildIdentityFooter(dense: true),
        ),
        actions: <Widget>[
          IconButton(
            onPressed: _reload,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
              ? Center(
                  child: Text(
                    '저장된 대화가 없어요.\n작업 로그에서 「앱에서 AI와 해결」을 누르거나\n메뉴의 AI 채팅을 열어보세요.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.grey.shade700),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: _items.length,
                  separatorBuilder: (BuildContext _, int index) =>
                      const SizedBox(height: 6),
                  itemBuilder: (BuildContext _, int i) {
                    final ChatHistoryEntry e = _items[i];
                    return Card(
                      child: ListTile(
                        title: Text(
                          e.promptTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${e.modelId} · ${e.messages.length}메시지 · \$${e.totalCostUsd.toStringAsFixed(4)}\n${e.updatedAtIso}',
                          maxLines: 3,
                          style: const TextStyle(fontSize: 11),
                        ),
                        isThreeLine: true,
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => AiChatScreen(resume: e),
                            ),
                          );
                        },
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline_rounded),
                          onPressed: () => _delete(e),
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}
