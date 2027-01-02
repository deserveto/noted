import 'package:flutter/material.dart';

/// Renders the structured blocks returned by the noted-ai Edge Function.
class AiBlocks extends StatelessWidget {
  const AiBlocks({super.key, required this.blocks});
  final List<dynamic> blocks;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final body =
        theme.textTheme.bodyLarge?.copyWith(fontSize: 16, height: 1.55);
    final accent = theme.colorScheme.primary;
    final shown = blocks.whereType<Map>().toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final (i, b) in shown.indexed)
        Padding(
            // What follows an answer sets its own distance.
            padding: EdgeInsets.only(bottom: i == shown.length - 1 ? 0 : 12),
            child: switch (b['t']) {
              'h' => Semantics(
                  header: true,
                  child: Text('${b['x']}', style: theme.textTheme.titleSmall)),
              'quote' => Container(
                  padding: const EdgeInsets.only(left: 12),
                  decoration: BoxDecoration(
                      border:
                          Border(left: BorderSide(color: accent, width: 2))),
                  child: Text('${b['x']}',
                      style: body?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant))),
              // Older answers may still carry question/answer pairs.
              'cards' => _QuestionAnswerList(
                  pairs: ((b['items'] ?? b['cards']) as List? ?? const [])
                      .whereType<Map>()
                      .toList()),
              'ul' ||
              'ol' ||
              'todo' =>
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (final (i, item)
                      in (b['items'] as List? ?? const []).indexed)
                    Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (b['t'] == 'todo')
                                _box(theme, item is Map && item['done'] == true)
                              else
                                SizedBox(
                                    width: 22,
                                    child: Text(
                                        b['t'] == 'ol' ? '${i + 1}' : '•',
                                        style: body?.copyWith(
                                            color: accent,
                                            fontWeight: FontWeight.w600))),
                              Expanded(
                                  child: Text(
                                      item is Map
                                          ? '${item['x'] ?? ''}'
                                          : '$item',
                                      style: body))
                            ]))
                ]),
              _ => Text('${b['x'] ?? ''}', style: body),
            })
    ]);
  }
}

/// The same small box that a note card shows for an item.
Widget _box(ThemeData theme, bool done) {
  final ink = theme.colorScheme.onSurface;
  return Padding(
      padding: const EdgeInsets.only(top: 5, right: 11),
      child: Container(
          width: 15,
          height: 15,
          decoration: BoxDecoration(
              color: done ? ink.withValues(alpha: .7) : null,
              borderRadius: BorderRadius.circular(4.5),
              border:
                  Border.all(width: 1.6, color: ink.withValues(alpha: .6)))));
}

class _QuestionAnswerList extends StatelessWidget {
  const _QuestionAnswerList({required this.pairs});
  final List<Map> pairs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final pair in pairs)
        Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${pair['q'] ?? ''}', style: theme.textTheme.titleSmall),
              const SizedBox(height: 2),
              Text('${pair['a'] ?? ''}',
                  style: theme.textTheme.bodyLarge?.copyWith(height: 1.55)),
            ])),
    ]);
  }
}
