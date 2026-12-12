import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/organization_model.dart';
import '../repositories/organization_repository.dart';
import '../utils/organization_links.dart';
import '../widgets/activity_sheet.dart';
import '../widgets/noted_ui.dart';
import '../widgets/reference_icon.dart';
import 'organization_hierarchy_page.dart';
import 'organization_invitation_page.dart';
import 'organization_members_page.dart';

class OrganizationWorkspacesPage extends StatefulWidget {
  const OrganizationWorkspacesPage({
    super.key,
    this.repository,
    this.organizationId,
  });

  final OrganizationRepository? repository;
  final String? organizationId;

  @override
  State<OrganizationWorkspacesPage> createState() =>
      _OrganizationWorkspacesPageState();
}

class _OrganizationWorkspacesPageState extends State<OrganizationWorkspacesPage>
    with WidgetsBindingObserver {
  late final OrganizationRepository _repository;
  late final String? _userId;
  StreamSubscription<AuthState>? _authSubscription;
  late Future<List<Organization>> _items;
  bool _busy = false;
  bool _accountChanged = false;

  bool get _isList => widget.organizationId == null;
  bool get _sameAccount =>
      !_accountChanged && _userId != null && _repository.userId == _userId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _repository = widget.repository ?? OrganizationRepository();
    _userId = _repository.userId;
    _refresh();
    _authSubscription = _repository.authChanges?.listen((_) {
      if (mounted && !_accountChanged && _repository.userId != _userId) {
        setState(() {
          _accountChanged = true;
          _refresh();
        });
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) setState(_refresh);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_authSubscription?.cancel());
    super.dispose();
  }

  void _refresh() {
    _items = _sameAccount ? _load() : Future.value(const []);
    _items.ignore();
  }

  Future<List<Organization>> _load() async {
    final id = widget.organizationId;
    if (id == null) return _repository.list();
    final organization = await _repository.find(id);
    return [if (organization != null) organization];
  }

  Future<void> _open(String id) async {
    if (!_sameAccount) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => OrganizationWorkspacesPage(
          repository: _repository,
          organizationId: id,
        ),
      ),
    );
    if (mounted) setState(_refresh);
  }

  Future<void> _respondToInvitation() async {
    final token = await showDialog<String>(
      context: context,
      builder: (_) => const _OrganizationInvitationDialog(),
    );
    if (token == null || !mounted || !_sameAccount) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: const RouteSettings(name: organizationInviteRouteName),
        builder: (_) => OrganizationInvitationPage(
          token: token,
          repository: _repository,
        ),
      ),
    );
    if (mounted) setState(_refresh);
  }

  Future<void> _showMembers(Organization organization) async {
    if (!_sameAccount) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
          builder: (_) => OrganizationMembersPage(
                organization: organization,
                repository: _repository,
              )),
    );
    if (mounted) setState(_refresh);
  }

  Future<void> _edit([Organization? organization]) async {
    final profile = await showDialog<({String name, String description})>(
      context: context,
      builder: (context) => _OrganizationProfileDialog(organization),
    );
    if (profile == null || !mounted || !_sameAccount) return;
    await _run(() async {
      if (organization == null) {
        final id = await _repository.create(profile.name, profile.description);
        if (mounted) {
          notedToast(context, 'Organization created.');
          await _open(id);
        }
      } else {
        await _repository.update(
            organization.id, profile.name, profile.description);
        if (mounted) notedToast(context, 'Organization profile saved.');
      }
    });
  }

  Future<void> _archive(Organization organization) async {
    final archive = !organization.isArchived;
    if (archive &&
        !await _confirm(
          'Archive organization?',
          'Members will lose access until you restore it.',
          'Archive',
        )) {
      return;
    }
    if (!mounted || !_sameAccount) return;
    await _run(() async {
      await _repository.setArchived(organization.id, archived: archive);
      if (mounted) {
        notedToast(context,
            archive ? 'Organization archived.' : 'Organization restored.');
      }
    });
  }

  Future<void> _delete(Organization organization) async {
    if (!await _confirm(
          'Permanently delete organization?',
          'This permanently removes ${organization.name}, including all channels, rooms, notes, attachments, tasks and invitations. Only the sole remaining owner can do this.',
          'Delete',
        ) ||
        !mounted ||
        !_sameAccount) {
      return;
    }
    await _run(() async {
      await _repository.deleteArchived(organization.id);
      if (mounted) {
        notedToast(context, 'Organization deleted.');
        Navigator.of(context).pop();
      }
    });
  }

  Future<bool> _confirm(String title, String message, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(action)),
          ],
        ),
      ) ==
      true;

  Future<void> _run(
    Future<void> Function() action, {
    String permissionMessage =
        'You no longer have permission to make this change.',
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on PostgrestException catch (error) {
      if (mounted) {
        final message = switch (error.code) {
          '42501' => permissionMessage,
          'P8701' => 'Access has changed. Ask a manager to review your role.',
          '55000' =>
            'This organization cannot be changed in its current state.',
          '22023' => 'Check the organization name and description.',
          '23503' =>
            'This organization still contains data and cannot be deleted.',
          _ => 'Couldn’t save the change. Try again.',
        };
        notedToast(context, message);
      }
    } catch (_) {
      if (mounted) notedToast(context, 'Couldn’t save the change. Try again.');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _refresh();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(_isList ? 'Organizations' : 'Organization'),
          actions: [
            if (_isList && _sameAccount)
              IconButton(
                tooltip: 'New organization',
                onPressed: _busy ? null : _edit,
                icon: const ReferenceIcon('plus'),
              ),
          ],
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 700),
            child: _sameAccount
                ? FutureBuilder<List<Organization>>(
                    future: _items,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const Center(
                            child: CircularProgressIndicator(
                          semanticsLabel: 'Loading organizations',
                        ));
                      }
                      if (snapshot.hasError) {
                        return Padding(
                          padding: const EdgeInsets.all(24),
                          child: InlineError(
                            'Couldn’t load organization information.',
                            onRetry: () => setState(_refresh),
                          ),
                        );
                      }
                      final items = snapshot.data!;
                      return RefreshIndicator(
                        onRefresh: () async {
                          setState(_refresh);
                          try {
                            await _items;
                          } catch (_) {
                            // FutureBuilder displays the refresh error.
                          }
                        },
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.all(24),
                          children: _isList
                              ? [
                                  ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    leading: const ReferenceIcon('people'),
                                    title: const Text('Enter invitation code'),
                                    onTap: _busy ? null : _respondToInvitation,
                                  ),
                                  const Divider(),
                                  if (items.isEmpty)
                                    const Text(
                                        'You don’t belong to any organizations yet.'),
                                  for (final item in items)
                                    ListTile(
                                      contentPadding: EdgeInsets.zero,
                                      leading: const ReferenceIcon('people'),
                                      title: Text(item.name),
                                      subtitle: item.isArchived
                                          ? const Text('Archived')
                                          : null,
                                      onTap:
                                          _busy ? null : () => _open(item.id),
                                    ),
                                ]
                              : items.isEmpty
                                  ? const [
                                      Text('This organization is unavailable.')
                                    ]
                                  : _details(items.single),
                        ),
                      );
                    },
                  )
                : const Text('Sign in to open organization workspaces.'),
          ),
        ),
      );

  List<Widget> _details(Organization organization) => [
        Text(organization.name,
            style: Theme.of(context).textTheme.headlineMedium),
        if (organization.description.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 16),
            child: Text(organization.description),
          ),
        if (organization.isArchived) const Text('Archived'),
        if (!organization.isArchived)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const ReferenceIcon('bell'),
            title: const Text('Activity'),
            onTap: _busy || !_sameAccount
                ? null
                : () => notedSheet<void>(
                      context,
                      label: 'Organization activity',
                      tall: true,
                      builder: (_) => ActivitySheet(
                          uid: _userId!, organizationId: organization.id),
                    ),
          ),
        if (!organization.isArchived)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const ReferenceIcon('layers'),
            title: const Text('Channels'),
            onTap: _busy
                ? null
                : () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                          builder: (_) => OrganizationHierarchyPage(
                                repository: _repository,
                                organizationId: organization.id,
                              )),
                    ),
          ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const ReferenceIcon('people'),
          title: const Text('Members'),
          onTap: _busy ? null : () => _showMembers(organization),
        ),
        if (organization.ownerId == _userId) ...[
          const Divider(),
          if (!organization.isArchived)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const ReferenceIcon('gear'),
              title: const Text('Organization settings'),
              onTap: _busy ? null : () => _edit(organization),
            ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(organization.isArchived
                ? 'Restore organization'
                : 'Archive organization'),
            onTap: _busy ? null : () => _archive(organization),
          ),
          if (organization.isArchived)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('Delete organization',
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
              onTap: _busy ? null : () => _delete(organization),
            ),
        ],
      ];
}

class _OrganizationProfileDialog extends StatefulWidget {
  const _OrganizationProfileDialog(this.organization);

  final Organization? organization;

  @override
  State<_OrganizationProfileDialog> createState() =>
      _OrganizationProfileDialogState();
}

class _OrganizationProfileDialogState
    extends State<_OrganizationProfileDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.organization?.name);
  late final _description =
      TextEditingController(text: widget.organization?.description);

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.organization == null
            ? 'New organization'
            : 'Organization settings'),
        scrollable: true,
        content: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                autofocus: true,
                controller: _name,
                decoration:
                    const InputDecoration(labelText: 'Organization name'),
                maxLength: 100,
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Enter an organization name.'
                    : null,
              ),
              TextFormField(
                controller: _description,
                decoration: const InputDecoration(labelText: 'Description'),
                minLines: 2,
                maxLines: 4,
                maxLength: 1000,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (!_form.currentState!.validate()) return;
              Navigator.pop(
                  context, (name: _name.text, description: _description.text));
            },
            child: Text(widget.organization == null ? 'Create' : 'Save'),
          ),
        ],
      );
}

class _OrganizationInvitationDialog extends StatefulWidget {
  const _OrganizationInvitationDialog();

  @override
  State<_OrganizationInvitationDialog> createState() =>
      _OrganizationInvitationDialogState();
}

class _OrganizationInvitationDialogState
    extends State<_OrganizationInvitationDialog> {
  final _form = GlobalKey<FormState>();
  String _input = '';

  void _submit() {
    if (_form.currentState!.validate()) {
      final token = organizationInviteTokenFromLink(_input, allowRawCode: true);
      if (token != null) Navigator.pop(context, token);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Organization invitation'),
        scrollable: true,
        content: Form(
          key: _form,
          child: TextFormField(
            decoration: const InputDecoration(
              labelText: 'Code or link from your email',
            ),
            autofocus: true,
            autocorrect: false,
            onChanged: (value) => _input = value.trim(),
            validator: (value) =>
                organizationInviteTokenFromLink(_input, allowRawCode: true) !=
                        null
                    ? null
                    : 'Paste the full invitation code or link from your email.',
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: _submit, child: const Text('Review invitation')),
        ],
      );
}
