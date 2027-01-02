import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/note_model.dart';
import '../models/user_model.dart';
import '../repositories/note_repository.dart';
import '../repositories/profile_repository.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../utils/app_tokens.dart';
import '../utils/app_colors.dart';
import '../utils/note_preview.dart';
import '../viewmodels/settings_viewmodel.dart';
import 'note_photo.dart';
import 'noted_ui.dart';
import 'reference_icon.dart';

/// A note on its own paper: its photo, then its title, then its checklist, its
/// voice memo or its first words.
class NoteCard extends StatefulWidget {
  const NoteCard(
      {super.key,
      required this.note,
      required this.onTap,
      this.big = false,
      this.brief = false,
      this.still = false,
      this.onLongPress});
  final NoteModel note;

  /// Gets the card's own context, so the note can open out of it.
  final ValueChanged<BuildContext> onTap;
  final VoidCallback? onLongPress;

  /// The one note to continue with, on Home.
  final bool big;

  /// Only the title and who is in it, for lists of shared notes.
  final bool brief;

  /// A picture of the card for a transition: it shows no live people, which
  /// would open another connection.
  final bool still;

  /// This card as it looks now, for the transition into its note.
  NoteCard picture() =>
      NoteCard(note: note, onTap: (_) {}, big: big, brief: brief, still: true);

  @override
  State<NoteCard> createState() => _NoteCardState();
}

class _NoteCardState extends State<NoteCard> {
  bool _hover = false, _pressed = false;

  @override
  Widget build(BuildContext context) {
    final note = widget.note, big = widget.big;
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final paper = AppColors.noteColor(theme.brightness, note.color);
    final ink = theme.colorScheme.onSurface;
    final quiet = ink.withValues(alpha: dark ? .72 : .78);
    final dense = !big &&
        context.select<SettingsViewModel?, bool>(
            (vm) => vm?.settings.density == 'compact');
    final preview = NotePreview.of(note);
    final title = note.title.trim().isEmpty ? 'Untitled' : note.title;
    final small = theme.textTheme.labelSmall?.copyWith(color: quiet);
    return MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: AnimatedScale(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 140),
            curve: AppMotion.ease,
            scale: _pressed
                ? .975
                : _hover
                    ? 1.01
                    : 1,
            child: Material(
                color: paper,
                borderRadius: AppRadii.surfaceAll,
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                    onTap: () => widget.onTap(context),
                    onLongPress: widget.onLongPress,
                    onHighlightChanged: (v) => setState(() => _pressed = v),
                    child: Semantics(
                        button: true,
                        label: 'Open $title',
                        value: note.isFavorite ? 'Favorite' : null,
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (preview.photo != null &&
                                  !widget.brief &&
                                  !dense)
                                CardPhoto(preview.photo!),
                              Padding(
                                  padding: big
                                      ? const EdgeInsets.fromLTRB(
                                          20, 18, 20, 16)
                                      : EdgeInsets.fromLTRB(
                                          15, dense ? 11 : 14, 15, 12),
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(title,
                                            maxLines: 3,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.titleMedium
                                                ?.copyWith(
                                                    fontSize: big ? 25 : 16,
                                                    height: big ? 1.2 : 1.24,
                                                    letterSpacing:
                                                        big ? -.6 : -.16,
                                                    color: ink)),
                                        if (!widget.brief)
                                          ..._body(theme, preview, ink, dense),
                                        SizedBox(height: dense ? 8 : 10),
                                        _foot(theme, small, paper),
                                      ])),
                            ]))))));
  }

  List<Widget> _body(
      ThemeData theme, NotePreview preview, Color ink, bool dense) {
    final big = widget.big;
    final style = theme.textTheme.bodyMedium?.copyWith(
        fontSize: big ? 15 : 13.5,
        height: 1.46,
        color: ink.withValues(alpha: .8));
    if (preview.todos.isNotEmpty && !big) {
      return [
        const SizedBox(height: 8),
        for (final todo in preview.todos.take(dense ? 1 : 3))
          Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(children: [
                Container(
                    width: 13,
                    height: 13,
                    decoration: BoxDecoration(
                        color: todo.done ? ink.withValues(alpha: .7) : null,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                            width: 1.6, color: ink.withValues(alpha: .62)))),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(todo.text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: !todo.done
                            ? style
                            : style?.copyWith(
                                color: ink.withValues(alpha: .76),
                                decoration: TextDecoration.lineThrough))),
              ])),
      ];
    }
    return [
      if (preview.voice && !dense)
        Padding(
            padding: const EdgeInsets.only(top: 9),
            child: _Wave(ink.withValues(alpha: .72))),
      if (preview.text.isNotEmpty && (!preview.voice || big))
        Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Text(preview.text,
                maxLines: dense
                    ? 2
                    : big
                        ? 3
                        : preview.photo == null
                            ? 5
                            : 2,
                overflow: TextOverflow.ellipsis,
                style: style)),
    ];
  }

  Widget _foot(ThemeData theme, TextStyle? small, Color paper) {
    final note = widget.note;
    // People and a category do not fit beside each other on a narrow card.
    final named = !widget.big &&
        !widget.brief &&
        !note.isLive &&
        note.category.isNotEmpty;
    return ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 20),
        child: Row(children: [
          Expanded(
              child: RelativeTimeText(note.updatedAt,
                  short: !widget.big,
                  format: named ? (time) => '${note.category} · $time' : null,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: small)),
          if (note.isLive && !widget.still)
            LiveAvatarStack(note: note, background: paper),
          if (note.isFavorite) ...[
            const SizedBox(width: 6),
            ReferenceIcon('star',
                size: 14,
                filled: true,
                color: AppColors.starFor(theme.brightness)),
          ],
        ]));
  }
}

/// A voice memo at a glance. The bars are the same for every memo.
class _Wave extends StatelessWidget {
  const _Wave(this.ink);
  final Color ink;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
      child: CustomPaint(
          size: const Size(double.infinity, 30), painter: _WavePainter(ink)));
}

class _WavePainter extends CustomPainter {
  const _WavePainter(this.ink);
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = ink
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i * 5 < size.width - 2; i++) {
      final half = (6 + (sin(i * 1.7) * 16 + sin(i * .6) * 7).abs()) / 2 - 1;
      final x = i * 5 + 1.25;
      canvas.drawLine(Offset(x, size.height / 2 - half),
          Offset(x, size.height / 2 + half), paint);
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => old.ink != ink;
}

/// A note as one line of a list: its colour, title and when it was edited.
class NoteRow extends StatelessWidget {
  const NoteRow(this.note, {super.key, required this.onTap, this.detail});
  final NoteModel note;
  final VoidCallback? onTap;

  /// Shown below the title, such as who wrote it.
  final String? detail;

  @override
  Widget build(BuildContext context) => NotedRow(
      title: note.title.trim().isEmpty ? 'Untitled' : note.title,
      subtitle: detail,
      leading: NoteDot(note.color),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (note.isLive) ...[
          LiveAvatarStack(note: note, size: 22),
          const SizedBox(width: 8),
        ],
        RelativeTimeText(note.updatedAt,
            short: true,
            style:
                Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 13)),
      ]),
      onTap: onTap);
}

/// A note's colour in front of its name.
class NoteDot extends StatelessWidget {
  const NoteDot(this.color, {super.key, this.inset = 11});
  final String color;

  /// The space that centres it where other rows have a picture.
  final double inset;

  @override
  Widget build(BuildContext context) => Padding(
      padding: EdgeInsets.symmetric(horizontal: inset),
      child: DecoratedBox(
          decoration: BoxDecoration(
              color: AppColors.noteDot(color),
              borderRadius: BorderRadius.circular(3)),
          child: const SizedBox.square(dimension: 10)));
}

/// The library as a two-column masonry or a list. It is a sliver, so only the
/// cards near the screen are built, however many notes there are.
class SliverNotesMasonry extends StatelessWidget {
  const SliverNotesMasonry(
      {super.key,
      required this.notes,
      required this.onOpen,
      this.onLongPress,
      this.list = false});
  final List<NoteModel> notes;
  final void Function(NoteModel note, BuildContext card) onOpen;
  final ValueChanged<NoteModel>? onLongPress;
  final bool list;

  Widget _column(int first, int step, double gap) {
    final count = (notes.length - first + step - 1) ~/ step;
    return SliverList.builder(
      itemCount: count,
      findChildIndexCallback: (key) {
        final id = (key as ValueKey<String>).value;
        final index = notes.indexWhere((note) => note.noteId == id);
        return index < 0 || index % step != first ? null : index ~/ step;
      },
      itemBuilder: (context, row) {
        final i = first + row * step;
        final note = notes[i];
        return Padding(
          key: ValueKey(note.noteId),
          padding: EdgeInsets.only(bottom: gap),
          child: NoteCard(
              note: note,
              onTap: (card) => onOpen(note, card),
              onLongPress:
                  onLongPress == null ? null : () => onLongPress!(note)),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => list
      ? _column(0, 1, 10)
      : SliverCrossAxisGroup(slivers: [
          _column(0, 2, 12),
          const SliverConstrainedCrossAxis(
              maxExtent: 12, sliver: SliverToBoxAdapter()),
          _column(1, 2, 12),
        ]);
}

class LiveAvatarStack extends StatefulWidget {
  const LiveAvatarStack(
      {super.key,
      required this.note,
      this.size = 20,
      this.background,
      this.noteRepository,
      this.profileRepository});
  final NoteModel note;
  final double size;
  final Color? background;

  /// Presence source; defaults to a [NoteRepository] when null.
  final NoteRepository? noteRepository;

  /// Collaborator profile source; defaults to a [ProfileRepository] when null.
  final ProfileRepository? profileRepository;
  @override
  State<LiveAvatarStack> createState() => _LiveAvatarStackState();
}

class _LiveAvatarStackState extends State<LiveAvatarStack> {
  late Stream<List<Map<String, dynamic>>> _stream;
  Timer? _expiry;
  @override
  void initState() {
    super.initState();
    _listen();
    _expiry = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() {});
    });
  }

  void _listen() => _stream = (widget.noteRepository ?? NoteRepository())
      .watchPresence(widget.note.noteId);
  @override
  void didUpdateWidget(covariant LiveAvatarStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.note.noteId != widget.note.noteId ||
        oldWidget.noteRepository != widget.noteRepository) {
      _listen();
    }
  }

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final uid = context.read<AuthViewModel>().user?.uid;
    final ids = {widget.note.userId, ...widget.note.liveMemberIds}
        .where((id) => id != uid)
        .take(3)
        .toList();
    if (ids.isEmpty) return const SizedBox.shrink();
    return StreamBuilder<List<Map<String, dynamic>>>(
        stream: _stream,
        builder: (context, snapshot) {
          final now = DateTime.now();
          final online = <String>{
            for (final d in snapshot.data ?? const <Map<String, dynamic>>[])
              if (d['userId'] is String &&
                  ((d['expiresAt'] is DateTime &&
                          (d['expiresAt'] as DateTime).isAfter(now)) ||
                      d['expiresAt'] == null))
                d['userId'] as String
          };
          return SizedBox(
              // Each avatar has a 2px ring on both sides.
              width: widget.size + 4 + (ids.length - 1) * (widget.size - 6),
              height: widget.size + 4,
              child: Stack(children: [
                for (var i = 0; i < ids.length; i++)
                  Positioned(
                      left: i * (widget.size - 6),
                      top: 0,
                      child: _MemberAvatar(
                          uid: ids[i],
                          repository: widget.profileRepository,
                          size: widget.size,
                          online: online.contains(ids[i]),
                          background: widget.background ??
                              Theme.of(context).scaffoldBackgroundColor))
              ]));
        });
  }
}

class _MemberAvatar extends StatefulWidget {
  const _MemberAvatar(
      {required this.uid,
      required this.size,
      required this.online,
      required this.background,
      this.repository});
  final String uid;
  final double size;
  final bool online;
  final Color background;
  final ProfileRepository? repository;
  @override
  State<_MemberAvatar> createState() => _MemberAvatarState();
}

class _MemberAvatarState extends State<_MemberAvatar> {
  late Future<UserModel?> _profile;
  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() =>
      _profile = (widget.repository ?? ProfileRepository()).load(widget.uid);
  @override
  void didUpdateWidget(covariant _MemberAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uid != widget.uid ||
        oldWidget.repository != widget.repository) {
      _load();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<UserModel?>(
      future: _profile,
      builder: (context, snapshot) {
        final user = snapshot.data;
        final name =
            (user?.name.isNotEmpty ?? false) ? user!.name : 'Collaborator';
        return Tooltip(
            message: '$name${widget.online ? ' · online' : ''}',
            child: Container(
                decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: widget.background, width: 2)),
                child: Stack(clipBehavior: Clip.none, children: [
                  NotedAvatar(
                      name: name,
                      uid: widget.uid,
                      size: widget.size,
                      photoUrl: user?.avatarUrl),
                  if (widget.online)
                    Positioned(
                        right: -2,
                        bottom: -2,
                        child: Container(
                            width: 9,
                            height: 9,
                            decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: Theme.of(context).colorScheme.primary,
                                border: Border.all(
                                    color: widget.background, width: 2))))
                ])));
      });
}

/// A few notes as cards in two columns, for a page that is not a library.
class NoteCards extends StatelessWidget {
  const NoteCards(this.notes,
      {super.key, required this.onOpen, this.brief = false});
  final List<NoteModel> notes;
  final void Function(NoteModel note, BuildContext card) onOpen;
  final bool brief;

  @override
  Widget build(BuildContext context) =>
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (var column = 0; column < 2; column++) ...[
          if (column == 1) const SizedBox(width: 11),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                for (var i = column; i < notes.length; i += 2)
                  Padding(
                      key: ValueKey(notes[i].noteId),
                      padding: const EdgeInsets.only(bottom: 11),
                      child: NoteCard(
                          note: notes[i],
                          brief: brief,
                          onTap: (card) => onOpen(notes[i], card))),
              ])),
        ],
      ]);
}
