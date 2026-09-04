/// DTOs and persistence models for Delete Fix in-app AI chat (user-supplied keys).

class ApiMessage {
  const ApiMessage({required this.role, required this.content});
  final String role; // user | assistant
  final String content;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'role': role,
        'content': content,
      };

  static ApiMessage fromJson(Map<String, dynamic> j) => ApiMessage(
        role: j['role'] as String? ?? 'user',
        content: j['content'] as String? ?? '',
      );
}

class ApiResponse {
  const ApiResponse({
    required this.text,
    required this.inputTokens,
    required this.outputTokens,
    required this.costUsd,
    required this.model,
    this.success = true,
    this.error,
  });

  final String text;
  final int inputTokens;
  final int outputTokens;
  final double costUsd;
  final String model;
  final bool success;
  final String? error;

  factory ApiResponse.error(String message) => ApiResponse(
        text: '',
        inputTokens: 0,
        outputTokens: 0,
        costUsd: 0,
        model: '',
        success: false,
        error: message,
      );
}

class ChatHistoryMessage {
  const ChatHistoryMessage({
    required this.role,
    required this.content,
    required this.timeIso,
  });

  final String role; // user | assistant | system
  final String content;
  final String timeIso;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'role': role,
        'content': content,
        'timeIso': timeIso,
      };

  static ChatHistoryMessage fromJson(Map<String, dynamic> j) =>
      ChatHistoryMessage(
        role: j['role'] as String? ?? 'user',
        content: j['content'] as String? ?? '',
        timeIso: j['timeIso'] as String? ?? '',
      );
}

class ChatHistoryEntry {
  const ChatHistoryEntry({
    required this.id,
    required this.promptId,
    required this.promptTitle,
    required this.modelId,
    required this.createdAtIso,
    required this.updatedAtIso,
    required this.totalCostUsd,
    required this.messages,
    this.categoryLabel,
  });

  final String id;
  final String promptId;
  final String promptTitle;
  final String? categoryLabel;
  final String modelId;
  final String createdAtIso;
  final String updatedAtIso;
  final double totalCostUsd;
  final List<ChatHistoryMessage> messages;

  ChatHistoryEntry copyWith({
    String? updatedAtIso,
    double? totalCostUsd,
    List<ChatHistoryMessage>? messages,
  }) =>
      ChatHistoryEntry(
        id: id,
        promptId: promptId,
        promptTitle: promptTitle,
        modelId: modelId,
        createdAtIso: createdAtIso,
        updatedAtIso: updatedAtIso ?? this.updatedAtIso,
        totalCostUsd: totalCostUsd ?? this.totalCostUsd,
        messages: messages ?? this.messages,
        categoryLabel: categoryLabel,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'promptId': promptId,
        'promptTitle': promptTitle,
        'categoryLabel': categoryLabel,
        'modelId': modelId,
        'createdAtIso': createdAtIso,
        'updatedAtIso': updatedAtIso,
        'totalCostUsd': totalCostUsd,
        'messages': messages.map((ChatHistoryMessage m) => m.toJson()).toList(),
      };

  static ChatHistoryEntry fromJson(Map<String, dynamic> j) {
    final List<dynamic>? raw = j['messages'] as List<dynamic>?;
    return ChatHistoryEntry(
      id: j['id'] as String? ?? '',
      promptId: j['promptId'] as String? ?? 'general',
      promptTitle: j['promptTitle'] as String? ?? 'Chat',
      categoryLabel: j['categoryLabel'] as String?,
      modelId: j['modelId'] as String? ?? AiCatalog.defaultModelId,
      createdAtIso: j['createdAtIso'] as String? ?? '',
      updatedAtIso: j['updatedAtIso'] as String? ?? '',
      totalCostUsd: (j['totalCostUsd'] as num?)?.toDouble() ?? 0,
      messages: raw == null
          ? <ChatHistoryMessage>[]
          : raw
              .map((dynamic e) =>
                  ChatHistoryMessage.fromJson(e as Map<String, dynamic>))
              .toList(),
    );
  }
}

class UsageRecord {
  const UsageRecord({
    required this.id,
    required this.promptId,
    required this.promptTitle,
    required this.modelUsed,
    required this.inputTokens,
    required this.outputTokens,
    required this.costUsd,
    required this.timeIso,
  });

  final String id;
  final String promptId;
  final String promptTitle;
  final String modelUsed;
  final int inputTokens;
  final int outputTokens;
  final double costUsd;
  final String timeIso;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'promptId': promptId,
        'promptTitle': promptTitle,
        'modelUsed': modelUsed,
        'inputTokens': inputTokens,
        'outputTokens': outputTokens,
        'costUsd': costUsd,
        'timeIso': timeIso,
      };

  static UsageRecord fromJson(Map<String, dynamic> j) => UsageRecord(
        id: j['id'] as String? ?? '',
        promptId: j['promptId'] as String? ?? '',
        promptTitle: j['promptTitle'] as String? ?? '',
        modelUsed: j['modelUsed'] as String? ?? '',
        inputTokens: j['inputTokens'] as int? ?? 0,
        outputTokens: j['outputTokens'] as int? ?? 0,
        costUsd: (j['costUsd'] as num?)?.toDouble() ?? 0,
        timeIso: j['timeIso'] as String? ?? '',
      );
}

/// Approximate USD per 1M tokens (input / output). Tune when vendors change prices.
class ModelPricing {
  static const Map<String, Map<String, double>> prices =
      <String, Map<String, double>>{
    'claude-3-5-haiku-20241022': <String, double>{'in': 0.8, 'out': 4.0},
    'claude-3-5-sonnet-20241022': <String, double>{'in': 3.0, 'out': 15.0},
    'claude-3-7-sonnet-20250219': <String, double>{'in': 3.0, 'out': 15.0},
    'gpt-4o-mini': <String, double>{'in': 0.15, 'out': 0.6},
    'gpt-4o': <String, double>{'in': 2.5, 'out': 10.0},
    'gemini-2.0-flash': <String, double>{'in': 0.10, 'out': 0.40},
    'gemini-1.5-flash': <String, double>{'in': 0.075, 'out': 0.30},
    'gemini-1.5-pro': <String, double>{'in': 1.25, 'out': 5.0},
  };

  static double calculateCost({
    required String model,
    required int inputTokens,
    required int outputTokens,
  }) {
    final Map<String, double>? p = prices[model];
    if (p == null) return 0;
    return (inputTokens / 1e6) * p['in']! + (outputTokens / 1e6) * p['out']!;
  }
}

class AiModelOption {
  const AiModelOption({
    required this.id,
    required this.label,
    required this.provider,
  });

  final String id;
  final String label;
  final String provider; // anthropic | openai | google
}

class AiCatalog {
  AiCatalog._();

  static const String defaultModelId = 'gpt-4o-mini';

  static const List<AiModelOption> all = <AiModelOption>[
    AiModelOption(
      id: 'claude-3-5-haiku-20241022',
      label: 'Claude 3.5 Haiku',
      provider: 'anthropic',
    ),
    AiModelOption(
      id: 'claude-3-5-sonnet-20241022',
      label: 'Claude 3.5 Sonnet',
      provider: 'anthropic',
    ),
    AiModelOption(
      id: 'claude-3-7-sonnet-20250219',
      label: 'Claude 3.7 Sonnet',
      provider: 'anthropic',
    ),
    AiModelOption(
      id: 'gpt-4o-mini',
      label: 'GPT-4o mini',
      provider: 'openai',
    ),
    AiModelOption(
      id: 'gpt-4o',
      label: 'GPT-4o',
      provider: 'openai',
    ),
    AiModelOption(
      id: 'gemini-2.0-flash',
      label: 'Gemini 2.0 Flash',
      provider: 'google',
    ),
    AiModelOption(
      id: 'gemini-1.5-flash',
      label: 'Gemini 1.5 Flash',
      provider: 'google',
    ),
    AiModelOption(
      id: 'gemini-1.5-pro',
      label: 'Gemini 1.5 Pro',
      provider: 'google',
    ),
  ];

  static String providerForModel(String modelId) {
    for (final AiModelOption o in all) {
      if (o.id == modelId) return o.provider;
    }
    if (modelId.startsWith('claude')) return 'anthropic';
    if (modelId.startsWith('gpt')) return 'openai';
    if (modelId.startsWith('gemini')) return 'google';
    return '';
  }

  static List<AiModelOption> modelsForKeys({
    required bool hasAnthropic,
    required bool hasOpenAi,
    required bool hasGoogle,
  }) =>
      all
          .where((AiModelOption o) =>
              (o.provider == 'anthropic' && hasAnthropic) ||
              (o.provider == 'openai' && hasOpenAi) ||
              (o.provider == 'google' && hasGoogle))
          .toList();
}
