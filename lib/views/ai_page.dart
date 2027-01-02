import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../models/note_model.dart';
import 'workspaces_page.dart';
import '../repositories/ai_repository.dart';
import '../utils/app_tokens.dart';
import '../utils/ai_prompts.dart';
import '../utils/note_navigation.dart';
import '../viewmodels/ai_conversation_viewmodel.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../viewmodels/note_viewmodel.dart';
import '../viewmodels/settings_viewmodel.dart';
import '../widgets/empty_state.dart';
import '../widgets/noted_ui.dart';
import '../widgets/text_controller_scope.dart';
import '../widgets/reference_icon.dart';
import '../widgets/ai_blocks.dart';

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
    _consumedPrefill = widget.prefillToken;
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
      _toBottom();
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

  void _toBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) {
        final end = _scroll.position.maxScrollExtent;
        if (MediaQuery.disableAnimationsOf(context)) {
          _scroll.jumpTo(end);
        } else {
          _scroll.animateTo(end,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut);
        }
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

  Future<void> _save(List<dynamic> blocks, String? intent) async {
    final user = context.read<AuthViewModel>().user;
    if (user == null) return;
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
    if (mounted) {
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
                  child: EmptyState(
                      title: 'Noted AI is off',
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
    final scopeCount = _conversation.scope['kind'] == 'workspace'
        ? null
        : _conversation.scopedNotes(notes).length;
    final messages = _conversation.messages;
    final content = SafeArea(
        bottom: widget.compact,
        child: Center(
            child: ConstrainedBox(
                constraints:
                    const BoxConstraints(maxWidth: AppSpacing.maxContentWidth),
                child: Column(children: [
                  _header(context, notes),
                  Expanded(
                      child: ListView(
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
                        if (messages.isEmpty && !_conversation.isBusy)
                          _welcome(context),
                        for (final (i, m) in messages.indexed)
                          Padding(
                              padding: const EdgeInsets.only(top: 16),
                              child: m['role'] == 'user'
                                  ? _question(context, m)
                                  : Semantics(
                                      liveRegion: i == messages.length - 1,
                                      child: m['stopped'] == true
                                          ? Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                  Text(
                                                      'Stopped. Nothing was written.',
                                                      style: theme.textTheme
                                                          .bodySmall),
                                                  Row(children: [
                                                    TextButton.icon(
                                                        onPressed: _conversation
                                                                .canRetry
                                                            ? _conversation
                                                                .retryLast
                                                            : null,
                                                        icon: const ReferenceIcon(
                                                            'refresh',
                                                            size: 16),
                                                        label: const Text(
                                                            'Retry')),
                                                    TextButton.icon(
                                                        onPressed:
                                                            _editLastPrompt,
                                                        icon: const ReferenceIcon(
                                                            'edit',
                                                            size: 16),
                                                        label:
                                                            const Text('Edit'))
                                                  ])
                                                ])
                                          : _answer(context, m, notes))),
                        if (_conversation.isBusy)
                          Padding(
                              padding: const EdgeInsets.only(top: 16),
                              child: Semantics(
                                  liveRegion: true,
                                  child: SurfacePanel(
                                      child: Row(children: [
                                    const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            semanticsLabel:
                                                'Waiting for Noted AI')),
                                    const SizedBox(width: 12),
                                    Expanded(
                                        child: Text(
                                            'Reading your notes and drafting an answer…',
                                            style: theme.textTheme.bodyMedium))
                                  ])))),
                        if (_conversation.error != null)
                          Padding(
                              padding: const EdgeInsets.only(top: 16),
                              child: InlineError(_conversation.error!,
                                  onRetry: _conversation.canRetry
                                      ? _conversation.retryLast
                                      : null)),
                        if (!_conversation.isBusy &&
                            _conversation.hasAssistantAnswer)
                          Padding(
                              padding: const EdgeInsets.only(top: 16),
                              child: Wrap(spacing: 8, runSpacing: 8, children: [
                                for (final p in [
                                  'Extract action items',
                                  'Find related notes'
                                ])
                                  ActionChip(
                                      label: Text(p), onPressed: () => _send(p))
                              ])),
                      ])),
                  _composer(context, scopeLabel, scopeCount),
                ]))));
    if (widget.embedded) return content;
    return Scaffold(
      resizeToAvoidBottomInset: !widget.compact,
      backgroundColor: theme.scaffoldBackgroundColor,
      body: content,
    );
  }

  Widget _header(BuildContext context, List<NoteModel> notes) {
    final theme = Theme.of(context);
    final canPop =
        !widget.embedded && !widget.compact && Navigator.of(context).canPop();
    return Padding(
        padding: EdgeInsets.fromLTRB(
            canPop
                ? 8
                : widget.compact
                    ? AppSpacing.sheetGutter
                    : AppSpacing.gutter,
            widget.compact ? 0 : 12,
            12,
            8),
        child: Row(children: [
          if (canPop)
            IconButton(
                tooltip: 'Back',
                onPressed: () => Navigator.pop(context),
                icon: const ReferenceIcon('back')),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Semantics(
                    header: true,
                    child: Text('Noted AI',
                        style: widget.compact
                            ? theme.textTheme.titleMedium
                            : theme.textTheme.titleLarge)),
                if (widget.compact)
                  Text(_conversation.scopeLabel(notes, compact: true),
                      style: theme.textTheme.bodySmall)
              ])),
          if (!widget.compact)
            IconButton(
                tooltip: 'Chat history',
                onPressed: _conversation.isBusy ? null : _history,
                icon: const ReferenceIcon('history')),
          IconButton(
              tooltip: 'New chat',
              onPressed: _conversation.isBusy ? null : _newChat,
              icon: const ReferenceIcon('plus')),
          if (widget.compact)
            IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.pop(context),
                icon: const ReferenceIcon('x'))
        ]));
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
                    color: theme.colorScheme.onSurface,
                    borderRadius: const BorderRadius.only(
                        topLeft: Radius.circular(AppRadii.control),
                        topRight: Radius.circular(AppRadii.control),
                        bottomLeft: Radius.circular(AppRadii.control),
                        bottomRight: Radius.circular(5))),
                child: Text(m['text'] as String? ?? '',
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: theme.scaffoldBackgroundColor)))));
  }

  Widget _composer(BuildContext context, String scopeLabel, int? scopeCount) {
    final theme = Theme.of(context);
    return Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Column(children: [
          SurfacePanel(
              padding: const EdgeInsets.all(6),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                        controller: _text,
                        focusNode: _inputFocus,
                        autofocus: false,
                        keyboardType: TextInputType.multiline,
                        minLines: 1,
                        maxLines: 4,
                        textInputAction: TextInputAction.newline,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                            hintText: widget.compact
                                ? 'Ask about this note'
                                : 'Ask about your notes',
                            filled: false,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            isDense: true,
                            contentPadding:
                                const EdgeInsets.fromLTRB(10, 10, 10, 8))),
                    Row(children: [
                      Flexible(
                        child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Align(
                                    alignment:
                                        AlignmentDirectional.centerStart,
                                    child: Tooltip(
                                        message:
                                            'Choose which notes Noted AI reads',
                                        child: TextButton(
                                            onPressed:
                                                _conversation.isBusy
                                                    ? null
                                                    : _pickScope,
                                            style: TextButton.styleFrom(
                                                backgroundColor: theme
                                                    .colorScheme
                                                    .surfaceContainerHighest,
                                                foregroundColor: theme
                                                    .colorScheme.onSurface,
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 10)),
                                            child: Row(
                                                mainAxisSize:
                                                    MainAxisSize.min,
                                                children: [
                                                  const ReferenceIcon('doc',
                                                      size: 14),
                                                  const SizedBox(width: 6),
                                                  Flexible(
                                                      child: Text(
                                                          scopeCount == null
                                                              ? scopeLabel
                                                              : '$scopeLabel · $scopeCount',
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: theme
                                                              .textTheme
                                                              .labelSmall
                                                              ?.copyWith(
                                                                  color: theme
                                                                      .colorScheme
                                                                      .onSurface))),
                                                  const SizedBox(width: 2),
                                                  const ReferenceIcon(
                                                      'chevronDown',
                                                      size: 14),
                                                ])))),
                              ),
                              if (!_conversation.historyEnabled) ...[
                                const SizedBox(width: 6),
                                Semantics(
                                    liveRegion: true,
                                    label:
                                        'Chat history is off. New messages are not saved.',
                                    excludeSemantics: true,
                                    child: Tooltip(
                                        message:
                                            'Chat history is off. New messages are not saved.',
                                        child: Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 8, vertical: 5),
                                            decoration: BoxDecoration(
                                                color: theme.colorScheme
                                                    .surfaceContainerHighest,
                                                borderRadius:
                                                    BorderRadius.circular(
                                                        AppRadii.pill)),
                                            child: Text('Not saving',
                                                style: theme
                                                    .textTheme.labelSmall
                                                    ?.copyWith(
                                                        color: theme
                                                            .colorScheme
                                                            .onSurfaceVariant))))),
                              ],
                            ]),
                      ),
                      const SizedBox(width: 8),
                      SizedBox.square(
                          dimension: 44,
                          child: IconButton.filled(
                              tooltip: _conversation.isBusy
                                  ? 'Stop generating'
                                  : 'Send',
                              onPressed: _conversation.isBusy
                                  ? _conversation.stop
                                  : _text.text.trim().isEmpty
                                      ? null
                                      : () => _send(_text.text),
                              style: IconButton.styleFrom(
                                  backgroundColor: theme.colorScheme.primary,
                                  foregroundColor: theme.colorScheme.onPrimary),
                              icon: ReferenceIcon(
                                  _conversation.isBusy ? 'stop' : 'arrow',
                                  size: 16))),
                    ]),
                  ])),
          const SizedBox(height: 6),
          Text('AI can be wrong. Check the cited notes.',
              textAlign: TextAlign.center, style: theme.textTheme.bodySmall)
        ]));
  }

  static const _actions = AiPromptCatalog.businessActions;

  static const _noteActions = AiPromptCatalog.noteActions;

  Widget _welcome(BuildContext context) {
    final theme = Theme.of(context);
    if (widget.compact) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (widget.selection?.isNotEmpty == true) ...[
          Text('Edit selection', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final action in AiPromptCatalog.selectionActions)
              ActionChip(
                  label: Text(action),
                  onPressed: () => _send(
                      AiPromptCatalog.selectionPrompt(action),
                      inline: true)),
          ]),
          const SizedBox(height: 16),
        ],
        Text('For this note', style: theme.textTheme.titleSmall),
        for (final (label, prompt) in _noteActions)
          NotedListTile(title: label, onTap: () => _send(prompt)),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 8),
      Text('What do you need from your notes?',
          style: theme.textTheme.headlineSmall),
      const SizedBox(height: 6),
      Text(
          'Answers use only the notes you choose and cite them. Nothing changes until you save it.',
          style: theme.textTheme.bodyMedium
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      const SizedBox(height: 20),
      SurfacePanel(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(children: [
            for (final (i, a) in _actions.indexed) ...[
              if (i > 0) const Divider(indent: 56),
              NotedListTile(
                  leading: ReferenceIcon(a.$4,
                      size: 20, color: theme.colorScheme.onSurfaceVariant),
                  title: a.$1,
                  subtitle: a.$2,
                  onTap: () => _send(a.$3)),
            ],
          ])),
    ]);
  }

  Widget _answer(
      BuildContext context, Map<String, dynamic> m, List<NoteModel> notes) {
    final blocks = m['blocks'] as List? ?? [],
        sources = (m['sources'] as List? ?? []).whereType<String>().toSet(),
        theme = Theme.of(context);
    final visibleSources =
        notes.where((n) => sources.contains(n.noteId)).toList();
    final hasCards =
        blocks.whereType<Map>().any((block) => block['t'] == 'cards');
    final showSources = context.watch<SettingsViewModel>().settings.aiSources;
    return SurfacePanel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Draft answer · not saved', style: theme.textTheme.bodySmall),
      const SizedBox(height: 10),
      if (m['inline'] == true && widget.selection != null) ...[
        Text('Before', style: theme.textTheme.labelLarge),
        const SizedBox(height: 6),
        Text(widget.selection!),
        const SizedBox(height: 16),
        Text('After', style: theme.textTheme.labelLarge),
        const SizedBox(height: 6),
      ],
      AiBlocks(blocks: blocks),
      if (m['inline'] == true && widget.onInlineEdit != null && !hasCards) ...[
        Wrap(spacing: 8, children: [
          for (final replace in [true, false])
            OutlinedButton(
                onPressed: () {
                  final applied =
                      widget.onInlineEdit!(blocksMarkdown(blocks), replace);
                  notedToast(
                      context,
                      applied
                          ? 'Updated your note'
                          : 'The note changed. Select the text again.',
                      undo: applied ? widget.onUndoEdit : null);
                },
                child: Text(replace ? 'Replace' : 'Insert below')),
          OutlinedButton(
              onPressed: () async {
                await Clipboard.setData(
                    ClipboardData(text: blocksMarkdown(blocks)));
                if (context.mounted) notedToast(context, 'Copied');
              },
              child: const Text('Copy')),
          OutlinedButton(
              onPressed: _conversation.isBusy
                  ? null
                  : () => _send(m['prompt'] as String? ?? '',
                      retry: true, inline: true),
              child: const Text('Try again')),
        ]),
      ],
      if (showSources && sources.isNotEmpty) ...[
        const SizedBox(height: 16),
        const Divider(),
        const SizedBox(height: 12),
        if (visibleSources.isNotEmpty)
          Text('Based on ${pluralize(visibleSources.length, 'note')}',
              style: theme.textTheme.bodySmall),
        if (visibleSources.length < sources.length) ...[
          const SizedBox(height: 4),
          Text('Some cited notes are no longer available.',
              style: theme.textTheme.bodySmall),
        ],
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final n in visibleSources)
            OutlinedButton(
                onPressed: () => openNote(context, n),
                style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10)),
                child: Text(n.title.isEmpty ? 'Untitled' : n.title,
                    maxLines: 1, overflow: TextOverflow.ellipsis))
        ])
      ],
      if (widget.onInsert != null && m['inline'] != true && !hasCards) ...[
        const SizedBox(height: 12),
        SizedBox(
            width: double.infinity,
            child: FilledButton(
                onPressed: () async {
                  final ok = await notedConfirm(context,
                      title: 'Insert into note?',
                      message: 'This answer is added to the end of your note.',
                      confirmLabel: 'Insert');
                  if (ok) {
                    widget.onInsert!(blocksMarkdown(blocks));
                    if (context.mounted) {
                      notedToast(context, 'Added to your note',
                          undo: widget.onUndoEdit);
                    }
                  }
                },
                child: const Text('Insert into note')))
      ],
      const SizedBox(height: 8),
      Wrap(
          spacing: 0,
          runSpacing: 0,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (m['inline'] != true || widget.onInlineEdit == null || hasCards)
              TextButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(
                        ClipboardData(text: blocksMarkdown(blocks)));
                    if (context.mounted) notedToast(context, 'Copied');
                  },
                  icon: const ReferenceIcon('copy', size: 15),
                  label: const Text('Copy')),
            if (!hasCards)
              TextButton.icon(
                  onPressed: () => _save(blocks, m['intent'] as String?),
                  icon: const ReferenceIcon('doc', size: 15),
                  label: const Text('Save as note')),
            if (m['inline'] != true || widget.onInlineEdit == null || hasCards)
              IconButton(
                  tooltip: 'Retry',
                  onPressed: _conversation.isBusy
                      ? null
                      : () => _send(
                          m['prompt'] as String? ??
                              _conversation.lastPrompt ??
                              'Summarize this',
                          retry: true,
                          inline: m['inline'] == true),
                  icon: const ReferenceIcon('refresh', size: 16)),
            Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(
                  tooltip: 'Helpful',
                  isSelected: m['fb'] == 'up',
                  onPressed: () => _feedback(m, 'up'),
                  icon: ReferenceIcon('up',
                      size: 16,
                      color:
                          m['fb'] == 'up' ? theme.colorScheme.primary : null)),
              IconButton(
                  tooltip: 'Not helpful',
                  isSelected: m['fb'] == 'down',
                  onPressed: () => _feedback(m, 'down'),
                  icon: ReferenceIcon('down',
                      size: 16,
                      color:
                          m['fb'] == 'down' ? theme.colorScheme.error : null))
            ])
          ]),
    ]));
  }

  Future<void> _pickScope() async {
    final notes = context.read<NoteViewModel>().notes;
    final selected = Set<String>.from(
        (_conversation.scope['ids'] as List? ?? []).whereType<String>());
    bool specific = false;
    final result = await notedSheet<Map<String, dynamic>>(context,
        label: 'Choose context',
        tall: true,
        builder: (context) => StatefulBuilder(
            builder: (context, setSheet) => Padding(
                padding: AppSpacing.sheet,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Expanded(
                            child: Text(
                                specific
                                    ? 'Choose notes'
                                    : 'What should Noted AI read?',
                                style: Theme.of(context).textTheme.titleLarge)),
                        IconButton(
                            tooltip: 'Close',
                            onPressed: () => Navigator.pop(context),
                            icon: const ReferenceIcon('x'))
                      ]),
                      Semantics(
                          liveRegion: true,
                          child: Text(
                              specific && selected.length >= 5
                                  ? 'You can choose up to 5 notes. Clear one to pick another.'
                                  : 'Noted AI only uses the notes you pick here.',
                              style: Theme.of(context).textTheme.bodySmall)),
                      const SizedBox(height: 12),
                      Expanded(
                          child: ListView(
                              children: specific
                                  ? [
                                      for (final n in notes)
                                        CheckboxListTile(
                                            value: selected.contains(n.noteId),
                                            title: Text(n.title.isEmpty
                                                ? 'Untitled'
                                                : n.title),
                                            subtitle: Text(n.category),
                                            onChanged: !selected
                                                        .contains(n.noteId) &&
                                                    selected.length >= 5
                                                ? null
                                                : (on) => setSheet(() {
                                                      if (on == true) {
                                                        selected.add(n.noteId);
                                                      } else {
                                                        selected
                                                            .remove(n.noteId);
                                                      }
                                                    }))
                                    ]
                                  : [
                                      ListTile(
                                          leading: const ReferenceIcon('notes'),
                                          title: const Text('All notes'),
                                          subtitle: Text(
                                              pluralize(notes.length, 'note')),
                                          onTap: () => Navigator.pop(
                                              context, {'kind': 'all'})),
                                      ListTile(
                                          leading:
                                              const ReferenceIcon('layers'),
                                          title: const Text('Workspace'),
                                          onTap: () => Navigator.pop(context,
                                              {'kind': 'workspace_pick'})),
                                      ListTile(
                                          leading: const ReferenceIcon('star'),
                                          title: const Text('Favorites'),
                                          subtitle: Text(pluralize(
                                              notes
                                                  .where((n) => n.isFavorite)
                                                  .length,
                                              'note')),
                                          onTap: () => Navigator.pop(
                                              context, {'kind': 'fav'})),
                                      ListTile(
                                          leading: const ReferenceIcon('check'),
                                          title: const Text('Specific notes'),
                                          subtitle: const Text('Pick up to 5'),
                                          onTap: () =>
                                              setSheet(() => specific = true)),
                                      Padding(
                                          padding: const EdgeInsets.only(
                                              top: 16, bottom: 8),
                                          child: Text('By category',
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .titleSmall)),
                                      for (final cat in notes
                                          .map((n) => n.category)
                                          .toSet())
                                        ListTile(
                                            title: Text(cat),
                                            onTap: () => Navigator.pop(context,
                                                {'kind': 'cat', 'cat': cat}))
                                    ])),
                      if (specific)
                        Padding(
                            padding: const EdgeInsets.only(bottom: 24, top: 12),
                            child: SizedBox(
                                width: double.infinity,
                                child: FilledButton(
                                    onPressed: selected.isEmpty
                                        ? null
                                        : () => Navigator.pop(context, {
                                              'kind': 'notes',
                                              'ids': selected.toList()
                                            }),
                                    child: Text(
                                        'Use ${pluralize(selected.length, 'note')}'))))
                    ]))));
    if (result?['kind'] == 'workspace_pick' && mounted) {
      final id = await pickWorkspace(context);
      if (id != null && mounted) {
        _conversation.setScope({'kind': 'workspace', 'id': id});
      }
    } else if (result != null && mounted) {
      _conversation.setScope(result);
    }
  }

  Future<void> _history() async {
    if (_conversation.boundUserId == null) return;
    final history = _conversation.watchHistory();
    await notedSheet<void>(context,
        label: 'Chat history',
        tall: true,
        builder: (context) =>
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                  padding: AppSpacing.page,
                  child: Text('Chat history',
                      style: Theme.of(context).textTheme.titleLarge)),
              Expanded(
                  child: StreamBuilder<List<Map<String, dynamic>>>(
                      stream: history,
                      builder: (context, snapshot) {
                        if (snapshot.hasError) {
                          return const Padding(
                              padding: EdgeInsets.all(AppSpacing.gutter),
                              child:
                                  InlineError('Couldn’t load chat history.'));
                        }
                        if (!snapshot.hasData) {
                          return const Center(
                              child: CircularProgressIndicator(
                                  semanticsLabel: 'Loading chats'));
                        }
                        final docs = snapshot.data!;
                        if (docs.isEmpty) {
                          return const Padding(
                              padding: EdgeInsets.all(AppSpacing.gutter),
                              child: EmptyState(
                                  title: 'No saved chats yet',
                                  message:
                                      'Chats with Noted AI are saved here while chat history is on.'));
                        }
                        return ListView(children: [
                          for (final d in docs)
                            ListTile(
                                title: Text(d['title'] as String? ?? 'New chat',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis),
                                subtitle: (d['scope'] is Map &&
                                        (d['scope'] as Map)['inline'] == true)
                                    ? const Text('From the editor')
                                    : null,
                                leading:
                                    const ReferenceIcon('history', size: 18),
                                trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                          tooltip: 'Rename chat',
                                          onPressed: () async {
                                            final title =
                                                await showDialog<String>(
                                                    context: context,
                                                    builder: (_) =>
                                                        TextControllerScope(
                                                        text: d['title']
                                                                as String? ??
                                                            '',
                                                        builder: (context,
                                                                edit) =>
                                                            AlertDialog(
                                                            title: const Text(
                                                                'Rename chat'),
                                                            content: TextField(
                                                                controller: edit,
                                                                decoration: const InputDecoration(
                                                                    labelText:
                                                                        'Chat name'),
                                                                maxLength: 200,
                                                                autofocus: true),
                                                            actions: [
                                                              TextButton(
                                                                  onPressed: () =>
                                                                      Navigator.pop(
                                                                          context),
                                                                  child: const Text(
                                                                      'Cancel')),
                                                              FilledButton(
                                                                  onPressed: () =>
                                                                      Navigator.pop(
                                                                          context,
                                                                          edit.text.trim()),
                                                                  child: const Text(
                                                                      'Save'))
                                                            ])));
                                            if (title?.isNotEmpty == true) {
                                              final renamed = await _conversation
                                                  .renameChat(
                                                      d['id'] as String? ?? '',
                                                      title!);
                                              if (!renamed &&
                                                  context.mounted) {
                                                notedToast(
                                                    context, 'Couldn’t rename.');
                                              }
                                            }
                                          },
                                          icon: const ReferenceIcon('edit',
                                              size: 16)),
                                      IconButton(
                                          tooltip: 'Delete chat',
                                          onPressed: () async {
                                            final confirmed = await notedConfirm(
                                                context,
                                                title: 'Delete this chat?',
                                                message:
                                                    'This permanently removes this conversation from your saved chat history.',
                                                confirmLabel: 'Delete',
                                                destructive: true);
                                            if (!confirmed ||
                                                !context.mounted) {
                                              return;
                                            }
                                            final deleted = await _conversation
                                                .deleteChat(
                                                    d['id'] as String? ?? '');
                                            if (!deleted &&
                                                context.mounted) {
                                              notedToast(context,
                                                  'Couldn’t delete chat.');
                                            }
                                          },
                                          icon:
                                              const ReferenceIcon('trash', size: 16))
                                    ]),
                                onTap: () async {
                                  final route = ModalRoute.of(context);
                                  final result = await _conversation.openChat(
                                    isSelectionActive: () =>
                                        mounted && route?.isCurrent == true,
                                    chatId: d['id'] as String? ?? '',
                                    scope: d['scope'] is Map
                                        ? Map<String, dynamic>.from(
                                            d['scope'] as Map)
                                        : null,
                                  );
                                  if (!mounted ||
                                      !context.mounted ||
                                      route?.isCurrent != true) {
                                    return;
                                  }
                                  if (result == AiHistoryOpenResult.opened) {
                                    Navigator.pop(context);
                                    _toBottom();
                                  } else if (result ==
                                      AiHistoryOpenResult.failed) {
                                    notedToast(context, 'Couldn’t open chat.');
                                  }
                                })
                        ]);
                      }))
            ]));
  }
}
