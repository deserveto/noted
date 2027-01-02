import 'package:flutter/material.dart';

import '../models/organization_scope.dart';
import '../models/organization_task.dart';
import '../repositories/organization_repository.dart';
import '../repositories/organization_task_repository.dart';
import '../utils/error_messages.dart';
import 'noted_ui.dart';
import 'organization_ui.dart';

typedef AiTasksResult = ({
  int count,
  String organizationId,
  String channelId,
  String roomId,
  String roomName
});

typedef _Room = ({
  String id,
  String name,
  String organizationId,
  String organizationName,
  String channelId
});

/// Makes tasks of the items an answer found. Nothing is created before the
/// person has seen the list, chosen a room and confirmed.
Future<AiTasksResult?> showAiTasks(BuildContext context, List<String> items) =>
    showNotedSheet<AiTasksResult>(context,
        title: 'Add to tasks', builder: (_) => _AiTasks(items: items));

class _AiTasks extends StatefulWidget {
  const _AiTasks({required this.items});
  final List<String> items;

  @override
  State<_AiTasks> createState() => _AiTasksState();
}

class _AiTasksState extends State<_AiTasks> {
  final _organizations = OrganizationRepository();
  final _tasks = OrganizationTaskRepository();
  late Future<List<_Room>> _rooms = _load()..ignore();
  late final _chosen = {for (var i = 0; i < widget.items.length; i++) i};
  final _created = <int>{};
  String? _room, _error;
  bool _busy = false;

  Future<List<_Room>> _load() async {
    final organizations = [
      for (final item in await _organizations.list())
        if (!item.isArchived) item
    ];
    final rooms = await Future.wait(organizations.map((item) async => [
          for (final room in await _organizations.rooms(item.id))
            if (!room.archived && room.channelId != null)
              (
                id: room.id,
                name: room.name,
                organizationId: item.id,
                organizationName: item.name,
                channelId: room.channelId!
              )
        ]));
    final all = rooms.expand((list) => list).toList();
    final recent = OrgRecentContext.forUser(_organizations.userId)?.roomId;
    _room = all.any((room) => room.id == recent) ? recent : all.firstOrNull?.id;
    return all;
  }

  Future<void> _create(_Room room) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final role = await _tasks.role(room.id);
      if (role != ScopeRole.manager && role != ScopeRole.member) {
        if (mounted) {
          setState(() {
            _busy = false;
            _error = 'You can only read in ${room.name}. Choose another room.';
          });
        }
        return;
      }
      for (final i in _chosen.toList()..sort()) {
        final text = widget.items[i];
        final long = text.length > 200;
        await _tasks.save(
            room.id,
            OrganizationTaskDraft(
                title: long ? '${text.substring(0, 199)}…' : text,
                description: long ? text : ''),
            assign: role == ScopeRole.manager);
        if (!mounted) return;
        // So that trying again does not create it twice.
        setState(() {
          _chosen.remove(i);
          _created.add(i);
        });
      }
    } catch (error) {
      if (!mounted) return;
      final reason = friendlyError(error,
          fallback: 'Couldn’t create the tasks. Try again.');
      setState(() {
        _busy = false;
        _error = _created.isEmpty
            ? reason
            : '${pluralize(_created.length, 'task')} created. $reason';
      });
      return;
    }
    if (mounted) {
      Navigator.pop(context, (
        count: _created.length,
        organizationId: room.organizationId,
        channelId: room.channelId,
        roomId: room.id,
        roomName: room.name
      ));
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<_Room>>(
      future: _rooms,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return NotedStatus.error('Couldn’t load your rooms.',
              onRetry: () => setState(() {
                    _rooms = _load()..ignore();
                  }));
        }
        final rooms = snapshot.data;
        if (rooms == null) {
          return const NotedStatus.loading('Loading your rooms');
        }
        if (rooms.isEmpty) {
          return const NotedStatus.empty('No rooms yet',
              message: 'Create a room in one of your organizations first.');
        }
        final room = rooms.firstWhere((room) => room.id == _room);
        final several = rooms.map((room) => room.organizationId).toSet();
        return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, item) in widget.items.indexed)
                CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(item),
                    subtitle:
                        _created.contains(i) ? const Text('Created') : null,
                    value: _chosen.contains(i) || _created.contains(i),
                    onChanged: _busy || _created.contains(i)
                        ? null
                        : (on) => setState(() =>
                            on == true ? _chosen.add(i) : _chosen.remove(i))),
              const SizedBox(height: 12),
              NotedPickerField<String>(
                  label: 'Room',
                  value: room.id,
                  options: [
                    for (final room in rooms)
                      NotedOption(room.id, room.name,
                          detail:
                              several.length > 1 ? room.organizationName : null)
                  ],
                  onChanged: _busy
                      ? null
                      : (id) => setState(() {
                            _room = id;
                            _error = null;
                          })),
              if (_error != null) ...[
                const SizedBox(height: 12),
                NotedStatus.error(_error!),
              ],
              const SizedBox(height: 20),
              NotedButton(
                  _chosen.isEmpty
                      ? 'Choose tasks'
                      : 'Create ${pluralize(_chosen.length, 'task')}',
                  busy: _busy,
                  onPressed: _chosen.isEmpty ? null : () => _create(room)),
            ]);
      });
}
