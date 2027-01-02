import 'package:flutter/material.dart';

import '../services/offline_note_store.dart';
import 'noted_ui.dart';
import 'pending_changes_sheet.dart';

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
          final needsAttention = rejected > 0;
          return Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: NotedStatus.notice(
                  needsAttention
                      ? rejected == 1
                          ? '1 change needs attention.'
                          : '$rejected changes need attention.'
                      : '${pluralize(count, 'change')} saved on this device, waiting to sync.',
                  danger: needsAttention,
                  actionLabel: 'Review',
                  onAction: () => showNotedSheet<void>(context,
                      title: 'Pending changes',
                      tall: true,
                      builder: (_) => PendingChangesSheet(uid: id))));
        });
  }
}
