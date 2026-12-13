import 'package:flutter/material.dart';
import '../utils/app_tokens.dart';
import '../widgets/noted_ui.dart';
import '../widgets/organization_ui.dart';
import '../widgets/reference_icon.dart';
import '../models/workspace_model.dart';
import '../repositories/workspace_repository.dart';
import 'organization_workspaces_page.dart';

Future<String?> pickWorkspace(BuildContext context, {String? noteId}) async {
  try {
    final repo = WorkspaceRepository();
    final values = await repo.list();
    final current = noteId == null ? null : await repo.assignment(noteId);
    if (!context.mounted) return null;
    return await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
                child: ListView(shrinkWrap: true, children: [
              const ListTile(title: Text('Choose workspace')),
              ListTile(
                  title: const Text('Default'),
                  trailing: current == WorkspaceSelection.defaultWorkspaceId
                      ? const ReferenceIcon('check')
                      : null,
                  onTap: () => Navigator.pop(
                      ctx, WorkspaceSelection.defaultWorkspaceId)),
              for (final workspace in values)
                ListTile(
                    title: Text(workspace.name),
                    trailing: current == workspace.id
                        ? const ReferenceIcon('check')
                        : null,
                    onTap: () => Navigator.pop(ctx, workspace.id)),
              ListTile(
                  leading: const ReferenceIcon('gear'),
                  title: const Text('Manage workspaces'),
                  onTap: () async {
                    Navigator.pop(ctx);
                    await Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                            builder: (_) => const WorkspacesPage()));
                  })
            ])));
  } catch (_) {
    if (context.mounted) {
      notedToast(context, 'Could not load workspaces. Check your connection.');
    }
    return null;
  }
}

class WorkspacesPage extends StatefulWidget {
  const WorkspacesPage({super.key});
  @override
  State<WorkspacesPage> createState() => _WorkspacesPageState();
}

class _WorkspacesPageState extends State<WorkspacesPage> {
  late Future<List<PersonalWorkspace>> _items;
  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() {
    _items = Future.sync(() => WorkspaceRepository().list());
  }

  Future<void> _edit([PersonalWorkspace? item]) async {
    final controller = TextEditingController(text: item?.name ?? '');
    final value = await showDialog<String>(
        context: context,
        builder: (ctx) => StatefulBuilder(builder: (ctx, setDialogState) {
              final trimmed = controller.text.trim();
              final showError = controller.text.isNotEmpty && trimmed.isEmpty;
              return AlertDialog(
                  title:
                      Text(item == null ? 'New workspace' : 'Rename workspace'),
                  content: TextField(
                      decoration: InputDecoration(
                          labelText: 'Workspace name',
                          errorText: showError ? 'Name can’t be empty.' : null),
                      controller: controller,
                      autofocus: true,
                      maxLength: 100,
                      onChanged: (_) => setDialogState(() {})),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('Cancel')),
                    FilledButton(
                        onPressed: trimmed.isEmpty
                            ? null
                            : () => Navigator.pop(ctx, trimmed),
                        child: const Text('Save'))
                  ]);
            }));
    controller.dispose();
    if (value == null || value.isEmpty) return;
    try {
      final repo = WorkspaceRepository();
      if (item == null) {
        await repo.create(value);
      } else {
        await repo.rename(item.id, value);
      }
      if (mounted) setState(_refresh);
    } catch (_) {
      if (mounted) {
        notedToast(context, 'Could not save workspace.');
      }
    }
  }

  Future<void> _delete(PersonalWorkspace item) async {
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: const Text('Delete workspace?'),
                content: const Text('Its notes will return to Default.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Cancel')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Delete'))
                ]));
    if (confirmed != true) return;
    try {
      await WorkspaceRepository().delete(item.id);
      if (mounted) setState(_refresh);
    } catch (_) {
      if (mounted) {
        notedToast(context, 'Could not delete workspace.');
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Workspaces'), actions: [
        IconButton(
            tooltip: 'New workspace',
            onPressed: _edit,
            icon: const ReferenceIcon('plus'))
      ]),
      body: Center(
          child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 700),
              child: FutureBuilder<List<PersonalWorkspace>>(
                  future: _items,
                  builder: (ctx, snapshot) {
                    if (snapshot.hasError) {
                      return Padding(
                          padding: const EdgeInsets.all(AppSpacing.sheetGutter),
                          child: InlineError('Couldn’t load workspaces.',
                              onRetry: () => setState(_refresh)));
                    }
                    if (!snapshot.hasData) {
                      return const Center(
                          child: CircularProgressIndicator(
                              semanticsLabel: 'Loading workspaces'));
                    }
                    return ListView(
                      padding: const EdgeInsets.all(AppSpacing.gutter),
                      children: [
                        const PageHeading(
                          title: 'Personal workspaces',
                          metadata: 'Private to your account',
                        ),
                        const SizedBox(height: 16),
                        OrgSectionCard(
                          children: [
                            const OrgNavTile(
                              title: 'Default',
                              subtitle: 'Notes without another workspace',
                              leading: ReferenceIcon('notes'),
                            ),
                            for (final item in snapshot.data!)
                              OrgNavTile(
                                title: item.name,
                                leading: const ReferenceIcon('layers'),
                                trailing: PopupMenuButton<String>(
                                  tooltip: 'Manage ${item.name}',
                                  onSelected: (action) => action == 'rename'
                                      ? _edit(item)
                                      : _delete(item),
                                  itemBuilder: (_) => const [
                                    PopupMenuItem(
                                      value: 'rename',
                                      child: Text('Rename'),
                                    ),
                                    PopupMenuItem(
                                      value: 'delete',
                                      child: Text('Delete'),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                        const SectionHeader('Shared spaces'),
                        OrgSectionCard(
                          children: [
                            OrgNavTile(
                              leading: const ReferenceIcon('people'),
                              title: 'Organizations',
                              subtitle: 'Team channels, rooms, notes and tasks',
                              onTap: () => Navigator.of(context).push<void>(
                                MaterialPageRoute(
                                  builder: (_) =>
                                      const OrganizationWorkspacesPage(),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    );
                  }))));
}
