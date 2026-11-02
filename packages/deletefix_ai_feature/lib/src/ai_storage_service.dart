import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ai_models.dart';

/// Keys in secure storage; history / usage / budget in SharedPreferences.
class AiStorageService {
  AiStorageService._();
  static final AiStorageService instance = AiStorageService._();

  static const FlutterSecureStorage _secure = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
    mOptions: MacOsOptions(),
  );

  static const String _kHistory = 'df_ai_chat_history_v1';
  static const String _kUsage = 'df_ai_usage_records_v1';
  static const String _kBudget = 'df_ai_budget_limit_usd';
  static const String _kTotalSpent = 'df_ai_total_spent_usd';
  static const String _kDefaultModel = 'df_ai_default_model_v1';

  static const Duration historyRetention = Duration(days: 30);

  Future<void> saveApiKey(String provider, String key) =>
      _secure.write(key: 'apikey_$provider', value: key);

  Future<String?> getApiKey(String provider) =>
      _secure.read(key: 'apikey_$provider');

  Future<void> deleteApiKey(String provider) =>
      _secure.delete(key: 'apikey_$provider');

  Future<bool> hasAnyKey() async {
    for (final String p in <String>['anthropic', 'openai', 'google']) {
      final String? v = await getApiKey(p);
      if (v != null && v.trim().isNotEmpty) return true;
    }
    return false;
  }

  Future<double> getBudgetLimitUsd() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    return p.getDouble(_kBudget) ?? 50.0;
  }

  Future<void> setBudgetLimitUsd(double v) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    await p.setDouble(_kBudget, v);
  }

  Future<double> getTotalSpentUsd() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    return p.getDouble(_kTotalSpent) ?? 0;
  }

  Future<bool> isBudgetExceeded() async {
    final double spent = await getTotalSpentUsd();
    final double cap = await getBudgetLimitUsd();
    return spent >= cap;
  }

  Future<void> _addSpent(double delta) async {
    if (delta <= 0) return;
    final SharedPreferences p = await SharedPreferences.getInstance();
    final double cur = p.getDouble(_kTotalSpent) ?? 0;
    await p.setDouble(_kTotalSpent, cur + delta);
  }

  Future<String> getDefaultModelId() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    return p.getString(_kDefaultModel) ?? AiCatalog.defaultModelId;
  }

  Future<void> setDefaultModelId(String id) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    await p.setString(_kDefaultModel, id);
  }

  Future<void> resetTotalSpent() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    await p.setDouble(_kTotalSpent, 0);
  }

  Future<List<ChatHistoryEntry>> loadChatHistory() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    final String? raw = p.getString(_kHistory);
    if (raw == null || raw.isEmpty) return <ChatHistoryEntry>[];
    try {
      final List<dynamic> list = jsonDecode(raw) as List<dynamic>;
      final List<ChatHistoryEntry> entries = list
          .map(
            (dynamic e) => ChatHistoryEntry.fromJson(e as Map<String, dynamic>),
          )
          .toList();
      final List<ChatHistoryEntry> pruned = _pruneHistory(entries);
      if (pruned.length != entries.length) {
        await saveChatHistory(pruned);
      }
      pruned.sort(
        (ChatHistoryEntry a, ChatHistoryEntry b) =>
            b.updatedAtIso.compareTo(a.updatedAtIso),
      );
      return pruned;
    } catch (_) {
      return <ChatHistoryEntry>[];
    }
  }

  List<ChatHistoryEntry> _pruneHistory(List<ChatHistoryEntry> items) {
    final DateTime cutoff = DateTime.now().subtract(historyRetention);
    return items.where((ChatHistoryEntry e) {
      final DateTime? t = DateTime.tryParse(e.updatedAtIso);
      return t != null && !t.isBefore(cutoff);
    }).toList();
  }

  Future<void> saveChatHistory(List<ChatHistoryEntry> items) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    final List<ChatHistoryEntry> pruned = _pruneHistory(items);
    pruned.sort(
      (ChatHistoryEntry a, ChatHistoryEntry b) =>
          b.updatedAtIso.compareTo(a.updatedAtIso),
    );
    await p.setString(
      _kHistory,
      jsonEncode(pruned.map((ChatHistoryEntry e) => e.toJson()).toList()),
    );
  }

  Future<void> upsertChatHistory(ChatHistoryEntry entry) async {
    final List<ChatHistoryEntry> cur = await loadChatHistory();
    final int i = cur.indexWhere((ChatHistoryEntry e) => e.id == entry.id);
    if (i >= 0) {
      cur[i] = entry;
    } else {
      cur.insert(0, entry);
    }
    await saveChatHistory(cur);
  }

  Future<void> deleteChatHistory(String id) async {
    final List<ChatHistoryEntry> cur = await loadChatHistory();
    cur.removeWhere((ChatHistoryEntry e) => e.id == id);
    await saveChatHistory(cur);
  }

  Future<void> addUsageRecord(UsageRecord r) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    List<UsageRecord> list = await _loadUsageRaw(p);
    list.insert(0, r);
    final DateTime cutoff = DateTime.now().subtract(historyRetention);
    list = list.where((UsageRecord u) {
      final DateTime? t = DateTime.tryParse(u.timeIso);
      return t != null && !t.isBefore(cutoff);
    }).toList();
    if (list.length > 500) list = list.sublist(0, 500);
    await p.setString(
      _kUsage,
      jsonEncode(list.map((UsageRecord u) => u.toJson()).toList()),
    );
    await _addSpent(r.costUsd);
  }

  Future<List<UsageRecord>> _loadUsageRaw(SharedPreferences p) async {
    final String? raw = p.getString(_kUsage);
    if (raw == null || raw.isEmpty) return <UsageRecord>[];
    try {
      final List<dynamic> list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((dynamic e) => UsageRecord.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return <UsageRecord>[];
    }
  }

  Future<List<UsageRecord>> loadUsageRecords() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    return _loadUsageRaw(p);
  }
}
