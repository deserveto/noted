import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../viewmodels/note_viewmodel.dart';
import '../viewmodels/connection_viewmodel.dart';
import '../utils/app_tokens.dart';
import '../widgets/noted_ui.dart';
import '../widgets/reference_icon.dart';
import 'connections_page.dart';
import '../utils/document_codec.dart';
import 'settings_page.dart';
import 'workspaces_page.dart';

class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key, this.onConnections});
  final VoidCallback? onConnections;

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthViewModel>().user;
    final vm = context.watch<NoteViewModel>();
    final notes = vm.notes;
    final memberIds = notes
        .expand((n) => n.liveMemberIds)
        .where((id) => id != user?.uid)
        .toSet();
    final collaborators = context
        .watch<ConnectionViewModel>()
        .acceptedConnections
        .where((c) => memberIds.contains(c.otherUserId(user?.uid ?? '')))
        .toList();
    final now = DateTime.now();
    final month = notes
        .where((n) =>
            n.createdAt.year == now.year && n.createdAt.month == now.month)
        .length;
    final words = notes.fold<int>(
        0,
        (sum, n) =>
            sum +
            DocumentCodec.toPlainText(n.content)
                .trim()
                .split(RegExp(r'\s+'))
                .where((w) => w.isNotEmpty)
                .length);
    final categories = <String, int>{};
    for (final n in notes) {
      categories.update(n.category, (v) => v + 1, ifAbsent: () => 1);
    }
    final sorted = categories.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final max = sorted.isEmpty ? 1 : sorted.first.value;
    final theme = Theme.of(context);
    void open(Widget page) =>
        Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));

    return Material(
        color: theme.scaffoldBackgroundColor,
        child: SafeArea(
            bottom: false,
            child: Center(
                child: ConstrainedBox(
                    constraints: const BoxConstraints(
                        maxWidth: AppSpacing.maxContentWidth),
                    child: ListView(
                        padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
                        children: [
                          const PageHeading(title: 'Profile'),
                          const SizedBox(height: 20),
                          Center(
                              child: Column(children: [
                            NotedAvatar(
                                name: user?.name ?? '',
                                photoUrl: user?.avatarUrl,
                                size: 80),
                            const SizedBox(height: 16),
                            Text(user?.name ?? '',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                    fontSize: 24,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: -.5)),
                            Text(
                                '${user?.email ?? ''}${user?.fieldOfStudy.isNotEmpty == true ? ' · ${user!.fieldOfStudy}' : ''}',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    fontSize: 14,
                                    color: theme.colorScheme.onSurfaceVariant))
                          ])),
                          const SizedBox(height: 20),
                          NotedListTile(
                              leading: const ReferenceIcon('edit'),
                              title: 'Edit profile',
                              onTap: () => showEditProfile(context)),
                          NotedListTile(
                              leading: const ReferenceIcon('layers'),
                              title: 'Workspaces',
                              subtitle: 'Private folders for your own notes',
                              onTap: () => open(const WorkspacesPage())),
                          NotedListTile(
                              leading: const ReferenceIcon('gear'),
                              title: 'Settings',
                              onTap: () => open(const SettingsPage())),
                          const SectionHeader('Writing summary'),
                          Text(
                              '${pluralize(month, 'note')} this month · ${pluralize(words, 'word')} written',
                              style: theme.textTheme.bodyMedium),
                          const SectionHeader('What you write about'),
                          if (sorted.isEmpty)
                            Text(
                                'Your categories will appear as you add notes.',
                                style: TextStyle(
                                    fontSize: 13,
                                    color: theme.colorScheme.onSurfaceVariant)),
                          ...sorted.map((cat) {
                            final percent = (cat.value / max * 100).round();
                            return Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: Semantics(
                                    label:
                                        '${cat.key}, ${pluralize(cat.value, 'note')}, $percent percent',
                                    child: ExcludeSemantics(
                                        child: Row(children: [
                                      Flexible(
                                          flex: 2,
                                          child: Text(cat.key,
                                              style:
                                                  const TextStyle(fontSize: 13),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis)),
                                      const SizedBox(width: 12),
                                      Expanded(
                                          child: ClipRRect(
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                              child: LinearProgressIndicator(
                                                  value: cat.value / max,
                                                  minHeight: 8,
                                                  backgroundColor: theme
                                                      .colorScheme
                                                      .surfaceContainerHighest,
                                                  color: theme
                                                      .colorScheme.primary))),
                                      const SizedBox(width: 12),
                                      ConstrainedBox(
                                          constraints: const BoxConstraints(
                                              minWidth: 28),
                                          child: Text('${cat.value}',
                                              textAlign: TextAlign.right,
                                              style: TextStyle(
                                                  fontSize: 12,
                                                  color: theme.colorScheme
                                                      .onSurfaceVariant)))
                                    ]))));
                          }),
                          if (collaborators.isNotEmpty) ...[
                            const SectionHeader('Writing with'),
                            SurfacePanel(
                                padding: EdgeInsets.zero,
                                child: NotedListTile(
                                    leading: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          for (final c in collaborators.take(4))
                                            Padding(
                                                padding: const EdgeInsets.only(
                                                    right: 4),
                                                child: NotedAvatar(
                                                    name: c.otherName(
                                                        user?.uid ?? ''),
                                                    uid: c.otherUserId(
                                                        user?.uid ?? ''),
                                                    size: 32))
                                        ]),
                                    title:
                                        '${collaborators.map((c) => c.otherName(user?.uid ?? '').split(' ').first).join(', ')} in live notes',
                                    onTap: onConnections ??
                                        () => Navigator.push(
                                            context,
                                            MaterialPageRoute<void>(
                                                builder: (_) =>
                                                    const ConnectionsPage())))),
                          ],
                        ])))));
  }
}
