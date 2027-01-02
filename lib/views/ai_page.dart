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
                                                      style: theme
                                                          .textTheme.bodySmall),
                                                  Row(children: [
                                                    TextButton.icon(
                                                        onPressed: _conversation
                                                                .canRetry
                                                            ? _conversation
                                                                .retryLast
                                                            : null,
                                                        icon:
                                                            const ReferenceIcon(
                                                                'refresh',
                                                                size: 16),
                                                        label: const Text(
                                                            'Retry')),
                                                    TextButton.icon(
                                                        onPressed:
                                                            _editLastPrompt,
                                                        icon:
                                                            const ReferenceIcon(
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
                                  child: NotedSection(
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
                                        child: Text('Reading your notes…',
                                            style: theme.textTheme.bodyMedium))
                                  ])))),
                        if (_conversation.error != null)
                          Padding(
                              padding: const EdgeInsets.only(top: 16),
                              child: NotedStatus.error(_conversation.error!,
                                  onRetry: _conversation.canRetry
                                      ? _conversation.retryLast
                                      : null)),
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
          NotedSection(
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
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Flexible(
                            child: Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: Tooltip(
                                    message:
                                        'Choose which notes Noted AI reads',
                                    child: TextButton(
                                        onPressed: _conversation.isBusy
                                            ? null
                                            : _pickScope,
                                        style: TextButton.styleFrom(
                                            backgroundColor: theme.colorScheme
                                                .surfaceContainerHighest,
                                            foregroundColor:
                                                theme.colorScheme.onSurface,
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 10)),
                                        child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Flexible(
                                                  child: Text(
                                                      scopeCount == null
                                                          ? scopeLabel
                                                          : '$scopeLabel · $scopeCount',
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: theme
                                                          .textTheme.labelSmall
                                                          ?.copyWith(
                                                              color: theme
                                                                  .colorScheme
                                                                  .onSurface))),
                                              const SizedBox(width: 2),
                                              const ReferenceIcon('chevronDown',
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
                                            borderRadius: BorderRadius.circular(
                                                AppRadii.pill)),
                                        child: Text('Not saving',
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                                    color: theme.colorScheme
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
                                  backgroundColor: theme.colorScheme.onSurface,
                                  foregroundColor:
                                      theme.scaffoldBackgroundColor),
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
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (!widget.compact)
        Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Text(
                'Uses only the notes you choose. Nothing is saved until you save it.',
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant)))
      else if (widget.selection?.isNotEmpty == true) ...[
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
        if (widget.compact)
          for (final (label, prompt) in _noteActions)
            NotedRow(title: label, chevron: false, onTap: () => _send(prompt))
        else
          for (final (label, prompt, icon) in _actions)
            NotedRow(
                leading: ReferenceIcon(icon, size: 20),
                title: label,
                chevron: false,
                onTap: () => _send(prompt)),
      ]),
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
    return NotedSection(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Not saved', style: theme.textTheme.bodySmall),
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
          Text('Sources', style: theme.textTheme.bodySmall),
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
        NotedButton('Insert into note', onPressed: () {
          widget.onInsert!(blocksMarkdown(blocks));
          notedToast(context, 'Added to your note', undo: widget.onUndoEdit);
        })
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
    final picked = await showNotedOptions<Map<String, dynamic>>(context,
        title: 'What should Noted AI read?',
        options: [
          NotedOption(const {'kind': 'all'}, 'All notes',
              detail: pluralize(notes.length, 'note')),
          NotedOption(const {'kind': 'fav'}, 'Favorites',
              detail:
                  pluralize(notes.where((n) => n.isFavorite).length, 'note')),
          const NotedOption({'kind': 'workspace_pick'}, 'A workspace'),
          const NotedOption({'kind': 'notes_pick'}, 'Specific notes',
              detail: 'Up to 5'),
          for (final cat in notes.map((n) => n.category).toSet())
            NotedOption({'kind': 'cat', 'cat': cat}, 'Category: $cat'),
        ]);
    if (picked == null || !mounted) return;
    switch (picked.value['kind']) {
      case 'workspace_pick':
        final id = await pickWorkspace(context);
        if (id != null && mounted) {
          _conversation.setScope({'kind': 'workspace', 'id': id});
        }
      case 'notes_pick':
        final ids = await _pickNotes(notes, selected);
        if (ids != null && mounted) {
          _conversation.setScope({'kind': 'notes', 'ids': ids});
        }
      default:
        _conversation.setScope(picked.value);
    }
  }

  Future<List<String>?> _pickNotes(
          List<NoteModel> notes, Set<String> selected) =>
      showNotedSheet<List<String>>(context,
          title: 'Choose notes',
          tall: true,
          builder: (context) => StatefulBuilder(
              builder: (context, setSheet) => Column(children: [
                    Expanded(
                        child: ListView(children: [
                      for (final n in notes)
                        CheckboxListTile(
                            value: selected.contains(n.noteId),
                            title: Text(n.title.isEmpty ? 'Untitled' : n.title),
                            subtitle: Text(n.category),
                            onChanged: !selected.contains(n.noteId) &&
                                    selected.length >= 5
                                ? null
                                : (on) => setSheet(() => on == true
                                    ? selected.add(n.noteId)
                                    : selected.remove(n.noteId)))
                    ])),
                    Padding(
                        padding: const EdgeInsets.fromLTRB(
                            AppSpacing.sheetGutter,
                            12,
                            AppSpacing.sheetGutter,
                            12),
                        child: Column(children: [
                          if (selected.length >= 5)
                            Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Semantics(
                                    liveRegion: true,
                                    child: Text(
                                        'You can choose up to 5 notes. Clear one to pick another.',
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall))),
                          NotedButton(
                              selected.isEmpty
                                  ? 'Choose notes'
                                  : 'Use ${pluralize(selected.length, 'note')}',
                              onPressed: selected.isEmpty
                                  ? null
                                  : () => Navigator.pop(
                                      context, selected.toList())),
                        ])),
                  ])));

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
              return ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  children: [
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
      _toBottom();
    } else if (result == AiHistoryOpenResult.failed) {
      notedToast(context, 'Couldn’t open chat.');
    }
  }
}
