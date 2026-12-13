import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noted/widgets/ai_blocks.dart';
import 'package:noted/repositories/ai_repository.dart';

void main() {
  test('saving action items preserves completion state', () {
    final markdown = blocksMarkdown([
      {
        't': 'todo',
        'items': [
          {'x': 'Finished', 'done': true},
          {'x': 'Pending', 'done': false}
        ]
      }
    ]);
    expect(markdown, contains('- [x] Finished'));
    expect(markdown, contains('- [ ] Pending'));
  });
  testWidgets('legacy question and answer blocks render as plain pairs',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: AiBlocks(blocks: [
      {
        't': 'cards',
        'items': [
          {'q': 'First question', 'a': 'First answer'},
          {'q': 'Second question', 'a': 'Second answer'}
        ]
      }
    ]))));
    expect(find.text('First question'), findsOneWidget);
    expect(find.text('First answer'), findsOneWidget);
    expect(find.text('Second answer'), findsOneWidget);
    expect(find.byTooltip('Next card'), findsNothing);
  });
}
