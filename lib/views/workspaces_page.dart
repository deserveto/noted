import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../utils/app_tokens.dart';
import '../widgets/noted_ui.dart';
import '../widgets/text_controller_scope.dart';
import '../widgets/reference_icon.dart';
import '../models/workspace_model.dart';
import '../repositories/workspace_repository.dart';
import '../viewmodels/note_viewmodel.dart';
import '../views/main_shell.dart';

Future<String?> pickWorkspace(BuildContext context, {String? noteId}) async {
  try {
    final repo = WorkspaceRepository();
    final values = await repo.list();
    final current = noteId == null ? null : await repo.assignment(noteId);
    if (!context.mounted) return null;
    const manage = '\u0000manage';
    final picked = await showNotedOptions<String>(context,
        title: 'Choose workspace',
        options: [
          NotedOption(WorkspaceSelection.defaultWorkspaceId, 'Default',
              selected: current == WorkspaceSelection.defaultWorkspaceId),
          for (final workspace in values)
            NotedOption(workspace.id, workspace.name,
                selected: current == workspace.id),
          const NotedOption(manage, 'Manage workspaces', icon: 'gear'),
        ]);
    if (picked?.value == manage) {
      if (context.mounted) {
        await Navigator.push(context,
            MaterialPageRoute<void>(builder: (_) => const WorkspacesPage()));
      }
      return null;
    }
    return picked?.value;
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

    final value = await showNotedSheet<String>(context,
        title: item == null ? 'New workspace' : 'Rename workspace',
        builder: (_) => TextControllerScope(
            text: item?.name ?? '',
            builder: (_, controller) =>
                StatefulBuilder(builder: (context, setSheet) {
                  final name = controller.text.trim();
                  final error = validate(name);
                  return Column(mainAxisSize: MainAxisSize.min, children: [
                    NotedField(
                        controller: controller,
                        label: 'Workspace name',
                        error: error,
                        autofocus: true,
                        maxLength: 100,
                        onChanged: (_) => setSheet(() {})),
                    const SizedBox(height: 20),
                    NotedButton('Save',
                        onPressed: name.isEmpty || error != null
                            ? null
                            : () => Navigator.pop(context, name)),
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
    final confirmed = await notedConfirm(context,
        title: 'Delete workspace?',
        message: 'Its notes will return to Default.',
        confirmLabel: 'Delete',
        destructive: true);
    if (!confirmed) return;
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
    return NotedPage(
        title: 'Workspaces',
        actions: [
          IconButton(
              tooltip: 'New workspace',
              onPressed: _edit,
              icon: const ReferenceIcon('plus'))
        ],
        body: FutureBuilder<List<PersonalWorkspace>>(
            future: _items,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Padding(
                    padding: const EdgeInsets.all(AppSpacing.gutter),
                    child: NotedStatus.error('Couldn’t load workspaces.',
                        onRetry: () => setState(_refresh)));
              }
              if (!snapshot.hasData) {
                return const NotedStatus.loading('Loading workspaces');
              }
              return ListView(
                  padding: const EdgeInsets.fromLTRB(
                      AppSpacing.gutter, AppSpacing.sm, AppSpacing.gutter, 40),
                  children: [
                    NotedSection(children: [
                      NotedRow(
                          title: 'Default',
                          subtitle: pluralize(
                              vm.workspaceNoteCount(
                                  WorkspaceSelection.defaultWorkspaceId),
                              'note'),
                          onTap: () => _openWorkspace(
                              vm, WorkspaceSelection.defaultWorkspace)),
                      for (final item in snapshot.data!)
                        NotedRow(
                            title: item.name,
                            subtitle: pluralize(
                                vm.workspaceNoteCount(item.id), 'note'),
                            onTap: () => _openWorkspace(
                                vm, WorkspaceSelection.named(item.id)),
                            trailing: NotedMenuButton<bool>(
                                tooltip: 'Manage ${item.name}',
                                options: const [
                                  NotedOption(false, 'Rename'),
                                  NotedOption(true, 'Delete', danger: true),
                                ],
                                onSelected: (delete) =>
                                    delete ? _delete(item) : _edit(item))),
                    ]),
                  ]);
            }));
  }
}
