import 'package:flutter/material.dart';

import '../services/offline_note_store.dart';
import '../utils/app_tokens.dart';
import 'noted_ui.dart';
import 'pending_changes_sheet.dart';
import 'reference_icon.dart';

/// Tells the signed-in person when edits are saved on this device but not
/// uploaded yet, or when the server rejected a change. Hidden while nothing
/// is queued.
class SyncStatusBanner extends StatelessWidget {
  const SyncStatusBanner({super.key, required this.uid});
  final String? uid;

  @override
  Widget build(BuildContext context) {
    final id = uid;
    if (id == null || id.isEmpty) return const SizedBox.shrink();
    return ListenableBuilder(
        listenable: Listenable.merge(
            [OfflineNoteStore.pendingWrites, OfflineNoteStore.rejectedWrites]),
        builder: (context, _) {
          final rejected = OfflineNoteStore.rejectedWrites.value[id] ?? 0;
          final count = OfflineNoteStore.pendingWrites.value[id] ?? 0;
          if (count == 0) return const SizedBox.shrink();
          final theme = Theme.of(context);
          final needsAttention = rejected > 0;
          return Semantics(
              liveRegion: true,
              button: true,
              child: Material(
                  color: needsAttention
                      ? theme.colorScheme.errorContainer
                      : theme.colorScheme.surfaceContainerHighest,
                  child: InkWell(
                      onTap: () => notedSheet<void>(context,
                          label: 'Pending changes',
                          tall: true,
                          builder: (_) => PendingChangesSheet(uid: id)),
                      child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.gutter, vertical: 10),
                          child: Row(children: [
                            ReferenceIcon('clock',
                                size: 16,
                                color: needsAttention
                                    ? theme.colorScheme.onErrorContainer
                                    : theme.colorScheme.onSurfaceVariant),
                            const SizedBox(width: 10),
                            Expanded(
                                child: Text(
                                    needsAttention
                                        ? rejected == 1
                                            ? '1 change needs attention. Tap to retry or keep a copy.'
                                            : '$rejected changes need attention. Tap to review them.'
                                        : '${pluralize(count, 'change')} waiting to sync. Saved on this device and uploaded when you’re back online.',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                        color: needsAttention
                                            ? theme
                                                .colorScheme.onErrorContainer
                                            : theme.colorScheme.onSurface))),
                            const SizedBox(width: 8),
                            ReferenceIcon('next',
                                size: 16,
                                color: needsAttention
                                    ? theme.colorScheme.onErrorContainer
                                    : theme.colorScheme.onSurfaceVariant)
                          ])))));
        });
  }
}
