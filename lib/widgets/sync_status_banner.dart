import 'package:flutter/material.dart';

import '../services/offline_note_store.dart';
import '../utils/app_tokens.dart';
import '../utils/pluralize.dart';
import 'reference_icon.dart';

/// Tells the signed-in person when edits are saved on this device but not
/// uploaded yet. Hidden while nothing is queued.
class SyncStatusBanner extends StatelessWidget {
  const SyncStatusBanner({super.key, required this.uid});
  final String? uid;

  @override
  Widget build(BuildContext context) {
    final id = uid;
    if (id == null || id.isEmpty) return const SizedBox.shrink();
    return ValueListenableBuilder<Map<String, int>>(
        valueListenable: OfflineNoteStore.pendingWrites,
        builder: (context, pending, _) {
          final count = pending[id] ?? 0;
          if (count == 0) return const SizedBox.shrink();
          final theme = Theme.of(context);
          return Semantics(
              liveRegion: true,
              child: Container(
                  width: double.infinity,
                  color: theme.colorScheme.surfaceContainerHighest,
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.gutter, vertical: 10),
                  child: Row(children: [
                    ReferenceIcon('refresh',
                        size: 16, color: theme.colorScheme.onSurfaceVariant),
                    const SizedBox(width: 10),
                    Expanded(
                        child: Text(
                            '${pluralize(count, 'change')} waiting to sync. Saved on this device and uploaded when you’re back online.',
                            style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurface))),
                  ])));
        });
  }
}
