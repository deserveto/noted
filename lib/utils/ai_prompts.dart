/// The single catalog of Noted AI prompts. Screens render labels from here so
/// the same action never sends a different instruction from another surface.
class AiPromptCatalog {
  const AiPromptCatalog._();

  /// Business actions on the AI tab: label, prompt, icon.
  static const businessActions = <(String, String, String)>[
    ('Summarize', 'Summarize these notes', 'list'),
    (
      'Action items',
      'Extract action items with owners and deadlines from these notes',
      'todo'
    ),
    (
      'Decisions',
      'Identify the key decisions and trade-offs in these notes',
      'target'
    ),
    (
      'Risks and open questions',
      'List the risks, blockers and open questions in these notes',
      'help'
    ),
    ('Status update', 'Draft a concise status update from these notes', 'mail'),
    ('Related notes', 'Find related notes', 'link'),
  ];

  /// Actions inside one note.
  static const noteActions = <(String, String)>[
    ('Summarize this note', 'Summarize this note'),
    ('Extract action items', 'Extract action items from this note'),
    (
      'List decisions and open questions',
      'List the decisions and open questions in this note'
    ),
    ('Draft a status update', 'Draft a concise status update from this note'),
    ('Find related notes', 'Find related notes'),
  ];

  static const selectionActions = [
    'Rewrite',
    'Shorten',
    'Clarify',
    'Tone',
    'Checklist',
  ];

  static const tones = [
    'Professional',
    'Friendly',
    'Formal',
    'Casual',
    'Confident',
    'Empathetic',
    'Diplomatic',
    'Persuasive',
    'Academic',
    'Neutral',
  ];

  static String selectionPrompt(String action, {String? tone}) =>
      switch (action) {
        'Tone' when tone != null =>
          'Rewrite in a ${tone.toLowerCase()} tone, preserving the original meaning and facts',
        'Checklist' => 'Convert into a checklist',
        _ => action,
      };
}
