import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import '../models/note_model.dart';
import '../repositories/note_repository.dart';
import '../repositories/organization_repository.dart';
import '../repositories/organization_task_repository.dart';
import '../utils/ai_next_step.dart';
import '../utils/ai_suggestion.dart';
import '../utils/document_codec.dart';
import '../utils/markdown_formatter.dart';
import '../widgets/ai_scope_sheet.dart';
import '../widgets/ai_tasks_sheet.dart';
import '../widgets/note_card.dart';
import '../widgets/organization_ui.dart';
import 'organization_hierarchy_page.dart';
import 'organization_task_page.dart';
import '../repositories/ai_repository.dart';
import '../utils/app_colors.dart';
import '../utils/app_tokens.dart';
import '../utils/ai_prompts.dart';
import '../utils/note_navigation.dart';
import '../viewmodels/ai_conversation_viewmodel.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../viewmodels/note_viewmodel.dart';
import '../viewmodels/settings_viewmodel.dart';
import '../widgets/noted_ui.dart';
import '../widgets/text_controller_scope.dart';
import '../widgets/reference_icon.dart';
import '../widgets/ai_blocks.dart';
import '../widgets/companion.dart';

class AiPage extends StatefulWidget {
  const AiPage(
      {super.key,
      this.initialNoteIds,
      this.initialPrompt,
      this.initialScope,
      this.prefillToken = 0,
      this.selection,
      this.selectionNoteId,
      this.onInsert,
      this.onInlineEdit,
      this.onUndoEdit,
      this.compact = false,
      this.embedded = false,
      this.repository,
      this.conversation});
  final AiRepository? repository;
  final AiConversationViewModel? conversation;
  final List<String>? initialNoteIds;
  final String? initialPrompt, selection, selectionNoteId;
  final Map<String, dynamic>? initialScope;

  /// Bumped by the shell when Ask from Notes should prefill this conversation.
  final int prefillToken;
  final ValueChanged<String>? onInsert;
  final bool Function(String markdown, bool replace)? onInlineEdit;

  /// Restores the note to how it was before the last inline edit or insert.
  final VoidCallback? onUndoEdit;
  final bool compact, embedded;
  @override
  State<AiPage> createState() => _AiPageState();
}

class _AiPageState extends State<AiPage> {
  late final AiConversationViewModel _conversation;
  late final bool _ownsConversation;
  final _text = TextEditingController(),
      _scroll = ScrollController(),
      _inputFocus = FocusNode();
  int _lastMessageCount = 0;
  int _consumedPrefill = 0;
  bool _wasBusy = false;
  String? _lastError;

  @override
  void initState() {
    super.initState();
    _ownsConversation = widget.conversation == null;
    _conversation = widget.conversation ??
        AiConversationViewModel(
          widget.repository ?? AiRepository(),
          initialScope: widget.initialScope,
          initialNoteIds: widget.initialNoteIds,
          selection: widget.selection,
          selectionNoteId: widget.selectionNoteId,
        );
    _lastMessageCount = _conversation.messages.length;
    _wasBusy = _conversation.isBusy;
    _lastError = _conversation.error;
    _conversation.addListener(_onConversationChanged);
    _inputFocus.addListener(_onFocus);
    _consumedPrefill = widget.prefillToken;
    unawaited(_lookAround());
    if (widget.initialPrompt?.trim().isNotEmpty == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _send(widget.initialPrompt!);
      });
    }
  }

  @override
  void didUpdateWidget(AiPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.prefillToken == _consumedPrefill) return;
    _consumedPrefill = widget.prefillToken;
    final prompt = widget.initialPrompt?.trim();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.initialScope != null) {
        _conversation.setScope(widget.initialScope!);
      }
      if (prompt != null && prompt.isNotEmpty) {
        // Append to the open conversation. Ask actions never remount the tab
        // or wipe an answer the person is reading.
        if (_conversation.isBusy) {
          _text.value = TextEditingValue(
              text: prompt,
              selection: TextSelection.collapsed(offset: prompt.length));
          _inputFocus.requestFocus();
        } else {
          _send(prompt);
        }
      }
    });
  }

  AuthViewModel? _optionalAuth({required bool listen}) {
    try {
      return Provider.of<AuthViewModel>(context, listen: listen);
    } on ProviderNotFoundException {
      return null;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = _optionalAuth(listen: true);
    if (auth != null) {
      _conversation.bindUser(auth.user?.uid, notify: false);
    }
    final preferences = context.watch<SettingsViewModel>();
    _conversation.syncPreferences(
      aiHistory: preferences.settings.aiHistory,
      aiHistoryEpoch: preferences.aiHistoryEpoch,
      notify: false,
    );
    _lastMessageCount = _conversation.messages.length;
    _wasBusy = _conversation.isBusy;
    _lastError = _conversation.error;
  }

  void _onFocus() {
    if (mounted) setState(() {});
  }

  void _onConversationChanged() {
    if (!mounted) return;
    final currentCount = _conversation.messages.length;
    final shouldScroll = currentCount > _lastMessageCount ||
        (_conversation.isBusy && !_wasBusy) ||
        (_conversation.error != null && _conversation.error != _lastError);
    _lastMessageCount = currentCount;
    _wasBusy = _conversation.isBusy;
    _lastError = _conversation.error;
    setState(() {});
    if (shouldScroll) {
      _showNewest();
    }
  }

  @override
  void dispose() {
    _conversation.removeListener(_onConversationChanged);
    if (_ownsConversation) {
      _conversation.dispose();
    }
    _text.dispose();
    _scroll.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  /// The newest question. An answer is read from there on.
  final _newest = GlobalKey();

  /// Shows what is new: the newest question at the top with its answer below
  /// it, or the end when that is all there is.
  void _showNewest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final end = _scroll.position.maxScrollExtent;
      var target = end;
      final question = _newest.currentContext?.findRenderObject();
      if (question is RenderBox && question.attached) {
        final top = RenderAbstractViewport.of(question)
            .getOffsetToReveal(question, 0)
            .offset;
        target = (top - 8).clamp(0, end);
      } else if (_scroll.offset < end) {
        // It is not built yet, far below. It is once the end is near.
        _scroll.jumpTo(end);
        setState(() {});
        return _showNewest();
      }
      if (MediaQuery.disableAnimationsOf(context)) {
        _scroll.jumpTo(target);
      } else {
        _scroll.animateTo(target,
            duration: const Duration(milliseconds: 240), curve: AppMotion.ease);
      }
    });
  }

  Future<void> _send(String raw,
      {bool retry = false, bool inline = false}) async {
    final prompt = raw.trim();
    if (prompt.isEmpty || _conversation.isBusy) return;
    _text.clear();
    await _conversation.send(prompt, retry: retry, inline: inline);
  }

  /// Answers that were saved or added to the note, so that a second quick tap
  /// does not do it again.
  final _saved = Set<Object>.identity(), _added = Set<Object>.identity();

  Future<void> _save(Map<String, dynamic> m) async {
    final blocks = m['blocks'] as List? ?? [], intent = m['intent'] as String?;
    final user = context.read<AuthViewModel>().user;
    if (user == null || !_saved.add(m)) return;
    setState(() {});
    final vm = context.read<NoteViewModel>(),
        s = context.read<SettingsViewModel>().settings;
    final note =
        NoteModel.empty(user.uid, ownerName: user.name, ownerEmail: user.email)
            .copyWith(
                title: switch (intent) {
                  'summary' => 'Summary',
                  'actions' => 'Action items',
                  'decisions' => 'Decisions',
                  'risks' => 'Risks and open questions',
                  'update' => 'Status update',
                  _ => 'Noted AI notes'
                },
                content: blocksMarkdown(blocks),
                category: s.defaultCat,
                color: 'lav');
    final id = await vm.saveNoteAndReturnId(note);
    if (id == null) _saved.remove(m);
    if (mounted) {
      setState(() {});
      notedToast(
          context,
          id == null
              ? vm.errorMessage ?? 'Couldn’t save note.'
              : 'Saved as a new note');
    }
  }

  Future<void> _newChat() async {
    if (!_conversation.historyEnabled && _conversation.messages.isNotEmpty) {
      final confirmed = await notedConfirm(context,
          title: 'Start a new chat?',
          message:
              'Chat history is off. New messages are not saved, and this conversation closes.',
          confirmLabel: 'Start new chat',
          destructive: true);
      if (!confirmed || !mounted) return;
    }
    _conversation.newChat();
  }

  void _editLastPrompt() {
    final prompt = _conversation.lastPrompt;
    if (prompt == null) return;
    _text.value = TextEditingValue(
        text: prompt,
        selection: TextSelection.collapsed(offset: prompt.length));
    _inputFocus.requestFocus();
  }

  Future<void> _feedback(Map<String, dynamic> m, String value) async {
    final saved = await _conversation.submitFeedback(m, value);
    if (!saved && mounted) {
      notedToast(context, 'Couldn’t save feedback.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context),
        settings = context.watch<SettingsViewModel>().settings,
        notes = context.watch<NoteViewModel>().notes;
    if (!settings.aiEnabled) {
      return SafeArea(
          child: Center(
              child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.gutter),
                  child: NotedStatus.empty('Noted AI is off',
                      message:
                          'Turn it on to ask questions across the notes you choose. Nothing is sent until you ask.',
                      actionLabel: 'Enable Noted AI',
                      onAction: () => context
                          .read<SettingsViewModel>()
                          .update({'aiEnabled': true})))));
    }
    var scopeLabel = _conversation.scopeLabel(notes, compact: widget.compact);
    if (_conversation.scope['kind'] == 'workspace') {
      final id = _conversation.scope['id'];
      if (id == 'default') {
        scopeLabel = 'Default workspace';
      } else {
        for (final workspace in context.read<NoteViewModel>().workspaces) {
          if (workspace.id == id) {
            scopeLabel = workspace.name;
            break;
          }
        }
      }
    }
    final messages = _conversation.messages;
    final content = SafeArea(
        // The shell adds the floating tabs to the padding.
        child: Center(
            child: ConstrainedBox(
                constraints:
                    const BoxConstraints(maxWidth: AppSpacing.maxContentWidth),
                child: LayoutBuilder(
                    builder: (context, constraints) => Column(children: [
                          _header(context, notes),
                          Expanded(
                              child: messages.isEmpty &&
                                      !_conversation.isBusy &&
                                      !widget.compact
                                  ? _start(context)
                                  : ListView(
                                      controller: _scroll,
                                      padding: EdgeInsets.fromLTRB(
                                          widget.compact
                                              ? AppSpacing.sheetGutter
                                              : AppSpacing.gutter,
                                          4,
                                          widget.compact
                                              ? AppSpacing.sheetGutter
                                              : AppSpacing.gutter,
                                          16),
                                      children: [
                                          if (messages.isEmpty &&
                                              !_conversation.isBusy)
                                            _noteStart(context),
                                          for (final (i, m) in messages.indexed)
                                            Padding(
                                                padding: const EdgeInsets.only(
                                                    top: 16),
                                                child: m['role'] == 'user'
                                                    ? KeyedSubtree(
                                                        key: i ==
                                                                messages.lastIndexWhere(
                                                                    (m) =>
                                                                        m['role'] ==
                                                                        'user')
                                                            ? _newest
                                                            : null,
                                                        child: _question(
                                                            context, m))
                                                    : Semantics(
                                                        liveRegion: i ==
                                                            messages.length - 1,
                                                        child: m['stopped'] ==
                                                                true
                                                            ? Column(
                                                                crossAxisAlignment:
                                                                    CrossAxisAlignment
                                                                        .start,
                                                                children: [
                                                                    Text(
                                                                        'Stopped. Nothing was written.',
                                                                        style: theme
                                                                            .textTheme
                                                                            .bodySmall),
                                                                    Row(
                                                                        children: [
                                                                          TextButton.icon(
                                                                              onPressed: _conversation.canRetry ? _conversation.retryLast : null,
                                                                              icon: const ReferenceIcon('refresh', size: 16),
                                                                              label: const Text('Retry')),
                                                                          TextButton.icon(
                                                                              onPressed: _editLastPrompt,
                                                                              icon: const ReferenceIcon('edit', size: 16),
                                                                              label: const Text('Edit'))
                                                                        ])
                                                                  ])
                                                            : _answer(context,
                                                                m, notes))),
                                          if (!widget.compact &&
                                              !_conversation.isBusy &&
                                              _conversation.error == null &&
                                              messages.isNotEmpty &&
                                              messages.last['role'] != 'user' &&
                                              messages.last['stopped'] != true)
                                            _followUps(messages.last),
                                          if (_conversation.isBusy)
                                            Padding(
                                                padding: const EdgeInsets.only(
                                                    top: 16),
                                                child: Semantics(
                                                    liveRegion: true,
                                                    child: Row(children: [
                                                      const Companion(
                                                          mood: CompanionMood
                                                              .reading,
                                                          size: 40),
                                                      const SizedBox(width: 14),
                                                      Expanded(
                                                          child: Text(
                                                              'Reading your notes…',
                                                              style: theme
                                                                  .textTheme
                                                                  .bodyLarge
                                                                  ?.copyWith(
                                                                      color: theme
                                                                          .colorScheme
                                                                          .onSurfaceVariant))),
                                                    ]))),
                                          if (_conversation.error != null)
                                            Padding(
                                                padding: const EdgeInsets.only(
                                                    top: 16),
                                                child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      const Companion(
                                                          mood: CompanionMood
                                                              .sorry,
                                                          size: 44),
                                                      const SizedBox(height: 8),
                                                      NotedStatus.error(
                                                          _conversation.error!,
                                                          onRetry: _conversation
                                                                  .canRetry
                                                              ? _conversation
                                                                  .retryLast
                                                              : null),
                                                    ])),
                                        ])),
                          // On a very small screen with large text it scrolls, so the
                          // conversation keeps some room.
                          ConstrainedBox(
                              constraints: BoxConstraints(
                                  maxHeight: constraints.maxHeight * .6),
                              child: SingleChildScrollView(
                                  reverse: true,
                                  child:
                                      _composer(context, notes, scopeLabel))),
                        ])))));
    if (widget.embedded) return content;
    return Scaffold(
      resizeToAvoidBottomInset: !widget.compact,
      backgroundColor: theme.scaffoldBackgroundColor,
      body: content,
    );
  }

  Widget _header(BuildContext context, List<NoteModel> notes) {
    final theme = Theme.of(context);
    final canPop = !widget.embedded && Navigator.of(context).canPop();
    final actions = [
      IconButton(
          tooltip: 'Chat history',
          onPressed: _conversation.isBusy ? null : _history,
          icon: const ReferenceIcon('history')),
      IconButton(
          tooltip: 'New chat',
          onPressed: _conversation.isBusy ? null : _newChat,
          icon: const ReferenceIcon('plus')),
    ];
    // In the editor's sheet the title and close button are the sheet's.
    if (widget.compact) {
      return _conversation.messages.isEmpty
          ? const SizedBox.shrink()
          : Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                  onPressed: _conversation.isBusy ? null : _newChat,
                  child: const Text('New chat')));
    }
    return Padding(
        padding: EdgeInsets.fromLTRB(canPop ? 8 : AppSpacing.gutter,
            widget.embedded ? 24 : 8, AppSpacing.gutter, 8),
        child: canPop
            ? Row(children: [
                IconButton(
                    tooltip: 'Back',
                    onPressed: () => Navigator.pop(context),
                    icon: const ReferenceIcon('back')),
                Expanded(
                    child: Semantics(
                        header: true,
                        child: Text('Noted AI',
                            style: theme.textTheme.titleLarge))),
                ...actions,
              ])
            : _conversation.messages.isEmpty && !_conversation.isBusy
                ? Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: actions.first)
                : NotedHeading('Noted AI', actions: actions));
  }

  Widget _question(BuildContext context, Map<String, dynamic> m) {
    final theme = Theme.of(context);
    return Align(
        alignment: Alignment.centerRight,
        child: ConstrainedBox(
            constraints: BoxConstraints(
                maxWidth: (MediaQuery.sizeOf(context).width * .78)
                    .clamp(0, 520)
                    .toDouble()),
            child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    borderRadius: const BorderRadius.only(
                        topLeft: Radius.circular(AppRadii.control),
                        topRight: Radius.circular(AppRadii.control),
                        bottomLeft: Radius.circular(AppRadii.control),
                        bottomRight: Radius.circular(5))),
                child: Text(m['text'] as String? ?? '',
                    style: theme.textTheme.bodyLarge))));
  }

  /// One line: the plus chooses notes, the arrow sends. What it reads shows
  /// only when that is not everything.
  Widget _composer(
      BuildContext context, List<NoteModel> notes, String scopeLabel) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final chips = _scopeChips(notes, scopeLabel);
    final caption = [
      if (!_conversation.historyEnabled) 'This chat is not saved.',
      if (_conversation.messages.isNotEmpty)
        'AI can be wrong. Check the cited notes.',
    ].join(' ');
    return Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Column(children: [
          Material(
              color: scheme.surface,
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(26),
                  // A place to type needs an edge that is easy to see.
                  side: BorderSide(
                      color: _inputFocus.hasFocus
                          ? scheme.primary
                          : scheme.outline)),
              child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (chips.isNotEmpty)
                          Padding(
                              padding: const EdgeInsets.fromLTRB(9, 7, 9, 0),
                              child: Wrap(
                                  spacing: 6, runSpacing: 6, children: chips)),
                        Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              IconButton(
                                  tooltip: 'Choose notes. Now: $scopeLabel',
                                  onPressed:
                                      _conversation.isBusy ? null : _pickScope,
                                  icon: const ReferenceIcon('plus', size: 20)),
                              Expanded(
                                  child: TextField(
                                      controller: _text,
                                      focusNode: _inputFocus,
                                      keyboardType: TextInputType.multiline,
                                      minLines: 1,
                                      maxLines: 4,
                                      textInputAction: TextInputAction.newline,
                                      style: theme.textTheme.bodyLarge
                                          ?.copyWith(
                                              fontSize: 16, height: 1.35),
                                      decoration: InputDecoration(
                                          hintText: _hint(chips.length),
                                          hintStyle: theme.textTheme.bodyLarge
                                              ?.copyWith(
                                                  fontSize: 16,
                                                  height: 1.35,
                                                  color:
                                                      scheme.onSurfaceVariant),
                                          filled: false,
                                          border: InputBorder.none,
                                          enabledBorder: InputBorder.none,
                                          focusedBorder: InputBorder.none,
                                          isDense: true,
                                          contentPadding:
                                              const EdgeInsets.symmetric(
                                                  vertical: 12)))),
                              _sendButton(theme),
                            ]),
                      ]))),
          if (caption.isNotEmpty) ...[
            const SizedBox(height: 6),
            Semantics(
                liveRegion: true,
                child: Text(caption,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall)),
          ]
        ]));
  }

  String _hint(int chosen) => _conversation.messages.isNotEmpty
      ? 'Ask a follow-up'
      : widget.compact && chosen == 0
          ? 'Ask about this note'
          : chosen == 0
              ? 'Ask all your notes'
              : 'Ask about ${chosen == 1 ? 'this' : 'these'}';

  Widget _sendButton(ThemeData theme) => ValueListenableBuilder(
      valueListenable: _text,
      builder: (context, text, _) {
        final busy = _conversation.isBusy;
        final ready = busy || text.text.trim().isNotEmpty;
        return IconButton(
            tooltip: busy ? 'Stop generating' : 'Send',
            onPressed: !ready
                ? null
                : busy
                    ? _conversation.stop
                    : () => _send(_text.text),
            // 34 to look at, 44 to tap. Grey until there is something to send.
            icon: AnimatedContainer(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 140),
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: theme.colorScheme.onSurface
                        .withValues(alpha: ready ? 1 : .08)),
                child: ReferenceIcon(busy ? 'stop' : 'arrow-up',
                    size: 16,
                    color: ready
                        ? theme.scaffoldBackgroundColor
                        : theme.colorScheme.onSurfaceVariant)),
            padding: EdgeInsets.zero);
      });

  /// What was chosen, each with a cross that takes it away again. Nothing for
  /// everything, and nothing for the note that is open anyway.
  List<Widget> _scopeChips(List<NoteModel> notes, String label) {
    final scope = _conversation.scope;
    final home = widget.compact
        ? {'kind': 'notes', 'ids': widget.initialNoteIds ?? const <String>[]}
        : const {'kind': 'all'};
    if (scope['kind'] == 'all') return const [];
    Widget chip(String label, VoidCallback remove, [String? color]) =>
        _ReferenceChip(label,
            color: color, onRemove: _conversation.isBusy ? null : remove);
    if (scope['kind'] != 'notes') {
      return [chip(label, () => _conversation.setScope(home))];
    }
    final ids =
        (scope['ids'] as List? ?? const []).whereType<String>().toList();
    if (widget.compact && listEquals(ids, widget.initialNoteIds)) {
      return const [];
    }
    final chosen = [
      for (final note in notes)
        if (ids.contains(note.noteId)) note
    ];
    if (ids.length > aiScopeLimit || chosen.length < ids.length) {
      return [chip(label, () => _conversation.setScope(home))];
    }
    return [
      for (final note in chosen)
        chip(_title(note), () {
          final rest = [
            for (final id in ids)
              if (id != note.noteId) id
          ];
          _conversation
              .setScope(rest.isEmpty ? home : {'kind': 'notes', 'ids': rest});
        }, note.color)
    ];
  }

  static const _actions = AiPromptCatalog.businessActions;

  static const _noteActions = AiPromptCatalog.noteActions;

  /// The tab before the first question. It starts from the bottom, where the
  /// thumb and the field are, and scrolls when it does not fit.
  Widget _start(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
            // Starts at the end that is near the thumb.
            reverse: true,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.gutter),
            child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _speaking(context),
                      const SizedBox(height: 12),
                      Semantics(
                          header: true,
                          child: Text('Ask your notes',
                              style: theme.textTheme.headlineMedium)),
                      const SizedBox(height: 6),
                      Text(
                          'Noted AI reads only the notes you choose. Nothing is saved until you save it.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant)),
                      const SizedBox(height: 20),
                      for (var i = 0; i < _actions.length; i += 2)
                        Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: IntrinsicHeight(
                                child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                  for (final (k, action)
                                      in _actions.skip(i).take(2).indexed) ...[
                                    if (k > 0) const SizedBox(width: 8),
                                    Expanded(
                                        child: NotedTile(
                                            icon: action.$3,
                                            label: action.$1,
                                            onTap: () => _send(action.$2))),
                                  ],
                                ]))),
                      const SizedBox(height: 6),
                    ]))));
  }

  /// The companion, with what it noticed beside it.
  Widget _speaking(BuildContext context) {
    final theme = Theme.of(context);
    final found = aiSuggestion(context.watch<NoteViewModel>().notes, _tasks,
        now: DateTime.now(), uid: _optionalAuth(listen: false)?.user?.uid);
    return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
      const Companion(),
      if (found != null) ...[
        const SizedBox(width: 8),
        Flexible(
            child: Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Semantics(
                    button: true,
                    child: Material(
                        color: AppColors.noteColor(theme.brightness, 'lav'),
                        clipBehavior: Clip.antiAlias,
                        borderRadius: const BorderRadius.only(
                            topLeft: Radius.circular(18),
                            topRight: Radius.circular(18),
                            bottomRight: Radius.circular(18),
                            bottomLeft: Radius.circular(5)),
                        child: InkWell(
                            onTap: () => _follow(found),
                            child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(14, 11, 14, 11),
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(found.text,
                                          style: theme.textTheme.bodyMedium
                                              ?.copyWith(height: 1.35)),
                                      const SizedBox(height: 4),
                                      Text(found.action,
                                          style: theme.textTheme.bodyMedium
                                              ?.copyWith(
                                                  height: 1.35,
                                                  fontWeight: FontWeight.w600)),
                                    ]))))))),
      ],
    ]);
  }

  Future<void> _follow(AiSuggestion found) async {
    final task = found.task;
    if (task != null) {
      await Navigator.push(
          context,
          MaterialPageRoute<void>(
              builder: (_) => OrganizationTaskPage(
                  taskId: task.id,
                  roomId: task.roomId,
                  organizationId: task.organizationId)));
      if (mounted) unawaited(_lookAround());
      return;
    }
    _conversation.setScope({'kind': 'notes', 'ids': found.noteIds});
    await _send(found.prompt!);
  }

  List<MyTask> _tasks = const [];
  bool _hasTeams = false;

  /// What the companion can point out, and whether tasks have a place to go.
  Future<void> _lookAround() async {
    final repository = OrganizationTaskRepository();
    if (widget.compact || repository.userId == null) return;
    try {
      final (tasks, teams) = await (
        repository.myTasks(),
        OrganizationRepository().list(),
      ).wait;
      if (!mounted) return;
      setState(() {
        _tasks = tasks;
        _hasTeams = teams.any((team) => !team.isArchived);
      });
    } catch (_) {
      // It then only speaks about notes.
    }
  }

  /// The same inside one note, where it is a short list.
  Widget _noteStart(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (widget.selection?.isNotEmpty == true) ...[
          const NotedLabel('Edit selection'),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final action in AiPromptCatalog.selectionActions)
              NotedChip(action,
                  onTap: () => _send(AiPromptCatalog.selectionPrompt(action),
                      inline: true)),
          ]),
          const SizedBox(height: 16),
        ],
        NotedSection(children: [
          for (final (label, prompt) in _noteActions)
            NotedRow(title: label, chevron: false, onTap: () => _send(prompt)),
        ]),
      ]);

  /// An answer with the question it belongs to. A saved chat keeps them apart.
  Map<String, dynamic> _asked(Map<String, dynamic> m) {
    if (m['prompt'] is String) return m;
    final messages = _conversation.messages;
    final at = messages.indexWhere((other) => identical(other, m));
    return {...m, 'prompt': at > 0 ? messages[at - 1]['text'] : null};
  }

  Widget _answer(
      BuildContext context, Map<String, dynamic> m, List<NoteModel> notes) {
    final blocks = m['blocks'] as List? ?? [],
        sources = (m['sources'] as List? ?? []).whereType<String>().toSet();
    final visibleSources =
        notes.where((n) => sources.contains(n.noteId)).toList();
    final hasCards =
        blocks.whereType<Map>().any((block) => block['t'] == 'cards');
    final related = aiAnswerKind(_asked(m)) == 'related';
    final showSources =
        related || context.watch<SettingsViewModel>().settings.aiSources;
    final uid = _optionalAuth(listen: false)?.user?.uid ?? '';
    final target = sources.length == 1 &&
            visibleSources.length == 1 &&
            visibleSources.single.canEdit(uid)
        ? visibleSources.single
        : null;
    // Inside a note the answer belongs there first.
    final step = hasCards || widget.onInsert != null || m['inline'] == true
        ? AiNextStep.none
        : aiNextStep(_asked(m), hasTeams: _hasTeams, oneNote: target != null);
    final theme = Theme.of(context);
    final inline = m['inline'] == true && widget.onInlineEdit != null;
    Future<void> copy() async {
      await Clipboard.setData(ClipboardData(text: blocksMarkdown(blocks)));
      if (context.mounted) notedToast(context, 'Copied');
    }

    // Plain text on the page, then one line: what the answer is for, copy,
    // everything else, and where it comes from.
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (m['inline'] == true && widget.selection != null) ...[
        const NotedLabel('Before'),
        const SizedBox(height: 4),
        Text(widget.selection!,
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: 14),
        const NotedLabel('After'),
        const SizedBox(height: 4),
      ],
      AiBlocks(blocks: blocks),
      if (related && visibleSources.isNotEmpty) ...[
        const SizedBox(height: 8),
        NotedSection(children: [
          for (final n in visibleSources)
            NoteRow(n, onTap: () => openNote(context, n)),
        ]),
      ],
      if (showSources && visibleSources.length < sources.length)
        Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('Some cited notes are no longer available.',
                style: theme.textTheme.bodySmall)),
      const SizedBox(height: 10),
      if (inline && !hasCards)
        Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              for (final replace in [true, false])
                NotedPill(replace ? 'Replace' : 'Insert below', filled: replace,
                    onPressed: () {
                  final applied =
                      widget.onInlineEdit!(blocksMarkdown(blocks), replace);
                  notedToast(
                      context,
                      applied
                          ? 'Updated your note'
                          : 'The note changed. Select the text again.',
                      undo: applied ? widget.onUndoEdit : null);
                }),
            ])),
      LayoutBuilder(builder: (context, constraints) {
        // Large text leaves no room beside the button, so the source goes
        // below it.
        final large = MediaQuery.textScalerOf(context).scale(10) > 13;
        final from = !showSources || related || visibleSources.isEmpty
            ? null
            : TextButton(
                onPressed: () => _openSources(visibleSources),
                style: TextButton.styleFrom(
                    padding: const EdgeInsets.only(left: 8),
                    foregroundColor: theme.colorScheme.onSurfaceVariant,
                    textStyle:
                        theme.textTheme.bodySmall?.copyWith(fontSize: 13)),
                child: Text(
                    visibleSources.length == 1
                        ? _title(visibleSources.single)
                        : '${visibleSources.length} sources',
                    semanticsLabel: visibleSources.length == 1
                        ? 'Source: ${_title(visibleSources.single)}'
                        : null,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis));
        Widget button(Widget child) => ConstrainedBox(
            constraints: BoxConstraints(maxWidth: constraints.maxWidth - 96),
            child: child);
        final line = Row(children: [
          if (widget.onInsert != null && m['inline'] != true && !hasCards)
            button(NotedPill(_added.contains(m) ? 'Added' : 'Insert into note',
                filled: true,
                icon: _added.contains(m) ? 'check' : null,
                onPressed: _added.contains(m)
                    ? null
                    : () {
                        setState(() => _added.add(m));
                        widget.onInsert!(blocksMarkdown(blocks));
                        notedToast(context, 'Added to your note',
                            undo: widget.onUndoEdit == null
                                ? null
                                : () {
                                    widget.onUndoEdit!();
                                    if (mounted) {
                                      setState(() => _added.remove(m));
                                    }
                                  });
                      }))
          else if (step != AiNextStep.none)
            button(_mainButton(context, m, step, target)),
          Transform.translate(
              // Without a button the first icon starts where the text does.
              offset: Offset(
                  step == AiNextStep.none && widget.onInsert == null ? -13 : 2,
                  0),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                    tooltip: 'Copy',
                    onPressed: copy,
                    icon: ReferenceIcon('copy',
                        size: 17, color: theme.colorScheme.onSurfaceVariant)),
                NotedMenuButton<String>(
                    tooltip: 'More about this answer',
                    quiet: true,
                    options: [
                      if (!hasCards && step != AiNextStep.save)
                        NotedOption(
                            'save',
                            _saved.contains(m)
                                ? 'Saved as a note'
                                : 'Save as note',
                            icon: _saved.contains(m) ? 'check' : 'doc',
                            enabled: !_saved.contains(m)),
                      NotedOption('retry', 'Try again',
                          icon: 'refresh', enabled: !_conversation.isBusy),
                      NotedOption('up', 'Helpful',
                          icon: 'up', selected: m['fb'] == 'up', gap: true),
                      NotedOption('down', 'Not helpful',
                          icon: 'down', selected: m['fb'] == 'down'),
                    ],
                    onSelected: (choice) => switch (choice) {
                          'save' => _save(m),
                          'retry' => _send(
                              m['prompt'] as String? ??
                                  _conversation.lastPrompt ??
                                  'Summarize this',
                              retry: true,
                              inline: m['inline'] == true),
                          _ => _feedback(m, choice),
                        }),
              ])),
          if (from != null && !large)
            Expanded(
                child: Align(
                    alignment: AlignmentDirectional.centerEnd, child: from)),
        ]);
        return from == null || !large
            ? line
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [line, from]);
      }),
    ]);
  }

  static String _title(NoteModel note) =>
      note.title.trim().isEmpty ? 'Untitled' : note.title;

  /// Where an answer comes from. One note opens at once.
  Future<void> _openSources(List<NoteModel> notes) async {
    if (notes.length == 1) return openNote(context, notes.single);
    final picked = await showNotedSheet<NoteModel>(context,
        title: 'Sources',
        builder: (context) => NotedSection(children: [
              for (final note in notes)
                NoteRow(note, onTap: () => Navigator.pop(context, note)),
            ]));
    if (picked != null && mounted) openNote(context, picked);
  }

  /// The one thing this answer is most useful for.
  Widget _mainButton(BuildContext context, Map<String, dynamic> m,
      AiNextStep step, NoteModel? target) {
    final blocks = m['blocks'] as List? ?? const [];
    final items = aiOpenItems(blocks);
    final done = _added.contains(m) || _saved.contains(m);
    return switch (step) {
      AiNextStep.tasks => NotedPill(
          done ? 'Added to tasks' : 'Add ${pluralize(items.length, 'task')}',
          filled: true,
          icon: done ? 'check' : null,
          onPressed: _added.contains(m) ? null : () => _makeTasks(m, items)),
      AiNextStep.share => NotedPill('Share update',
          filled: true,
          onPressed: () => SharePlus.instance.share(ShareParams(
              text: MarkdownFormatter.toPlainText(blocksMarkdown(blocks))))),
      AiNextStep.addToNote => NotedPill(
          _added.contains(m) ? 'Added' : 'Add to note',
          filled: true,
          icon: _added.contains(m) ? 'check' : null,
          onPressed: _added.contains(m) ? null : () => _addTo(target!, m)),
      AiNextStep.save => NotedPill(
          _saved.contains(m)
              ? 'Saved'
              : items.isEmpty
                  ? 'Save as note'
                  : 'Save as checklist',
          filled: true,
          icon: _saved.contains(m) ? 'check' : null,
          onPressed: _saved.contains(m) ? null : () => _save(m)),
      AiNextStep.none => const SizedBox.shrink(),
    };
  }

  Future<void> _makeTasks(Map<String, dynamic> m, List<String> items) async {
    final result = await showAiTasks(context, items);
    if (result == null || !mounted) return;
    setState(() => _added.add(m));
    notedToast(
        context, '${pluralize(result.count, 'task')} in ${result.roomName}',
        actionLabel: 'Open room',
        onAction: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
                settings: RouteSettings(name: orgRoomRouteName(result.roomId)),
                builder: (_) => OrganizationHierarchyPage(
                    repository: OrganizationRepository(),
                    organizationId: result.organizationId,
                    channelId: result.channelId,
                    roomId: result.roomId))));
  }

  /// Adds the answer below what the note says now, and can take it back.
  Future<void> _addTo(NoteModel target, Map<String, dynamic> m) async {
    setState(() => _added.add(m));
    final repository = NoteRepository();
    final page = Navigator.of(context).context;
    void undone() {
      if (mounted) {
        setState(() => _added.remove(m));
      }
    }

    try {
      final before = await repository.getNoteById(target.noteId);
      if (before == null) throw StateError('The note is gone.');
      final content = DocumentCodec.append(
          before.content, blocksMarkdown(m['blocks'] as List? ?? const []));
      await repository.updateNote(before.copyWith(content: content),
          base: before);
      if (!page.mounted) return;
      notedToast(page, 'Added to your note', undo: () async {
        try {
          final now = await repository.getNoteById(target.noteId);
          if (now == null || now.content != content) {
            if (page.mounted) {
              notedToast(page, 'The note changed since. Open it to edit.');
            }
            return;
          }
          await repository.updateNote(now.copyWith(content: before.content),
              base: now);
          undone();
        } catch (_) {
          if (page.mounted) notedToast(page, 'Couldn’t undo. Open the note.');
        }
      });
    } catch (_) {
      undone();
      if (page.mounted) notedToast(page, 'Couldn’t add to the note.');
    }
  }

  /// What to ask next, below the newest answer.
  Widget _followUps(Map<String, dynamic> m) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Text('Next',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(fontSize: 13))),
            for (final (label, prompt) in aiFollowUps(aiAnswerKind(_asked(m))))
              NotedPill(label, onPressed: () => _send(prompt)),
          ]));

  Future<void> _pickScope() async {
    final scope = await showAiScope(context, _conversation.scope);
    if (scope != null && mounted) _conversation.setScope(scope);
  }

  Future<void> _history() async {
    if (_conversation.boundUserId == null) return;
    final history = _conversation.watchHistory();
    await showNotedSheet<void>(context,
        title: 'Chat history',
        tall: true,
        builder: (context) => StreamBuilder<List<Map<String, dynamic>>>(
            stream: history,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Padding(
                    padding: EdgeInsets.all(AppSpacing.gutter),
                    child: NotedStatus.error('Couldn’t load chat history.'));
              }
              final chats = snapshot.data;
              if (chats == null) {
                return const NotedStatus.loading('Loading chats');
              }
              if (chats.isEmpty) {
                return const NotedStatus.empty('No saved chats yet',
                    message: 'Chats are saved here while chat history is on.');
              }
              return ListView(padding: AppSpacing.sheet, children: [
                for (final chat in chats)
                  NotedRow(
                      title: chat['title'] as String? ?? 'New chat',
                      chevron: false,
                      trailing: NotedMenuButton<bool>(
                          tooltip: 'Manage chat',
                          options: const [
                            NotedOption(false, 'Rename chat'),
                            NotedOption(true, 'Delete chat', danger: true),
                          ],
                          onSelected: (delete) => delete
                              ? _deleteChat(context, chat)
                              : _renameChat(context, chat)),
                      onTap: () => _openChat(context, chat)),
              ]);
            }));
  }

  Future<void> _renameChat(
      BuildContext context, Map<String, dynamic> chat) async {
    final title = await showDialog<String>(
        context: context,
        builder: (_) => TextControllerScope(
            text: chat['title'] as String? ?? '',
            builder: (context, edit) => AlertDialog(
                    title: const Text('Rename chat'),
                    content: NotedField(
                        controller: edit,
                        label: 'Chat name',
                        maxLength: 200,
                        autofocus: true),
                    actions: [
                      NotedButton('Cancel',
                          kind: NotedButtonKind.quiet,
                          expand: false,
                          onPressed: () => Navigator.pop(context)),
                      NotedButton('Save',
                          expand: false,
                          onPressed: () =>
                              Navigator.pop(context, edit.text.trim())),
                    ])));
    if (title == null || title.isEmpty) return;
    final renamed =
        await _conversation.renameChat(chat['id'] as String? ?? '', title);
    if (!renamed && context.mounted) notedToast(context, 'Couldn’t rename.');
  }

  Future<void> _deleteChat(
      BuildContext context, Map<String, dynamic> chat) async {
    final confirmed = await notedConfirm(context,
        title: 'Delete this chat?',
        message:
            'This permanently removes this conversation from your saved chat history.',
        confirmLabel: 'Delete',
        destructive: true);
    if (!confirmed || !context.mounted) return;
    final deleted = await _conversation.deleteChat(chat['id'] as String? ?? '');
    if (!deleted && context.mounted) {
      notedToast(context, 'Couldn’t delete chat.');
    }
  }

  Future<void> _openChat(
      BuildContext context, Map<String, dynamic> chat) async {
    final route = ModalRoute.of(context);
    final result = await _conversation.openChat(
      isSelectionActive: () => mounted && route?.isCurrent == true,
      chatId: chat['id'] as String? ?? '',
      scope: chat['scope'] is Map
          ? Map<String, dynamic>.from(chat['scope'] as Map)
          : null,
    );
    if (!mounted || !context.mounted || route?.isCurrent != true) return;
    if (result == AiHistoryOpenResult.opened) {
      Navigator.pop(context);
      _showNewest();
    } else if (result == AiHistoryOpenResult.failed) {
      notedToast(context, 'Couldn’t open chat.');
    }
  }
}

/// A note or group that the question is about.
class _ReferenceChip extends StatelessWidget {
  const _ReferenceChip(this.label, {this.color, required this.onRemove});
  final String label;
  final String? color;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
        button: true,
        label: 'Remove $label',
        excludeSemantics: true,
        onTap: onRemove,
        child: Material(
            color: theme.colorScheme.surfaceContainerHighest,
            shape: const StadiumBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
                onTap: onRemove,
                child: Padding(
                    padding: const EdgeInsets.fromLTRB(11, 7, 9, 7),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      if (color != null) ...[
                        NoteDot(color!, inset: 0),
                        const SizedBox(width: 7),
                      ],
                      Flexible(
                          child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 190),
                              child: Text(label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium
                                      ?.copyWith(fontSize: 13, height: 1.3)))),
                      const SizedBox(width: 6),
                      ReferenceIcon('x',
                          size: 12, color: theme.colorScheme.onSurfaceVariant),
                    ])))));
  }
}
