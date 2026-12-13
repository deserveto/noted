/// The single catalog of Noted AI prompts. Screens render labels from here so
/// the same action never sends a different instruction from another surface.
class AiPromptCatalog {
  const AiPromptCatalog._();

  /// Business actions on the AI tab: label, description, prompt, icon.
  static const businessActions = <(String, String, String, String)>[
    (
      'Summarize',
      'Key points, context and outcomes',
      'Summarize these notes',
      'list'
    ),
    (
      'Action items',
      'Tasks, owners and deadlines',
      'Extract action items with owners and deadlines from these notes',
      'todo'
    ),
    (
      'Decisions',
      'What was decided and the trade-offs',
      'Identify the key decisions and trade-offs in these notes',
      'target'
    ),
    (
      'Risks and open questions',
      'Blockers and anything unresolved',
      'List the risks, blockers and open questions in these notes',
      'help'
    ),
    (
      'Status update',
      'A short update you can share',
      'Draft a concise status update from these notes',
      'mail'
    ),
    ('Related notes', 'Connect related work', 'Find related notes', 'link'),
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

  static const tones = <(String, String)>[
    ('Professional', 'Clear and polished for work'),
    ('Friendly', 'Warm and approachable'),
    ('Formal', 'Respectful and more traditional'),
    ('Casual', 'Relaxed and conversational'),
    ('Confident', 'Assured without overstatement'),
    ('Empathetic', 'Thoughtful and understanding'),
    ('Diplomatic', 'Tactful and constructive'),
    ('Persuasive', 'Compelling without exaggeration'),
    ('Academic', 'Precise and analytical'),
    ('Neutral', 'Objective and even-handed'),
  ];

  static String selectionPrompt(String action, {String? tone}) => switch (action) {
        'Tone' when tone != null =>
          'Rewrite in a ${tone.toLowerCase()} tone, preserving the original meaning and facts',
        'Checklist' => 'Convert into a checklist',
        _ => action,
      };
}
