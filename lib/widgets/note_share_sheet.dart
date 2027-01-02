import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../utils/note_links.dart';
import 'package:provider/provider.dart';

import '../models/note_model.dart';
import '../repositories/note_repository.dart';
import '../services/collaboration_service.dart';
import '../viewmodels/connection_viewmodel.dart';
import '../viewmodels/settings_viewmodel.dart';
import '../views/connections_page.dart';
import 'reference_icon.dart';
import 'noted_ui.dart';

/// Returns what was done, or null.
Future<String?> showNoteShare(BuildContext context, NoteModel note) =>
    showNotedSheet<String>(context,
        title: 'Share note', builder: (_) => NoteShareSheet(note: note));

class NoteShareSheet extends StatefulWidget {
  const NoteShareSheet(
      {required this.note, this.repository, this.collaboration, super.key});
  final NoteRepository? repository;
  final CollaborationService? collaboration;
  final NoteModel note;
  @override
  State<NoteShareSheet> createState() => _NoteShareSheetState();
}

class _NoteShareSheetState extends State<NoteShareSheet> {
  late bool _live;
  late Map<String, String> _roles;
  final _copies = <String>{};
  bool _busy = false, _copied = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    _live = true;
    _roles = {...widget.note.liveRoles};
  }

  bool get _rolesChanged {
    final current = widget.note.liveRoles;
    if (current.length != _roles.length) return true;
    for (final entry in _roles.entries) {
      if (current[entry.key] != entry.value) return true;
    }
    return false;
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_live) {
        final service = widget.collaboration ?? CollaborationService();
        for (final id in {...widget.note.liveRoles.keys, ..._roles.keys}) {
          if (widget.note.liveRoles[id] != _roles[id]) {
            await service.setLiveRole(
                noteId: widget.note.noteId, targetUserId: id, role: _roles[id]);
          }
        }
      } else {
        final repo = widget.repository ?? NoteRepository();
        for (final id in _copies) {
          await repo.shareNote(
              note: widget.note,
              targetUserId: id,
              ownerName: widget.note.ownerName,
              ownerEmail: widget.note.ownerEmail);
        }
      }
      if (mounted) {
        Navigator.pop(context, _live ? 'Live members saved' : 'Copy sent');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = _live
              ? 'Couldn’t save sharing changes. Reopen sharing to check access.'
              : 'Couldn’t finish sending copies. Check who received a copy before retrying.';
          _busy = false;
        });
      }
    }
  }

  void _openTeams(BuildContext context) {
    final navigator = Navigator.of(context);
    navigator.pop();
    navigator.push(MaterialPageRoute<void>(
        builder: (_) =>
            Scaffold(appBar: AppBar(), body: const ConnectionsPage())));
  }

  @override
  Widget build(BuildContext context) {
    final connections = context.watch<ConnectionViewModel>();
    final uid = connections.user?.uid ?? '';
    final accepted = connections.acceptedConnections;
    return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
              width: double.infinity,
              child: SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: true, label: Text('Edit together')),
                    ButtonSegment(value: false, label: Text('Send a copy')),
                  ],
                  selected: {_live},
                  onSelectionChanged: _busy
                      ? null
                      : (value) => setState(() => _live = value.single))),
          const SizedBox(height: 12),
          if (!_live)
            Text('They get their own copy. Their edits won’t change yours.',
                style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 4),
          if (accepted.isEmpty)
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                          'Add and accept a connection before sharing notes.'),
                      const SizedBox(height: 12),
                      OutlinedButton(
                          onPressed: () => _openTeams(context),
                          child: const Text('Go to Teams')),
                    ])),
          for (final c in accepted)
            Builder(builder: (_) {
              final id = c.otherUserId(uid);
              final selected =
                  _live ? _roles.containsKey(id) : _copies.contains(id);
              final name = c.otherName(uid);
              return Row(children: [
                Expanded(
                    child: CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: selected,
                        onChanged: _busy
                            ? null
                            : (v) => setState(() {
                                  if (_live) {
                                    if (v == true) {
                                      _roles[id] = context
                                          .read<SettingsViewModel>()
                                          .settings
                                          .livePerm;
                                    } else {
                                      _roles.remove(id);
                                    }
                                  } else {
                                    if (v == true) {
                                      _copies.add(id);
                                    } else {
                                      _copies.remove(id);
                                    }
                                  }
                                }),
                        title: Row(children: [
                          NotedAvatar(name: name, uid: id, size: 32),
                          const SizedBox(width: 10),
                          Expanded(
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                Text(name),
                                Text(c.otherEmail(uid),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style:
                                        Theme.of(context).textTheme.bodySmall)
                              ]))
                        ]))),
                if (_live && selected)
                  Tooltip(
                      message: 'Change access for $name',
                      child: TextButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() => _roles[id] =
                                  _roles[id] == 'edit' ? 'view' : 'edit'),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Text(
                                _roles[id] == 'edit' ? 'Can edit' : 'Can view'),
                            const SizedBox(width: 2),
                            const ReferenceIcon('chevronDown', size: 14)
                          ]))),
              ]);
            }),
          if (_live)
            for (final id in _roles.keys
                .where((id) => !accepted.any((c) => c.otherUserId(uid) == id))
                .toList())
              NotedRow(
                  title: 'Former connection',
                  subtitle: 'Still has access',
                  trailing: TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() => _roles.remove(id)),
                      child: const Text('Remove'))),
          if (_error != null)
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: NotedStatus.error(_error!)),
          const SizedBox(height: 12),
          NotedButton(
              _live
                  ? _roles.isEmpty
                      ? (_rolesChanged ? 'Remove access' : 'Choose people')
                      : 'Invite ${_roles.length == 1 ? '1 person' : '${_roles.length} people'}'
                  : _copies.isEmpty
                      ? 'Choose people'
                      : 'Send copy to ${_copies.length}',
              busy: _busy,
              onPressed:
                  (_live ? _roles.isEmpty && !_rolesChanged : _copies.isEmpty)
                      ? null
                      : _save),
          if (_live) ...[
            const SizedBox(height: 8),
            NotedButton(_copied ? 'Link copied' : 'Copy member link',
                kind: NotedButtonKind.secondary,
                icon: _copied ? 'check' : 'link',
                onPressed: _busy
                    ? null
                    : () async {
                        await Clipboard.setData(ClipboardData(
                            text: noteInviteLink(widget.note.noteId)));
                        if (mounted) setState(() => _copied = true);
                      }),
            const SizedBox(height: 4),
            Text('Only people with access can open this link.',
                style: Theme.of(context).textTheme.bodySmall),
            if (accepted.isNotEmpty)
              TextButton(
                  onPressed: _busy ? null : () => _openTeams(context),
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                          child: const Text('Invite a connection')),
          ],
          if (_live && widget.note.isLive)
            Center(
                child: TextButton(
                    onPressed: _busy
                        ? null
                        : () async {
                            final confirmed = await notedConfirm(context,
                                title: 'Stop live sharing?',
                                message:
                                    'Everyone collaborating on this note loses access right away. You can invite people again later.',
                                confirmLabel: 'Stop sharing',
                                destructive: true);
                            if (confirmed) {
                              setState(_roles.clear);
                              _save();
                            }
                          },
                    child: Text('Stop live sharing',
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error)))),
        ]);
  }
}
