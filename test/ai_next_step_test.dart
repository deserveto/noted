import 'package:flutter_test/flutter_test.dart';
import 'package:noted/models/note_model.dart';
import 'package:noted/repositories/organization_task_repository.dart';
import 'package:noted/utils/ai_next_step.dart';
import 'package:noted/utils/ai_suggestion.dart';
import 'package:noted/utils/document_codec.dart';

final _now = DateTime(2027, 1, 6, 12);

NoteModel _note(String id, String content, Duration ago) =>
    NoteModel.empty('me').copyWith(
        noteId: id,
        title: 'Note $id',
        content: content,
        updatedAt: _now.subtract(ago));

MyTask _task(String title, DateTime? due, {String who = 'me'}) =>
    MyTask.fromMap({
      'id': title,
      'title': title,
      'status': 'todo',
      'due_on': due?.toIso8601String().substring(0, 10),
      'assignee_id': who,
      'room_id': 'room',
      'room_name': 'Launch',
      'organization_id': 'org',
    });

void main() {
  const todo = {
    't': 'todo',
    'items': [
      {'x': 'Call Ana', 'done': false},
      {'x': 'Done already', 'done': true},
      'Book a room',
      ' ',
    ]
  };
  AiNextStep step(String prompt,
          {List<Object> blocks = const [
            {'t': 'p', 'x': 'Text'}
          ],
          bool teams = true,
          bool oneNote = false}) =>
      aiNextStep({'prompt': prompt, 'intent': 'answer', 'blocks': blocks},
          hasTeams: teams, oneNote: oneNote);

  test('the main button follows what the answer is for', () {
    const actions = 'Extract action items with owners and deadlines';
    expect(step(actions, blocks: [todo]), AiNextStep.tasks);
    expect(step(actions, blocks: [todo], teams: false), AiNextStep.save);
    expect(step('Draft a concise status update', blocks: [todo]),
        AiNextStep.share);
    expect(step('Summarize these notes'), AiNextStep.save);
    expect(step('Summarize this', oneNote: true), AiNextStep.addToNote);
    expect(step('Find related notes'), AiNextStep.none);
    expect(step('Who is Ana?'), AiNextStep.none);
    // A question that turns out to have things to do.
    expect(step('Who is Ana?', blocks: [todo]), AiNextStep.tasks);
    expect(aiOpenItems([todo]), ['Call Ana', 'Book a room']);
  });

  test('every kind of answer has something to ask next, never itself', () {
    for (final (kind, label) in [
      ('summary', 'Summarize'),
      ('actions', 'Action items'),
      ('decisions', 'Decisions'),
      ('risks', 'Risks'),
      ('update', 'Status update'),
      ('related', 'Related notes'),
      ('ask', ''),
    ]) {
      final next = aiFollowUps(kind);
      expect(next, hasLength(2), reason: kind);
      expect(next.map((item) => item.$1), isNot(contains(label)));
    }
  });

  group('what the companion points out', () {
    AiSuggestion? found(List<NoteModel> notes,
            [List<MyTask> tasks = const []]) =>
        aiSuggestion(notes, tasks, now: _now, uid: 'me');
    final open = _note(
        'a',
        '- [ ] One\n- [x] Two\n- [ ] Three\n- [ ] Four\n- [ ] Five',
        const Duration(days: 3));

    test('a late task of this person first', () {
      final result = found([
        open
      ], [
        _task('Not mine', DateTime(2027, 1, 1), who: 'you'),
        _task('Due today', DateTime(2027, 1, 6)),
        _task('Later late', DateTime(2027, 1, 4)),
        _task('First late', DateTime(2027, 1, 2)),
      ])!;
      expect(result.task!.title, 'First late');
      expect(result.text, '“First late” is late. So is one more task.');
      expect(result.prompt, isNull);
    });

    test('then a note with open items that has rested', () {
      final result = found([
        _note('b', '- [ ] Just written', const Duration(hours: 2)),
        open,
      ])!;
      // All four, not only the ones a card shows.
      expect(result.text, '“Note a” still has 4 open items.');
      expect(result.noteIds, ['a']);
      expect(result.prompt, isNotNull);
    });

    test('then a busy week, and otherwise nothing', () {
      final week = [
        for (var i = 0; i < 30; i++) _note('$i', 'Text', Duration(hours: 3 * i))
      ];
      final result = found(week)!;
      expect(result.text, 'You worked on 30 notes this week.');
      expect(result.noteIds, hasLength(20));
      expect(found(week.take(2).toList()), isNull);
      expect(found(const []), isNull);
    });
  });

  test('an answer is added below a note and keeps what was there', () {
    final old = DocumentCodec.encode(DocumentCodec.fromDelta([
      {'insert': 'Kept'},
      {
        'insert': '\n',
        'attributes': {'header': 1}
      },
      {
        'insert': {'image': 'storage://photo'}
      },
      {'insert': '\n'},
    ]));
    final next = DocumentCodec.append(old, '- [ ] New item');
    final ops = DocumentCodec.decode(next).toDelta().toJson();
    expect('$ops', contains('storage://photo'));
    expect('$ops', contains('header: 1'));
    expect(DocumentCodec.toPlainText(next), contains('New item'));
    expect('$ops', contains('unchecked'));
    expect(DocumentCodec.toPlainText(DocumentCodec.append('Old text', 'More')),
        'Old text\nMore');
  });
}
