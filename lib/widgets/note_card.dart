import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/note_model.dart';
import '../models/user_model.dart';
import '../repositories/note_repository.dart';
import '../repositories/profile_repository.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../viewmodels/note_viewmodel.dart';
import '../utils/app_tokens.dart';
import '../utils/app_colors.dart';
import '../utils/markdown_formatter.dart';
import '../viewmodels/settings_viewmodel.dart';
import 'noted_ui.dart';
import 'reference_icon.dart';

class NoteCard extends StatefulWidget {
  const NoteCard(
      {super.key,
      required this.note,
      this.color,
      required this.onTap,
      required this.onFavoritePressed,
      this.compact = false,
      this.tall = false,
      this.list = false,
      this.onLongPress});
  final NoteModel note;
  final Color? color;
  final VoidCallback onTap, onFavoritePressed;
  final VoidCallback? onLongPress;
  final bool compact, tall, list;
  @override
  State<NoteCard> createState() => _NoteCardState();
}

class _NoteCardState extends State<NoteCard> {
  bool _hover = false, _pressed = false;
  @override
  Widget build(BuildContext context) {
    final note = widget.note;
    final theme = Theme.of(context);
    final bg =
        widget.color ?? AppColors.noteColor(theme.brightness, note.color);
    final text = theme.colorScheme.onSurface;
    final settings = context.watch<SettingsViewModel>().settings;
    String? workspace;
    try {
      workspace = context.select<NoteViewModel, String?>(
          (vm) => vm.workspaceNameFor(note.noteId));
    } catch (_) {
      workspace = null;
    }
    final compact = widget.compact || settings.density == 'compact';
    final preview = MarkdownFormatter.preview(note);
    return MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: AnimatedContainer(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 180),
            transform: Matrix4.translationValues(0, _hover ? -2 : 0, 0)
              ..scaleByDouble(_pressed ? .985 : 1, _pressed ? .985 : 1, 1, 1),
            child: Material(
              color: bg,
              borderRadius: AppRadii.noteAll,
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                  onTap: widget.onTap,
                  onLongPress: widget.onLongPress,
                  onHighlightChanged: (v) => setState(() => _pressed = v),
                  child: Semantics(
                      button: true,
                      label:
                          'Open ${note.title.isEmpty ? 'Untitled' : note.title}',
                      child: Stack(children: [
                        Padding(
                            padding: EdgeInsets.symmetric(
                                horizontal: compact ? 14 : 16,
                                vertical: compact ? 12 : 16),
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Padding(
                                      padding: const EdgeInsets.only(right: 22),
                                      child: Row(children: [
                                        Flexible(
                                            child: Text(
                                                note.category.toUpperCase(),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: theme
                                                    .textTheme.labelMedium
                                                    ?.copyWith(
                                                        letterSpacing: .88,
                                                        color: text.withValues(
                                                            alpha: theme.brightness ==
                                                                    Brightness
                                                                        .dark
                                                                ? .72
                                                                : .78)))),
                                        if (workspace != null) ...[
                                          const SizedBox(width: 6),
                                          Flexible(
                                              child: Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                      horizontal: 6,
                                                      vertical: 2),
                                                  decoration: BoxDecoration(
                                                      color: text.withValues(
                                                          alpha: .08),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              AppRadii.pill)),
                                                  child:
                                                      Text(workspace,
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: theme.textTheme
                                                              .labelSmall
                                                              ?.copyWith(
                                                                  color:
                                                                      text))))
                                        ]
                                      ])),
                                  const SizedBox(height: 6),
                                  Padding(
                                      padding: const EdgeInsets.only(right: 16),
                                      child: Text(
                                          note.title.isEmpty
                                              ? 'Untitled'
                                              : note.title,
                                          maxLines: widget.list ? 1 : 3,
                                          overflow: TextOverflow.ellipsis,
                                          style: (widget.list
                                                  ? theme.textTheme.titleSmall
                                                  : theme.textTheme.titleMedium)
                                              ?.copyWith(
                                                  height: 1.25,
                                                  letterSpacing: -.16,
                                                  color: text))),
                                  const SizedBox(height: 6),
                                  Text(
                                      preview.isEmpty
                                          ? 'No content yet'
                                          : preview,
                                      maxLines: widget.list
                                          ? 1
                                          : compact
                                              ? 2
                                              : widget.tall
                                                  ? 5
                                                  : 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                              color:
                                                  text.withValues(alpha: .74))),
                                  const SizedBox(height: 12),
                                  Row(children: [
                                    Expanded(
                                        child: RelativeTimeText(note.updatedAt,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                                    color: text.withValues(
                                                        alpha:
                                                            theme.brightness ==
                                                                    Brightness
                                                                        .dark
                                                                ? .72
                                                                : .78)))),
                                    if (note.isLive)
                                      LiveAvatarStack(
                                          note: note, background: bg)
                                  ]),
                                ])),
                        Positioned(
                            top: 2,
                            right: 2,
                            child: Semantics(
                                toggled: note.isFavorite,
                                child: IconButton(
                                    tooltip: note.isFavorite
                                        ? 'Remove from favorites'
                                        : 'Add to favorites',
                                    onPressed: widget.onFavoritePressed,
                                    icon: ReferenceIcon('star',
                                        size: 18,
                                        filled: note.isFavorite,
                                        color: note.isFavorite
                                            ? AppColors.starFor(
                                                theme.brightness)
                                            : text.withValues(alpha: .64))))),
                      ]))),
            )));
  }
}

/// The library as a two-column masonry or a list. It is a sliver, so only the
/// cards near the screen are built, however many notes there are.
class SliverNotesMasonry extends StatelessWidget {
  const SliverNotesMasonry(
      {super.key,
      required this.notes,
      required this.onOpen,
      required this.onFavorite,
      this.onLongPress,
      this.list = false});
  final List<NoteModel> notes;
  final ValueChanged<NoteModel> onOpen, onFavorite;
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
              tall: (i ~/ 2 + i % 2).isEven,
              list: list,
              onTap: () => onOpen(note),
              onLongPress:
                  onLongPress == null ? null : () => onLongPress!(note),
              onFavoritePressed: () => onFavorite(note)),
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
