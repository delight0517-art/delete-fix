import 'package:deletefix_ai_feature/deletefix_ai_feature.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('AI catalog maps its models to providers', () {
    expect(
      AiCatalog.providerForModel('claude-3-5-haiku-20241022'),
      'anthropic',
    );
    expect(AiCatalog.providerForModel('gpt-4o-mini'), 'openai');
    expect(AiCatalog.providerForModel('gemini-2.0-flash'), 'google');
    expect(AiCatalog.providerForModel('unknown'), isEmpty);
  });

  test('usage pricing is calculated from input and output tokens', () {
    expect(
      ModelPricing.calculateCost(
        model: 'gpt-4o-mini',
        inputTokens: 1000000,
        outputTokens: 1000000,
      ),
      closeTo(0.75, 0.000001),
    );
  });

  test('chat history survives its JSON representation', () {
    final ChatHistoryEntry entry = ChatHistoryEntry(
      id: 'conversation-1',
      promptId: 'general',
      promptTitle: 'General',
      modelId: AiCatalog.defaultModelId,
      createdAtIso: '2026-10-16T10:00:00Z',
      updatedAtIso: '2026-10-16T10:01:00Z',
      totalCostUsd: 0.25,
      messages: const <ChatHistoryMessage>[
        ChatHistoryMessage(
          role: 'user',
          content: 'hello',
          timeIso: '2026-10-16T10:00:00Z',
        ),
      ],
    );

    final ChatHistoryEntry restored = ChatHistoryEntry.fromJson(entry.toJson());
    expect(restored.id, entry.id);
    expect(restored.messages.single.content, 'hello');
    expect(restored.totalCostUsd, 0.25);
  });
}
