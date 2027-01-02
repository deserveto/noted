import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/note_model.dart';
import '../models/workspace_model.dart';
import '../repositories/note_repository.dart';
import '../repositories/workspace_repository.dart';
import '../utils/error_messages.dart';

enum LibraryFilter { all, favorites, live }

enum NoteSort { lastEdited, dateCreated, title }

enum WorkspaceLibraryStatus { loading, ready, cached, unavailable }

class NoteViewModel extends ChangeNotifier {
  NoteViewModel(
    this._repository, {
    WorkspaceRepository? workspaceRepository,
  }) : _workspaceRepository = workspaceRepository ?? WorkspaceRepository();

  static const defaultCategories = [
    'Personal',
    'Projects',
    'Meetings',
    'Research',
    'Strategy',
    'Tasks',
    'For later',
  ];

  final NoteRepository _repository;
  final WorkspaceRepository _workspaceRepository;
  StreamSubscription<List<NoteModel>>? _notesSubscription;
  StreamSubscription<List<NoteModel>>? _pendingSubscription;
  StreamSubscription<WorkspaceLibrarySnapshot>? _workspaceSubscription;

  String? _boundUserId;
  List<NoteModel> _notes = [];
  List<NoteModel> _pendingSharedNotes = [];
  List<PersonalWorkspace> _workspaces = [];
  Map<String, String> _workspaceAssignments = const {};
  WorkspaceSelection _workspaceSelection = WorkspaceSelection.all;
  DateTime? _dateFilter;
  bool _dateFilterByEdited = false;
  WorkspaceSelection? _pendingWorkspaceSelection;
  WorkspaceLibraryStatus _workspaceStatus = WorkspaceLibraryStatus.loading;
  String? _workspaceErrorMessage;
  bool _workspaceAssignmentsKnown = false;
  String _searchQuery = '';
  int _searchRevision = 0;
  String _selectedCategory = 'All';
  LibraryFilter _libraryFilter = LibraryFilter.all;
  NoteSort _sort = NoteSort.lastEdited;
  bool _isDisposed = false;
  bool _isLoading = false;
  String? _errorMessage;

  String? get boundUserId => _boundUserId;
  Future<void> prepareRemoteAccount(String uid) async {
    try {
      await _repository.prepareAccount();
    } catch (error) {
      if (_boundUserId != uid || _isDisposed) return;
      _errorMessage =
          friendlyError(error, fallback: 'Couldn’t prepare shared notes.');
      notifyListeners();
    }
  }

  LibraryFilter get libraryFilter => _libraryFilter;
  NoteSort get sort => _sort;
  List<PersonalWorkspace> get workspaces => List.unmodifiable(_workspaces);
  WorkspaceSelection get workspaceSelection => _workspaceSelection;
  DateTime? get dateFilter => _dateFilter;
  bool get dateFilterByEdited => _dateFilterByEdited;
  WorkspaceLibraryStatus get workspaceStatus => _workspaceStatus;
  String? get workspaceErrorMessage => _workspaceErrorMessage;
  bool get workspaceAssignmentsKnown => _workspaceAssignmentsKnown;
  String get workspaceSelectionLabel {
    if (_workspaceSelection.isAll) return 'All workspaces';
    if (_workspaceSelection.isDefault) return 'Default';
    for (final workspace in _workspaces) {
      if (workspace.id == _workspaceSelection.workspaceId) {
        return workspace.name;
      }
    }
    return 'All workspaces';
  }

  List<NoteModel> get liveNotes => _notes.where((n) => n.isLive).toList();
  int get totalLive => liveNotes.length;

  List<NoteModel> get notes => List.unmodifiable(_notes);
  List<NoteModel> get pendingSharedNotes =>
      List.unmodifiable(_pendingSharedNotes);
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  String get searchQuery => _searchQuery;
  int get searchRevision => _searchRevision;
  String get selectedCategory => _selectedCategory;

  List<String> get categories {
    final values = <String>{...defaultCategories};
    for (final note in _notes) {
      if (note.category.trim().isNotEmpty) {
        values.add(note.category.trim());
      }
    }
    return values.toList()..sort();
  }

  List<NoteModel> get filteredNotes {
    return _notes.where((note) {
      final filterMatches = switch (_libraryFilter) {
        LibraryFilter.all => true,
        LibraryFilter.favorites => note.isFavorite,
        LibraryFilter.live => note.isLive,
      };
      return _workspaceMatches(note) &&
          _categoryMatches(note) &&
          _searchMatches(note) &&
          (_dateFilter == null ||
              _sameDay(_dateFilterByEdited ? note.updatedAt : note.createdAt,
                  _dateFilter!)) &&
          filterMatches;
    }).toList()
      ..sort((a, b) => switch (_sort) {
            NoteSort.lastEdited => b.updatedAt.compareTo(a.updatedAt),
            NoteSort.dateCreated => b.createdAt.compareTo(a.createdAt),
            NoteSort.title =>
              a.title.toLowerCase().compareTo(b.title.toLowerCase()),
          });
  }

  int get visibleAllCount => _visibleBeforeStatus().length;
  int get visibleFavoriteCount =>
      _visibleBeforeStatus().where((note) => note.isFavorite).length;
  int get visibleLiveCount =>
      _visibleBeforeStatus().where((note) => note.isLive).length;
  int get workspaceScopedCount => _notes.where(_workspaceMatches).length;

  List<NoteModel> get favoriteNotes {
    return _notes.where((note) => note.isFavorite).toList();
  }

  List<NoteModel> get recentNotes {
    return _notes.take(4).toList();
  }

  int get totalNotes => _notes.length;
  int get totalFavorites => favoriteNotes.length;

  bool matchesActiveFilters(NoteModel note) {
    final filterMatches = switch (_libraryFilter) {
      LibraryFilter.all => true,
      LibraryFilter.favorites => note.isFavorite,
      LibraryFilter.live => note.isLive,
    };
    return _workspaceMatches(note) &&
        _categoryMatches(note) &&
        _searchMatches(note) &&
        (_dateFilter == null ||
            _sameDay(_dateFilterByEdited ? note.updatedAt : note.createdAt,
                _dateFilter!)) &&
        filterMatches;
  }

  bool get hasActiveFilters =>
      _libraryFilter != LibraryFilter.all ||
      _selectedCategory != 'All' ||
      !_workspaceSelection.isAll ||
      _dateFilter != null;

  /// The workspace name shown on a card, or null for Default.
  String? workspaceNameFor(String noteId) {
    if (!_workspaceAssignmentsKnown) return null;
    final id =
        _workspaceAssignments[noteId] ?? WorkspaceSelection.defaultWorkspaceId;
    if (id == WorkspaceSelection.defaultWorkspaceId) return null;
    for (final workspace in _workspaces) {
      if (workspace.id == id) return workspace.name;
    }
    return null;
  }

  int workspaceNoteCount(String workspaceId) => _notes.where((note) {
        final assigned = _workspaceAssignments[note.noteId] ??
            WorkspaceSelection.defaultWorkspaceId;
        return assigned == workspaceId;
      }).length;

  static String normalizeCategory(String raw) {
    final collapsed = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (collapsed.isEmpty) return '';
    return collapsed[0].toUpperCase() + collapsed.substring(1);
  }

  String canonicalCategory(String raw) {
    final normalized = normalizeCategory(raw);
    if (normalized.isEmpty) return '';
    for (final existing in categories) {
      if (existing.toLowerCase() == normalized.toLowerCase()) return existing;
    }
    return normalized;
  }

  Future<void> renameCategory(String from, String to) async {
    final target = canonicalCategory(to);
    if (from == target || target.isEmpty || target.toLowerCase() == 'all') {
      return;
    }
    final affected =
        _notes.where((note) => note.category == from).toList(growable: false);
    if (affected.isEmpty) return;
    final updated = {
      for (final note in affected) note.noteId: note.copyWith(category: target)
    };
    _notes = [
      for (final note in _notes) updated[note.noteId] ?? note,
    ];
    notifyListeners();
    for (final note in affected) {
      try {
        await _repository.updateNote(note.copyWith(category: target),
            base: note);
      } catch (_) {
        // The stream reports the real state; one failed row keeps its category.
      }
    }
  }

  Future<void> deleteCategory(String name, {String fallback = 'Personal'}) =>
      renameCategory(name, fallback);

  void clearFilters() {
    _libraryFilter = LibraryFilter.all;
    _selectedCategory = 'All';
    _workspaceSelection = WorkspaceSelection.all;
    _pendingWorkspaceSelection = null;
    _dateFilter = null;
    _dateFilterByEdited = false;
    _persistWorkspaceSelection();
    notifyListeners();
  }

  void updateDateFilter(DateTime? date, {bool edited = false}) {
    _dateFilter = date;
    _dateFilterByEdited = date == null ? false : edited;
    notifyListeners();
  }

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  void bindUser(String? userId) {
    if (_boundUserId == userId && userId != null) {
      return;
    }

    _boundUserId = userId;
    _notesSubscription?.cancel();
    _pendingSubscription?.cancel();
    _workspaceSubscription?.cancel();
    _notes = [];
    _pendingSharedNotes = [];
    _workspaces = [];
    _workspaceAssignments = const {};
    _workspaceSelection = WorkspaceSelection.all;
    _pendingWorkspaceSelection = null;
    _workspaceStatus = WorkspaceLibraryStatus.loading;
    _workspaceErrorMessage = null;
    _workspaceAssignmentsKnown = false;
    _searchQuery = '';
    _searchRevision++;
    _selectedCategory = 'All';
    _libraryFilter = LibraryFilter.all;
    _dateFilter = null;
    _dateFilterByEdited = false;
    _sort = NoteSort.lastEdited;
    _isLoading = false;
    _errorMessage = null;

    if (userId == null) {
      notifyListeners();
      return;
    }

    _isLoading = true;
    notifyListeners();
    _notesSubscription = _repository.watchNotes(userId).listen(
      (notes) {
        if (_boundUserId != userId) return;
        final merged = _keepUnchanged(_notes, notes);
        if (identical(merged, _notes) && !_isLoading && _errorMessage == null) {
          return;
        }
        _notes = merged;
        _errorMessage = null;
        _isLoading = false;
        notifyListeners();
      },
      onError: (Object error) {
        if (_boundUserId != userId) return;
        _errorMessage =
            friendlyError(error, fallback: 'Couldn’t load your notes.');
        _isLoading = false;
        notifyListeners();
      },
    );
    _pendingSubscription = _repository.watchPendingSharedNotes(userId).listen(
      (notes) {
        if (_boundUserId != userId) return;
        final merged = _keepUnchanged(_pendingSharedNotes, notes);
        if (identical(merged, _pendingSharedNotes)) return;
        _pendingSharedNotes = merged;
        notifyListeners();
      },
      onError: (Object error) {
        if (_boundUserId != userId) return;
        _errorMessage =
            friendlyError(error, fallback: 'Couldn’t load shared notes.');
        notifyListeners();
      },
    );
    _bindWorkspaceState(userId);
  }

  /// The library refreshes every 30 seconds and usually nothing changed.
  /// Returns [current] itself in that case; otherwise [next], reusing every
  /// unchanged note so its cached text survives and its card can skip work.
  static List<NoteModel> _keepUnchanged(
      List<NoteModel> current, List<NoteModel> next) {
    final known = {for (final note in current) note.noteId: note};
    var same = current.length == next.length;
    final merged = <NoteModel>[];
    for (final (i, note) in next.indexed) {
      final old = known[note.noteId];
      final kept = old != null && old.sameAs(note) ? old : note;
      merged.add(kept);
      same = same && identical(kept, current[i]);
    }
    return same ? current : merged;
  }

  void _bindWorkspaceState(String userId) {
    _workspaceSubscription = _workspaceRepository.watchLibrary(userId).listen(
      (snapshot) {
        if (_boundUserId != userId) return;
        _applyWorkspaceSnapshot(snapshot);
      },
      onError: (Object error) {
        if (_boundUserId != userId) return;
        _workspaceStatus = WorkspaceLibraryStatus.unavailable;
        _workspaceErrorMessage =
            friendlyError(error, fallback: 'Couldn’t load workspaces.');
        notifyListeners();
      },
    );
    _workspaceRepository.loadSelection(userId).then((selection) {
      if (_boundUserId != userId) return;
      _pendingWorkspaceSelection = selection;
      _resolvePendingWorkspaceSelection();
      notifyListeners();
    }).catchError((Object _) {});
  }

  void _applyWorkspaceSnapshot(WorkspaceLibrarySnapshot snapshot) {
    final before = _workspaceSignature();
    _workspaces = snapshot.workspaces;
    _workspaceAssignments = snapshot.assignments;
    _workspaceAssignmentsKnown = snapshot.hasAssignmentData;
    _workspaceErrorMessage = snapshot.errorMessage;
    if (!snapshot.hasAssignmentData) {
      _workspaceStatus = WorkspaceLibraryStatus.unavailable;
    } else {
      _workspaceStatus = snapshot.fromCache
          ? WorkspaceLibraryStatus.cached
          : WorkspaceLibraryStatus.ready;
    }
    _resolvePendingWorkspaceSelection();
    _ensureWorkspaceSelectionExists();
    if (before != _workspaceSignature()) notifyListeners();
  }

  String _workspaceSignature() => [
        _workspaceStatus.name,
        _workspaceErrorMessage,
        _workspaceAssignmentsKnown,
        _workspaceSelection.workspaceId,
        for (final item in _workspaces) '${item.id}=${item.name}',
        for (final item in _workspaceAssignments.entries)
          '${item.key}>${item.value}',
      ].join('\n');

  void _resolvePendingWorkspaceSelection() {
    final pending = _pendingWorkspaceSelection;
    if (pending == null) return;
    if (!_workspaceAssignmentsKnown && !pending.isAll) return;
    _pendingWorkspaceSelection = null;
    if (pending.isNamed &&
        !_workspaces.any((workspace) => workspace.id == pending.workspaceId)) {
      _workspaceSelection = WorkspaceSelection.all;
      _persistWorkspaceSelection();
      return;
    }
    _workspaceSelection = pending;
  }

  void _ensureWorkspaceSelectionExists() {
    if (!_workspaceSelection.isNamed) return;
    if (_workspaces
        .any((workspace) => workspace.id == _workspaceSelection.workspaceId)) {
      return;
    }
    _workspaceSelection = WorkspaceSelection.all;
    _persistWorkspaceSelection();
  }

  void updateWorkspaceSelection(WorkspaceSelection selection) {
    if (!selection.isAll) {
      if (!_workspaceAssignmentsKnown) return;
      if (selection.isNamed &&
          !_workspaces
              .any((workspace) => workspace.id == selection.workspaceId)) {
        return;
      }
    }
    _workspaceSelection = selection;
    _pendingWorkspaceSelection = null;
    _persistWorkspaceSelection();
    notifyListeners();
  }

  void resetWorkspaceSelection() =>
      updateWorkspaceSelection(WorkspaceSelection.all);

  void retryWorkspaces() {
    if (_boundUserId == null) return;
    _workspaceStatus = WorkspaceLibraryStatus.loading;
    _workspaceErrorMessage = null;
    notifyListeners();
    _workspaceRepository.refresh();
  }

  void _persistWorkspaceSelection() {
    final userId = _boundUserId;
    if (userId == null) return;
    _workspaceRepository
        .saveSelection(userId, _workspaceSelection)
        .catchError((Object _) {});
  }

  void updateLibraryFilter(LibraryFilter filter) {
    _libraryFilter = filter;
    notifyListeners();
  }

  void updateSort(NoteSort sort) {
    _sort = sort;
    notifyListeners();
  }

  void retry() {
    final uid = _boundUserId;
    _boundUserId = null;
    bindUser(uid);
  }

  Future<String?> saveNoteAndReturnId(NoteModel note) async {
    String? id;
    await _runAction(() async {
      if (note.noteId.isEmpty) {
        id = await _repository.createNote(note);
      } else {
        await _repository.updateNote(note);
        id = note.noteId;
      }
    });
    return id;
  }

  Future<void> restoreNote(String noteId) =>
      _runAction(() => _repository.restoreNote(noteId));

  void updateSearch(String query) {
    _searchQuery = query;
    _searchRevision++;
    notifyListeners();
  }

  void updateCategory(String category) {
    _selectedCategory = category;
    notifyListeners();
  }

  Future<void> saveNote(NoteModel note) async {
    await _runAction(() async {
      if (note.noteId.isEmpty) {
        await _repository.addNote(note);
      } else {
        await _repository.updateNote(note);
      }
    });
  }

  Future<void> deleteNote(String noteId) async {
    await _runAction(() => _repository.deleteNote(noteId));
  }

  Future<void> toggleFavorite(NoteModel note) async {
    final index = _notes.indexWhere((n) => n.noteId == note.noteId);
    final previous = index < 0 ? null : _notes[index];
    if (previous != null) {
      _notes = List<NoteModel>.of(_notes)
        ..[index] = previous.copyWith(isFavorite: !previous.isFavorite);
      notifyListeners();
    }
    try {
      await _repository.toggleFavorite(note);
    } catch (error) {
      if (previous != null) {
        final current = _notes.indexWhere((n) => n.noteId == note.noteId);
        if (current >= 0) {
          _notes = List<NoteModel>.of(_notes)..[current] = previous;
        }
      }
      _errorMessage =
          friendlyError(error, fallback: 'Couldn’t update favorite.');
      notifyListeners();
    }
  }

  Future<void> shareNote(
    NoteModel note,
    String targetUserId, {
    String? ownerName,
    String? ownerEmail,
  }) async {
    if (targetUserId.trim().isEmpty ||
        note.pendingSharedWithUserIds.contains(targetUserId)) {
      return;
    }
    await _runAction(
      () => _repository.shareNote(
        note: note,
        targetUserId: targetUserId,
        ownerName: ownerName,
        ownerEmail: ownerEmail,
      ),
    );
  }

  Future<void> acceptShare(
    String noteId, {
    String ownerName = '',
    String ownerEmail = '',
  }) async {
    final userId = _boundUserId;
    if (userId == null) return;
    await _runAction(() => _repository.acceptShare(
          noteId,
          userId,
          ownerName: ownerName,
          ownerEmail: ownerEmail,
        ));
  }

  /// Server-only authorization and content; never an offline invitation snapshot.
  Stream<NoteModel?> watchSharedPreview(String noteId) =>
      _repository.watchSharedPreview(noteId);

  Future<void> declineShare(String noteId) async {
    final userId = _boundUserId;
    if (userId == null) return;
    await _runAction(() => _repository.declineShare(noteId, userId));
  }

  Future<void> _runAction(Future<void> Function() action) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      await action();
    } catch (error) {
      _errorMessage = friendlyError(error);
    }
    _isLoading = false;
    notifyListeners();
  }

  @override
  void notifyListeners() {
    if (!_isDisposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _notesSubscription?.cancel();
    _pendingSubscription?.cancel();
    _workspaceSubscription?.cancel();
    super.dispose();
  }

  bool _workspaceMatches(NoteModel note) {
    if (_workspaceSelection.isAll) return true;
    if (!_workspaceAssignmentsKnown) return false;
    final workspaceId = _workspaceAssignments[note.noteId] ??
        WorkspaceSelection.defaultWorkspaceId;
    return workspaceId == _workspaceSelection.workspaceId;
  }

  bool _categoryMatches(NoteModel note) =>
      _selectedCategory == 'All' || note.category == _selectedCategory;

  bool _searchMatches(NoteModel note) => note.matches(_searchQuery);

  List<NoteModel> _visibleBeforeStatus() => _notes
      .where((note) =>
          _workspaceMatches(note) &&
          _categoryMatches(note) &&
          _searchMatches(note))
      .toList();
}
