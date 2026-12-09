import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../models/note_model.dart';
import 'study_decks_page.dart';
import 'workspaces_page.dart';
import '../repositories/ai_repository.dart';
import '../repositories/study_deck_repository.dart';
import '../utils/app_colors.dart';
import '../utils/note_navigation.dart';
import '../viewmodels/ai_conversation_viewmodel.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../viewmodels/note_viewmodel.dart';
import '../viewmodels/settings_viewmodel.dart';
import '../widgets/empty_state.dart';
import '../widgets/noted_ui.dart';
import '../widgets/reference_icon.dart';
import '../widgets/ai_blocks.dart';

class AiPage extends StatefulWidget {
  const AiPage(
      {super.key,
      this.initialNoteIds,
      this.initialPrompt,
      this.initialScope,
      this.selection,
      this.selectionNoteId,
      this.onInsert,
      this.onInlineEdit,
      this.compact = false,
      this.embedded = false,
      this.repository,
      this.conversation,
      this.studyDeckRepository});
  final AiRepository? repository;
  final StudyDeckRepository? studyDeckRepository;
  final AiConversationViewModel? conversation;
  final List<String>? initialNoteIds;
  final String? initialPrompt, selection, selectionNoteId;
  final Map<String, dynamic>? initialScope;
  final ValueChanged<String>? onInsert;
  final bool Function(String markdown, bool replace)? onInlineEdit;
  final bool compact, embedded;
  @override
  State<AiPage> createState() => _AiPageState();
}

class _AiPageState extends State<AiPage> {
  late final AiConversationViewModel _conversation;
  late final StudyDeckRepository _deckRepo;
  late final bool _ownsConversation;
  final _text = TextEditingController(), _scroll = ScrollController();
  int _lastMessageCount = 0;
  bool _wasBusy = false;
  String? _lastError;

  @override
  void initState() {
    super.initState();
    _deckRepo = widget.studyDeckRepository ?? StudyDeckRepository();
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
    if (widget.initialPrompt?.trim().isNotEmpty == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _send(widget.initialPrompt!);
      });
    }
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
    super.dispose();
  }

  void _toBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 220),
            curve: Curves.easeOut);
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
                  'flashcards' => 'Flashcards',
                  'guide' => 'Study guide',
                  'actions' => 'Action items',
                  _ => 'AI notes'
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

  Future<void> _saveDeck(List<dynamic> blocks, Set<String> sources) async {
    final cards = extractFlashcards(blocks);
    if (cards.isEmpty) return;
    try {
      final auth = _optionalAuth(listen: false);
      if (auth != null && auth.user == null) {
        throw StateError('Sign in required');
      }
      await _deckRepo.saveFromBlocks(
        blocks: blocks,
        sourceNoteIds: sources,
        userId: auth?.user?.uid,
      );
      if (mounted) notedToast(context, 'Saved to study decks');
    } catch (_) {
      if (mounted) {
        notedToast(context, 'Could not save deck. Check your connection.');
      }
    }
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
                  padding: const EdgeInsets.all(24),
                  child: EmptyState(
                      title: 'A little help, when you need it',
                      message:
                          'Turn on Noted AI to explore ideas across the notes you choose.',
                      actionLabel: 'Enable Noted AI',
                      onAction: () => context
                          .read<SettingsViewModel>()
                          .update({'aiEnabled': true})))));
    }
    final content = SafeArea(
        bottom: widget.compact,
        child: Column(children: [
          Padding(
              padding: EdgeInsets.fromLTRB(
                  widget.compact ? 20 : 24, widget.compact ? 0 : 16, 12, 12),
              child: Row(children: [
                if (!widget.embedded &&
                    !widget.compact &&
                    Navigator.of(context).canPop())
                  IconButton(
                      tooltip: 'Back',
                      onPressed: () => Navigator.pop(context),
                      icon: const ReferenceIcon('back')),
                Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: theme.colorScheme.primary),
                    child: ReferenceIcon('spark',
                        size: 16, color: theme.colorScheme.onPrimary)),
                const SizedBox(width: 10),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text('Noted AI',
                          style: theme.textTheme.titleMedium
                              ?.copyWith(fontSize: widget.compact ? 15 : 19)),
                      if (widget.compact)
                        Text(_conversation.scopeLabel(notes, compact: true),
                            style: theme.textTheme.bodySmall)
                    ])),
                if (!widget.compact)
                  IconButton(
                      tooltip: 'Saved decks',
                      onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                              builder: (_) =>
                                  StudyDecksPage(repository: _deckRepo))),
                      icon: const ReferenceIcon('cards')),
                if (_conversation.historyEnabled && !widget.compact)
                  IconButton(
                      tooltip: 'Chat history',
                      onPressed: _conversation.isBusy ? null : _history,
                      icon: const ReferenceIcon('history')),
                IconButton(
                    tooltip: 'New chat',
                    onPressed:
                        _conversation.isBusy ? null : _conversation.newChat,
                    icon: const ReferenceIcon('plus')),
                if (widget.compact)
                  IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.pop(context),
                      icon: const ReferenceIcon('x'))
              ])),
          Expanded(
              child: ListView(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                  children: [
                if (_conversation.messages.isEmpty && !_conversation.isBusy)
                  _welcome(context, notes),
                for (final m in _conversation.messages)
                  Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: m['role'] == 'user'
                          ? Align(
                              alignment: Alignment.centerRight,
                              child: Container(
                                  constraints: BoxConstraints(
                                      maxWidth:
                                          MediaQuery.sizeOf(context).width *
                                              .75),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 10),
                                  decoration: BoxDecoration(
                                      color: theme.colorScheme.onSurface,
                                      borderRadius: const BorderRadius.only(
                                          topLeft: Radius.circular(16),
                                          topRight: Radius.circular(16),
                                          bottomLeft: Radius.circular(16),
                                          bottomRight: Radius.circular(5))),
                                  child: Text(m['text'] as String? ?? '',
                                      style: TextStyle(
                                          color: theme.scaffoldBackgroundColor,
                                          fontSize: 14,
                                          height: 1.5))))
                          : m['stopped'] == true
                              ? Text('Stopped. Nothing was written.',
                                  style: theme.textTheme.bodySmall)
                              : _answer(context, m, notes)),
                if (_conversation.isBusy)
                  const Padding(
                      padding: EdgeInsets.only(top: 16),
                      child: SurfacePanel(
                          child: Row(children: [
                        SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                                strokeWidth: 2,
                                semanticsLabel: 'Waiting for Noted AI')),
                        SizedBox(width: 12),
                        Expanded(
                            child: Text(
                                'Reading your notes and writing a suggestion…',
                                style: TextStyle(fontSize: 13)))
                      ]))),
                if (_conversation.error != null)
                  Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: InlineError(_conversation.error!,
                          onRetry: _conversation.canRetry
                              ? _conversation.retryLast
                              : null)),
                if (!_conversation.isBusy && _conversation.hasAssistantAnswer)
                  Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: Wrap(spacing: 8, runSpacing: 8, children: [
                        for (final p in [
                          'Summarize this',
                          'Find related notes'
                        ])
                          OutlinedButton(
                              onPressed: () => _send(p),
                              style: OutlinedButton.styleFrom(
                                  shape: const StadiumBorder()),
                              child:
                                  Text(p, style: const TextStyle(fontSize: 13)))
                      ])),
              ])),
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Column(children: [
                SurfacePanel(
                    padding: const EdgeInsets.all(6),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TextField(
                              controller: _text,
                              autofocus: false,
                              keyboardType: TextInputType.multiline,
                              minLines: 1,
                              maxLines: 4,
                              textInputAction: TextInputAction.newline,
                              onChanged: (_) => setState(() {}),
                              decoration: InputDecoration(
                                  labelText: widget.compact
                                      ? 'Ask about this note…'
                                      : 'Ask about your notes…',
                                  filled: false,
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  isDense: true,
                                  contentPadding:
                                      const EdgeInsets.fromLTRB(10, 8, 10, 8))),
                          Row(children: [
                            Expanded(
                              child: Align(
                                  alignment: AlignmentDirectional.centerStart,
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
                                              horizontal: 10),
                                          minimumSize: const Size(0, 44),
                                          shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(12))),
                                      child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const ReferenceIcon('doc',
                                                size: 14),
                                            const SizedBox(width: 6),
                                            Flexible(
                                                child: Text(
                                                    _conversation.scopeLabel(
                                                        notes,
                                                        compact:
                                                            widget.compact),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                        fontSize: 12))),
                                            if (_conversation.scope['kind'] !=
                                                'workspace')
                                              Text(
                                                  ' · ${_conversation.scopedNotes(notes).length}',
                                                  style:
                                                      theme.textTheme.bodySmall)
                                          ]))),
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
                                        backgroundColor:
                                            theme.colorScheme.primary,
                                        foregroundColor:
                                            theme.colorScheme.onPrimary),
                                    icon: ReferenceIcon(
                                        _conversation.isBusy ? 'stop' : 'arrow',
                                        size: 16))),
                          ]),
                        ])),
                const SizedBox(height: 6),
                Text('AI can be wrong. Check the cited notes.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(fontSize: 11))
              ])),
        ]));
    if (widget.embedded) return content;
    return Scaffold(
      resizeToAvoidBottomInset: !widget.compact,
      backgroundColor: theme.scaffoldBackgroundColor,
      body: content,
    );
  }

  Widget _welcome(BuildContext context, List<NoteModel> notes) {
    final theme = Theme.of(context);
    final caps = <(String, String, String, String, String)>[
      (
        'Summarize notes',
        'Generate concise key points',
        'Summarize these notes',
        'list',
        'mint'
      ),
      (
        'Extract action tasks',
        'Find tasks and next steps',
        'Extract action items from these notes',
        'todo',
        'peach'
      ),
      (
        'Identify key decisions',
        'Highlight decisions and trade-offs',
        'Identify key decisions and trade-offs',
        'target',
        'lav'
      ),
      (
        'Generate flashcards',
        'Create active recall study cards',
        'Make flashcards',
        'cards',
        'blue'
      ),
      (
        'Study guide',
        'Concepts, recap and questions',
        'Build a study guide',
        'target',
        'mint'
      ),
      (
        'Find related notes',
        'Connect your ideas',
        'Find related notes',
        'link',
        'peach'
      ),
      (
        'Organize',
        'Suggest collections',
        'Help me organize my notes',
        'layers',
        'pink'
      ),
    ];
    if (widget.compact) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (widget.selection?.isNotEmpty == true) ...[
          Text('Edit selection', style: theme.textTheme.titleMedium),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final action in [
              'Rewrite',
              'Shorten',
              'Clarify',
              'Tone',
              'Checklist'
            ])
              ActionChip(
                  label: Text(action),
                  onPressed: () => _send(
                      switch (action) {
                        'Tone' =>
                          'Rewrite the selected text in a clear, professional tone',
                        'Checklist' =>
                          'Turn the selected text into a checklist',
                        _ => '$action the selected text',
                      },
                      inline: true)),
          ]),
          const SizedBox(height: 12),
        ],
        Text('For this note', style: theme.textTheme.bodySmall),
        for (final p in [
          'Summarize this note',
          'Help me understand this topic',
          'Make flashcards',
          'Generate study questions',
          'Extract action items',
          'Find related notes'
        ])
          ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(p, style: const TextStyle(fontSize: 14)),
              trailing: const ReferenceIcon('arrow', size: 16),
              onTap: () => _send(p)),
      ]);
    }
    return Column(children: [
      const SizedBox(height: 12),
      Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
              color: theme.colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(16)),
          child: ReferenceIcon('spark', color: theme.colorScheme.primary)),
      const SizedBox(height: 12),
      Text('Ask Noted', style: theme.textTheme.headlineSmall),
      const SizedBox(height: 4),
      Text('Find answers in your notes.', style: theme.textTheme.bodySmall),
      const SizedBox(height: 16),
      Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
        if (widget.initialNoteIds?.length == 1)
          ChoiceChip(
              label: const Text('This note'),
              selected: _conversation.scope['kind'] == 'notes' &&
                  widget.initialNoteIds?.length == 1 &&
                  (_conversation.scope['ids'] as List? ?? []).length == 1 &&
                  (_conversation.scope['ids'] as List).first ==
                      widget.initialNoteIds!.first,
              onSelected: widget.initialNoteIds?.length == 1
                  ? (_) => _conversation.setScope({
                        'kind': 'notes',
                        'ids': widget.initialNoteIds,
                      })
                  : null),
        ChoiceChip(
            label: const Text('Workspace'),
            selected: _conversation.scope['kind'] == 'workspace',
            onSelected: (_) async {
              final id = await pickWorkspace(context);
              if (id != null && mounted) {
                _conversation.setScope({'kind': 'workspace', 'id': id});
              }
            }),
        ChoiceChip(
            label: const Text('All notes'),
            selected: _conversation.scope['kind'] == 'all',
            onSelected: (_) => _conversation.setScope({'kind': 'all'})),
      ]),
      const SizedBox(height: 16),
      SurfacePanel(
          padding: EdgeInsets.zero,
          child: Column(children: [
            for (final c in caps)
              ListTile(
                  leading: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                          color: AppColors.noteColor(theme.brightness, c.$5),
                          borderRadius: BorderRadius.circular(12)),
                      child: ReferenceIcon(c.$4, size: 18)),
                  title: Text(c.$1, style: theme.textTheme.titleSmall),
                  subtitle: Text(c.$2, style: theme.textTheme.bodySmall),
                  trailing: const ReferenceIcon('arrow', size: 16),
                  onTap: () => _send(c.$3)),
          ])),
    ]);
  }

  Widget _answer(
      BuildContext context, Map<String, dynamic> m, List<NoteModel> notes) {
    final blocks = m['blocks'] as List? ?? [],
        sources = (m['sources'] as List? ?? []).whereType<String>().toSet(),
        theme = Theme.of(context);
    final hasCards =
        blocks.whereType<Map>().any((block) => block['t'] == 'cards');
    final showSources = context.watch<SettingsViewModel>().settings.aiSources;
    return SurfacePanel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        ReferenceIcon('spark', size: 13, color: theme.colorScheme.primary),
        const SizedBox(width: 6),
        Expanded(
            child: Text('SUGGESTION · NOT SAVED ANYWHERE YET',
                style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    letterSpacing: .5,
                    color: theme.colorScheme.primary)))
      ]),
      const SizedBox(height: 12),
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
                          : 'The note changed. Select the text again.');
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
        Text('Based on ${sources.length} note${sources.length == 1 ? '' : 's'}',
            style: theme.textTheme.bodySmall),
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final n in notes.where((n) => sources.contains(n.noteId)))
            OutlinedButton(
                onPressed: () => openNote(context, n),
                style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10)),
                child: Text(n.title.isEmpty ? 'Untitled' : n.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12)))
        ])
      ],
      if (extractFlashcards(blocks).isNotEmpty)
        FilledButton.icon(
            onPressed: () => _saveDeck(blocks, sources),
            icon: const ReferenceIcon('cards', size: 16),
            label: const Text('Save to study decks')),
      if (widget.onInsert != null && m['inline'] != true && !hasCards) ...[
        const SizedBox(height: 12),
        SizedBox(
            width: double.infinity,
            child: FilledButton(
                onPressed: () async {
                  final ok = await showDialog<bool>(
                      context: context,
                      builder: (context) => AlertDialog(
                              title: const Text('Insert into note?'),
                              content: const Text(
                                  'Add this suggestion to the end of your note?'),
                              actions: [
                                TextButton(
                                    onPressed: () =>
                                        Navigator.pop(context, false),
                                    child: const Text('Cancel')),
                                FilledButton(
                                    onPressed: () =>
                                        Navigator.pop(context, true),
                                    child: const Text('Insert'))
                              ]));
                  if (ok == true) {
                    widget.onInsert!(blocksMarkdown(blocks));
                    if (context.mounted) {
                      notedToast(context, 'Added to your note');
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
                  label: const Text('Copy', style: TextStyle(fontSize: 12))),
            if (!hasCards)
              TextButton.icon(
                  onPressed: () => _save(blocks, m['intent'] as String?),
                  icon: const ReferenceIcon('doc', size: 15),
                  label: const Text('Save as note',
                      style: TextStyle(fontSize: 12))),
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
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Expanded(
                            child: Text(
                                specific
                                    ? 'Choose notes'
                                    : 'What should AI read?',
                                style: Theme.of(context).textTheme.titleLarge)),
                        IconButton(
                            tooltip: 'Close',
                            onPressed: () => Navigator.pop(context),
                            icon: const ReferenceIcon('x'))
                      ]),
                      const Text('Noted AI only uses the notes you pick here.',
                          style: TextStyle(fontSize: 12)),
                      const SizedBox(height: 12),
                      Expanded(
                          child: ListView(
                              children: specific
                                  ? [
                                      for (final n in notes)
                                        CheckboxListTile(
                                            value: selected.contains(n.noteId),
                                            title: Text(
                                                n.title.isEmpty
                                                    ? 'Untitled'
                                                    : n.title,
                                                style: const TextStyle(
                                                    fontSize: 14)),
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
                                          subtitle:
                                              Text('${notes.length} notes'),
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
                                          subtitle: Text(
                                              '${notes.where((n) => n.isFavorite).length} notes'),
                                          onTap: () => Navigator.pop(
                                              context, {'kind': 'fav'})),
                                      ListTile(
                                          leading: const ReferenceIcon('check'),
                                          title: const Text('Specific notes…'),
                                          subtitle: const Text('Pick up to 5'),
                                          onTap: () =>
                                              setSheet(() => specific = true)),
                                      const Padding(
                                          padding: EdgeInsets.only(
                                              top: 16, bottom: 8),
                                          child: Text('By category')),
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
                                    child:
                                        Text('Use ${selected.length} notes'))))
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
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text('Chat history',
                      style: Theme.of(context).textTheme.titleLarge)),
              Expanded(
                  child: StreamBuilder<List<Map<String, dynamic>>>(
                      stream: history,
                      builder: (context, snapshot) {
                        if (snapshot.hasError) {
                          return const Padding(
                              padding: EdgeInsets.all(24),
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
                              padding: EdgeInsets.all(24),
                              child: EmptyState(
                                  title: 'A fresh conversation',
                                  message:
                                      'Your saved AI chats will appear here.'));
                        }
                        return ListView(children: [
                          for (final d in docs)
                            ListTile(
                                title: Text(d['title'] as String? ?? 'New chat',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis),
                                leading: const ReferenceIcon('spark', size: 18),
                                trailing: IconButton(
                                    tooltip: 'Rename chat',
                                    onPressed: () async {
                                      final edit = TextEditingController(
                                          text: d['title'] as String? ?? '');
                                      final title = await showDialog<String>(
                                          context: context,
                                          builder: (context) => AlertDialog(
                                                  title:
                                                      const Text('Rename chat'),
                                                  content: TextField(
                                                      controller: edit,
                                                      decoration:
                                                          const InputDecoration(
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
                                                                edit.text
                                                                    .trim()),
                                                        child:
                                                            const Text('Save'))
                                                  ]));
                                      edit.dispose();
                                      if (title?.isNotEmpty == true) {
                                        final renamed =
                                            await _conversation.renameChat(
                                                d['id'] as String? ?? '',
                                                title!);
                                        if (!renamed && context.mounted) {
                                          notedToast(
                                              context, 'Couldn’t rename.');
                                        }
                                      }
                                    },
                                    icon:
                                        const ReferenceIcon('edit', size: 16)),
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
