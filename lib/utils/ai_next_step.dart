import '../repositories/ai_repository.dart';
import 'ai_prompts.dart';

/// What an answer is most useful for. It decides the main button below it.
enum AiNextStep {
  /// It lists things to do: make tasks of them.
  tasks,

  /// It is written for other people: send it.
  share,

  /// It is about one note: add it there.
  addToNote,

  /// It is worth keeping on its own.
  save,

  /// It points at notes, or just answers a question. No main button.
  none,
}

/// The kind of an answer. What the person asked for says more than the word
/// the model chose, which only knows a few kinds.
String aiAnswerKind(Map<String, dynamic> answer) {
  final asked = detectIntent(answer['prompt'] as String? ?? '');
  if (asked != 'ask' && asked != 'explain') return asked;
  return answer['intent'] as String? ?? 'ask';
}

/// The open items of the checklists in an answer.
List<String> aiOpenItems(List<dynamic> blocks) => [
      for (final block in blocks.whereType<Map>())
        if (block['t'] == 'todo')
          for (final item in (block['items'] as List? ?? const []))
            if (item is! Map || item['done'] != true)
              (item is Map ? '${item['x'] ?? ''}' : '$item').trim()
    ].where((text) => text.isNotEmpty).toList();

AiNextStep aiNextStep(Map<String, dynamic> answer,
    {required bool hasTeams, required bool oneNote}) {
  final blocks = answer['blocks'] as List? ?? const [];
  final kind = aiAnswerKind(answer);
  if (kind == 'related') return AiNextStep.none;
  if (kind == 'update') return AiNextStep.share;
  if (aiOpenItems(blocks).isNotEmpty) {
    return hasTeams ? AiNextStep.tasks : AiNextStep.save;
  }
  return switch (kind) {
    'summary' ||
    'decisions' ||
    'risks' ||
    'actions' ||
    'organize' =>
      oneNote ? AiNextStep.addToNote : AiNextStep.save,
    _ => AiNextStep.none,
  };
}

/// Questions that follow well from an answer of this [kind]: label and prompt.
List<(String, String)> aiFollowUps(String kind) => [
      for (final label in switch (kind) {
        'summary' => const ['Action items', 'Decisions'],
        'actions' => const ['Status update', 'Risks and open questions'],
        'decisions' => const ['Action items', 'Risks and open questions'],
        'risks' => const ['Action items', 'Status update'],
        'update' => const ['Action items', 'Risks and open questions'],
        'related' => const ['Summarize', 'Decisions'],
        _ => const ['Summarize', 'Action items'],
      })
        for (final action in AiPromptCatalog.businessActions)
          // Short, so that two fit on one line.
          if (action.$1 == label)
            (label == 'Risks and open questions' ? 'Risks' : label, action.$2)
    ];
