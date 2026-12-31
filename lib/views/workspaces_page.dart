import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../utils/app_tokens.dart';
import '../widgets/noted_ui.dart';
import '../widgets/text_controller_scope.dart';
import '../widgets/organization_ui.dart';
import '../widgets/reference_icon.dart';
import '../models/workspace_model.dart';
import '../repositories/workspace_repository.dart';
import '../viewmodels/note_viewmodel.dart';
import '../views/main_shell.dart';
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
    List<PersonalWorkspace> existing = const [];
    try {
      existing = await WorkspaceRepository().list();
    } catch (_) {}
    if (!mounted) return;
    String? validate(String value) {
      final trimmed = value.trim();
      if (trimmed.isEmpty) return null;
      if (trimmed.toLowerCase() == 'default') return 'Default is reserved.';
      if (existing.any((workspace) =>
          workspace.id != item?.id &&
          workspace.name.trim().toLowerCase() == trimmed.toLowerCase())) {
        return 'You already have a workspace with this name.';
      }
      return null;
    }

    final value = await showDialog<String>(
        context: context,
        builder: (_) => TextControllerScope(
            text: item?.name ?? '',
            builder: (_, controller) =>
                StatefulBuilder(builder: (ctx, setDialogState) {
              final error = validate(controller.text);
              final trimmed = controller.text.trim();
              return AlertDialog(
                  title:
                      Text(item == null ? 'New workspace' : 'Rename workspace'),
                  content: TextField(
                      decoration: InputDecoration(
                          labelText: 'Workspace name', errorText: error),
                      controller: controller,
                      autofocus: true,
                      maxLength: 100,
                      onChanged: (_) => setDialogState(() {}),
                  ),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('Cancel')),
                    FilledButton(
                        onPressed: trimmed.isEmpty || error != null
                            ? null
                            : () => Navigator.pop(ctx, trimmed),
                        child: const Text('Save'))
                  ]);
            })));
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

  void _openWorkspace(NoteViewModel vm, WorkspaceSelection selection) {
    vm.clearFilters();
    vm.updateSearch('');
    vm.updateWorkspaceSelection(selection);
    MainShell.tabRequests.value = 1;
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<NoteViewModel>();
    return Scaffold(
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
                            padding:
                                const EdgeInsets.all(AppSpacing.sheetGutter),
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
                          OrgSectionCard(children: [
                            OrgNavTile(
                              title: 'Default',
                              subtitle:
                                  '${vm.workspaceNoteCount(WorkspaceSelection.defaultWorkspaceId)} notes without another workspace',
                              leading: const ReferenceIcon('notes'),
                              onTap: () => _openWorkspace(
                                  vm, WorkspaceSelection.defaultWorkspace),
                            ),
                            for (final item in snapshot.data!)
                              OrgNavTile(
                                title: item.name,
                                subtitle:
                                    '${vm.workspaceNoteCount(item.id)} notes',
                                leading: const ReferenceIcon('layers'),
                                onTap: () => _openWorkspace(
                                    vm, WorkspaceSelection.named(item.id)),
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
                          ]),
                          const SectionHeader('Shared spaces'),
                          OrgSectionCard(children: [
                            OrgNavTile(
                              leading: const ReferenceIcon('people'),
                              title: 'Organizations',
                              subtitle:
                                  'Team rooms, notes and tasks',
                              onTap: () => Navigator.of(context).push<void>(
                                MaterialPageRoute(
                                  builder: (_) =>
                                      const OrganizationWorkspacesPage(),
                                ),
                              ),
                            ),
                          ]),
                        ],
                      );
                    }))));
  }
}
