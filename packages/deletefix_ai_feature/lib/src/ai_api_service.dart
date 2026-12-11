import 'dart:convert';

import 'package:http/http.dart' as http;

import 'ai_diag_log.dart';
import 'ai_models.dart';
import 'ai_storage_service.dart';
import 'chatgpt_plan_auth_service.dart';

/// Routes chat to Anthropic / OpenAI / Google using user keys from [AiStorageService].
class AiApiService {
  AiApiService._();
  static final AiApiService instance = AiApiService._();

  final AiStorageService _store = AiStorageService.instance;

  Future<ApiResponse> sendMessage({
    required String model,
    required List<ApiMessage> messages,
    String? systemPrompt,
    int maxTokens = 4096,
    String promptId = 'delete_fix',
    String promptTitle = 'Delete Fix',
  }) async {
    final bool useChatGptPlan = model.startsWith('chatgpt:');
    if (!useChatGptPlan && await _store.isBudgetExceeded()) {
      AiDiagLog.append(
        'blocked budget_exceeded model=$model title=$promptTitle',
      );
      return ApiResponse.error('예산 한도에 도달했어요. 설정에서 한도를 늘리거나 누적 사용액을 초기화하세요.');
    }
    final String provider = AiCatalog.providerForModel(model);
    if (useChatGptPlan) {
      try {
        final String text = await ChatGptPlanAuthService.instance.complete(
          model: model,
          messages: messages,
          systemPrompt: systemPrompt,
          maxTokens: maxTokens,
        );
        final ApiResponse result = ApiResponse(
          text: text,
          inputTokens: 0,
          outputTokens: 0,
          costUsd: 0,
          model: model,
        );
        return result;
      } catch (e) {
        AiDiagLog.append('fail plan_model=$model err=$e');
        return ApiResponse.error('ChatGPT 플랜 요청 실패: $e');
      }
    }
    final String? key = await _store.getApiKey(provider);
    if (key == null || key.trim().isEmpty) {
      AiDiagLog.append(
        'blocked no_api_key provider=$provider title=$promptTitle',
      );
      return ApiResponse.error(
        'API 키가 없어요. 설정에서 ${_providerLabel(provider)} 키를 저장하세요.',
      );
    }

    final int userTurns = messages
        .where((ApiMessage m) => m.role == 'user')
        .length;
    AiDiagLog.append(
      'request provider=$provider model=$model title=$promptTitle userTurns=$userTurns',
    );

    try {
      late ApiResponse r;
      switch (provider) {
        case 'anthropic':
          r = await _callClaude(
            apiKey: key,
            model: model,
            messages: messages,
            system: systemPrompt,
            maxTokens: maxTokens,
          );
          break;
        case 'openai':
          r = await _callOpenAI(
            apiKey: key,
            model: model,
            messages: messages,
            system: systemPrompt,
            maxTokens: maxTokens,
          );
          break;
        case 'google':
          r = await _callGemini(
            apiKey: key,
            model: model,
            messages: messages,
            system: systemPrompt,
            maxTokens: maxTokens,
          );
          break;
        default:
          AiDiagLog.append('blocked unknown_provider model=$model');
          return ApiResponse.error('지원하지 않는 모델: $model');
      }

      if (r.success) {
        await _store.addUsageRecord(
          UsageRecord(
            id: '${DateTime.now().millisecondsSinceEpoch}',
            promptId: promptId,
            promptTitle: promptTitle,
            modelUsed: r.model,
            inputTokens: r.inputTokens,
            outputTokens: r.outputTokens,
            costUsd: r.costUsd,
            timeIso: DateTime.now().toIso8601String(),
          ),
        );
        AiDiagLog.append(
          'ok model=${r.model} in=${r.inputTokens} out=${r.outputTokens} '
          'costUsd=${r.costUsd.toStringAsFixed(5)}',
        );
      } else {
        AiDiagLog.append('fail model=$model err=${r.error}');
      }
      return r;
    } catch (e) {
      AiDiagLog.append('exception model=$model err=$e');
      return ApiResponse.error('네트워크/파싱 오류: $e');
    }
  }

  static String _providerLabel(String p) {
    switch (p) {
      case 'anthropic':
        return 'Anthropic(Claude)';
      case 'openai':
        return 'OpenAI';
      case 'google':
        return 'Google(Gemini)';
      default:
        return p;
    }
  }

  Future<ApiResponse> _callClaude({
    required String apiKey,
    required String model,
    required List<ApiMessage> messages,
    String? system,
    required int maxTokens,
  }) async {
    final List<Map<String, dynamic>> apiMsgs = <Map<String, dynamic>>[];
    for (final ApiMessage m in messages) {
      apiMsgs.add(<String, dynamic>{
        'role': m.role == 'assistant' ? 'assistant' : 'user',
        'content': m.content,
      });
    }
    final Map<String, dynamic> body = <String, dynamic>{
      'model': model,
      'max_tokens': maxTokens,
      'messages': apiMsgs,
    };
    if (system != null && system.isNotEmpty) {
      body['system'] = system;
    }
    final http.Response res = await http.post(
      Uri.parse('https://api.anthropic.com/v1/messages'),
      headers: <String, String>{
        'content-type': 'application/json',
        'x-api-key': apiKey,
        'anthropic-version': '2023-06-01',
      },
      body: jsonEncode(body),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      return ApiResponse.error(
        'Claude HTTP ${res.statusCode}: ${res.body.length > 400 ? res.body.substring(0, 400) : res.body}',
      );
    }
    final Map<String, dynamic> data =
        jsonDecode(res.body) as Map<String, dynamic>;
    final String text = _anthropicTextFromContent(data['content']);
    final Map<String, dynamic>? usage = data['usage'] as Map<String, dynamic>?;
    final int inTok = usage?['input_tokens'] as int? ?? 0;
    final int outTok = usage?['output_tokens'] as int? ?? 0;
    final double cost = ModelPricing.calculateCost(
      model: model,
      inputTokens: inTok,
      outputTokens: outTok,
    );
    return ApiResponse(
      text: text,
      inputTokens: inTok,
      outputTokens: outTok,
      costUsd: cost,
      model: model,
    );
  }

  String _anthropicTextFromContent(dynamic content) {
    if (content is! List) return '';
    final StringBuffer buf = StringBuffer();
    for (final dynamic block in content) {
      if (block is Map<String, dynamic> && block['type'] == 'text') {
        buf.writeln(block['text'] as String? ?? '');
      }
    }
    return buf.toString().trim();
  }

  Future<ApiResponse> _callOpenAI({
    required String apiKey,
    required String model,
    required List<ApiMessage> messages,
    String? system,
    required int maxTokens,
  }) async {
    final List<Map<String, dynamic>> apiMsgs = <Map<String, dynamic>>[];
    if (system != null && system.isNotEmpty) {
      apiMsgs.add(<String, dynamic>{'role': 'system', 'content': system});
    }
    for (final ApiMessage m in messages) {
      apiMsgs.add(<String, dynamic>{
        'role': m.role == 'assistant' ? 'assistant' : 'user',
        'content': m.content,
      });
    }
    final Map<String, dynamic> body = <String, dynamic>{
      'model': model,
      'messages': apiMsgs,
      'max_tokens': maxTokens,
    };
    final http.Response res = await http.post(
      Uri.parse('https://api.openai.com/v1/chat/completions'),
      headers: <String, String>{
        'content-type': 'application/json',
        'authorization': 'Bearer $apiKey',
      },
      body: jsonEncode(body),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      return ApiResponse.error(
        'OpenAI HTTP ${res.statusCode}: ${res.body.length > 400 ? res.body.substring(0, 400) : res.body}',
      );
    }
    final Map<String, dynamic> data =
        jsonDecode(res.body) as Map<String, dynamic>;
    final List<dynamic>? choices = data['choices'] as List<dynamic>?;
    final String text = choices != null && choices.isNotEmpty
        ? ((((choices.first as Map<String, dynamic>)['message'])
                      as Map<String, dynamic>)['content']
                  as String?) ??
              ''
        : '';
    final Map<String, dynamic>? usage = data['usage'] as Map<String, dynamic>?;
    final int inTok = usage?['prompt_tokens'] as int? ?? 0;
    final int outTok = usage?['completion_tokens'] as int? ?? 0;
    final double cost = ModelPricing.calculateCost(
      model: model,
      inputTokens: inTok,
      outputTokens: outTok,
    );
    return ApiResponse(
      text: text.trim(),
      inputTokens: inTok,
      outputTokens: outTok,
      costUsd: cost,
      model: model,
    );
  }

  static const List<String> _geminiFallbacks = <String>[
    'gemini-2.0-flash',
    'gemini-1.5-flash',
    'gemini-1.5-pro',
  ];

  Future<ApiResponse> _callGemini({
    required String apiKey,
    required String model,
    required List<ApiMessage> messages,
    String? system,
    required int maxTokens,
  }) async {
    final List<String> tryModels = {model, ..._geminiFallbacks}.toList();
    ApiResponse? lastErr;
    for (final String m in tryModels) {
      final ApiResponse r = await _geminiOnce(
        apiKey: apiKey,
        model: m,
        messages: messages,
        system: system,
        maxTokens: maxTokens,
      );
      if (r.success) {
        return r;
      }
      lastErr = r;
      final String err = r.error ?? '';
      if (!err.contains('404') &&
          !err.contains('not found') &&
          !err.contains('UNAVAILABLE')) {
        break;
      }
    }
    return lastErr ?? ApiResponse.error('Gemini 요청 실패');
  }

  Future<ApiResponse> _geminiOnce({
    required String apiKey,
    required String model,
    required List<ApiMessage> messages,
    String? system,
    required int maxTokens,
  }) async {
    final List<Map<String, dynamic>> contents = <Map<String, dynamic>>[];
    for (final ApiMessage msg in messages) {
      final String role = msg.role == 'assistant' ? 'model' : 'user';
      contents.add(<String, dynamic>{
        'role': role,
        'parts': <Map<String, dynamic>>[
          <String, dynamic>{'text': msg.content},
        ],
      });
    }
    final Map<String, dynamic> body = <String, dynamic>{
      'contents': contents,
      'generationConfig': <String, dynamic>{'maxOutputTokens': maxTokens},
    };
    if (system != null && system.isNotEmpty) {
      body['systemInstruction'] = <String, dynamic>{
        'parts': <Map<String, dynamic>>[
          <String, dynamic>{'text': system},
        ],
      };
    }
    final Uri uri = Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$apiKey',
    );
    final http.Response res = await http.post(
      uri,
      headers: <String, String>{'content-type': 'application/json'},
      body: jsonEncode(body),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      return ApiResponse.error(
        'Gemini HTTP ${res.statusCode}: ${res.body.length > 300 ? res.body.substring(0, 300) : res.body}',
      );
    }
    final Map<String, dynamic> data =
        jsonDecode(res.body) as Map<String, dynamic>;
    final List<dynamic>? cands = data['candidates'] as List<dynamic>?;
    if (cands == null || cands.isEmpty) {
      final String? fb = data['promptFeedback']?.toString();
      return ApiResponse.error(
        'Gemini가 빈 응답을 돌려줬어요${fb != null ? ': $fb' : ''}',
      );
    }
    final Map<String, dynamic> first = cands.first as Map<String, dynamic>;
    final Map<String, dynamic>? content =
        first['content'] as Map<String, dynamic>?;
    final List<dynamic>? parts = content?['parts'] as List<dynamic>?;
    if (parts == null || parts.isEmpty) {
      return ApiResponse.error('Gemini 후보에 텍스트가 없어요.');
    }
    final StringBuffer text = StringBuffer();
    for (final dynamic p in parts) {
      if (p is Map<String, dynamic> && p['text'] != null) {
        text.writeln(p['text']);
      }
    }
    final Map<String, dynamic>? meta =
        data['usageMetadata'] as Map<String, dynamic>?;
    final int inTok = meta?['promptTokenCount'] as int? ?? 0;
    final int outTok = meta?['candidatesTokenCount'] as int? ?? 0;
    final double cost = ModelPricing.calculateCost(
      model: model,
      inputTokens: inTok,
      outputTokens: outTok,
    );
    return ApiResponse(
      text: text.toString().trim(),
      inputTokens: inTok,
      outputTokens: outTok,
      costUsd: cost,
      model: model,
    );
  }
}
