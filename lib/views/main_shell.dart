import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../utils/note_navigation.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../viewmodels/note_viewmodel.dart';
import '../viewmodels/settings_viewmodel.dart';
import '../utils/app_tokens.dart';
import '../widgets/capsule_nav.dart';
import '../widgets/noted_ui.dart' show notedToast;
import '../widgets/reference_icon.dart';
import '../widgets/sync_status_banner.dart';
import 'ai_page.dart';
import 'connections_page.dart';
import 'home_page.dart';
import 'notes_page.dart';
import 'settings_page.dart';

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  /// Other screens ask the shell to show a tab (for example, a workspace).
  static final tabRequests = ValueNotifier<int?>(null);

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell>
    with SingleTickerProviderStateMixin {
  int _index = 0, _aiPrefill = 0;
  final _visited = <int>{0};
  late final AnimationController _transition = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 200), value: 1);
  String? _aiPrompt;
  Map<String, dynamic>? _aiScope;
  DateTime? _lastBack;

  /// The open tab, for the tabs themselves.
  late final _open = ValueNotifier(_index);

  // The same widgets every time, so that switching tabs rebuilds none of them.
  HomePage? _home;
  int _homeMinute = -1;
  late final _notes = NotesPage(onAsk: _ask);
  AiPage? _ai;

  Widget _page(int tab) {
    switch (tab) {
      case 0:
        // Home shows the time of day and how long ago notes changed.
        final minute = DateTime.now().minute;
        final home = _home;
        if (home != null && (_index != 0 || minute == _homeMinute)) return home;
        _homeMinute = minute;
        return _home = HomePage(
            onConnections: () => _navigate(3),
            onTeams: () => _navigate(3),
            onNavigate: _library,
            onProfile: () => Navigator.push(context,
                MaterialPageRoute<void>(builder: (_) => const SettingsPage())));
      case 1:
        return _notes;
      case 2:
        final ai = _ai;
        if (ai != null && ai.prefillToken == _aiPrefill) return ai;
        return _ai = AiPage(
            embedded: true,
            initialScope: _aiScope,
            initialPrompt: _aiPrompt,
            prefillToken: _aiPrefill);
      default:
        return _index == 3
            ? const ConnectionsPage(active: true)
            : const ConnectionsPage(active: false);
    }
  }

  @override
  void initState() {
    super.initState();
    MainShell.tabRequests.addListener(_onTabRequest);
  }

  void _onTabRequest() {
    final requested = MainShell.tabRequests.value;
    if (requested == null || !mounted) return;
    MainShell.tabRequests.value = null;
    _navigate(requested);
  }

  void _navigate(int index) {
    if (index == _index) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (MediaQuery.disableAnimationsOf(context) ||
        context.read<SettingsViewModel>().settings.reduceMotion) {
      _transition.value = 1;
    } else {
      _transition.forward(from: 0);
    }
    _open.value = index;
    setState(() {
      _index = index;
      _visited.add(index);
    });
  }

  @override
  void dispose() {
    MainShell.tabRequests.removeListener(_onTabRequest);
    _transition.dispose();
    _open.dispose();
    super.dispose();
  }

  void _library(String filter) {
    final vm = context.read<NoteViewModel>();
    vm.clearFilters();
    vm.updateSearch('');
    vm.updateSort(NoteSort.lastEdited);
    vm.updateLibraryFilter(filter == 'Favorites'
        ? LibraryFilter.favorites
        : filter == 'Live'
            ? LibraryFilter.live
            : LibraryFilter.all);
    _navigate(1);
  }

  void _ask(String? prompt, Map<String, dynamic> scope) {
    setState(() {
      _aiPrompt = prompt;
      _aiScope = scope;
      _aiPrefill++;
    });
    _navigate(2);
  }

  @override
  Widget build(BuildContext context) {
    final ai = context.watch<SettingsViewModel>().settings.aiEnabled;
    final destinations = <({int index, String label, String icon})>[
      (index: 0, label: 'Home', icon: 'home'),
      (index: 1, label: 'Notes', icon: 'notes'),
      if (ai) (index: 2, label: 'AI', icon: 'spark'),
      (index: 3, label: 'Teams', icon: 'people'),
    ];
    final visibleIndex = destinations.indexWhere((d) => d.index == _index);
    if (visibleIndex < 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _open.value = 0;
        setState(() => _index = 0);
      });
    }
    return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          if (_index != 0) {
            _navigate(0);
            return;
          }
          final now = DateTime.now();
          if (_lastBack != null &&
              now.difference(_lastBack!) < const Duration(seconds: 2)) {
            SystemNavigator.pop();
            return;
          }
          _lastBack = now;
          notedToast(context, 'Press back again to exit');
        },
        child: Scaffold(
          // Pages run on behind the floating capsule. Their bottom padding
          // then includes it.
          extendBody: true,
          body: Center(
              child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 700),
                  child: SlideTransition(
                      // A short step up, as if the page is laid down.
                      position: _transition
                          .drive(CurveTween(curve: AppMotion.ease))
                          .drive(Tween(
                              begin: const Offset(0, .008), end: Offset.zero)),
                      child: FadeTransition(
                          opacity: _transition
                              .drive(CurveTween(curve: AppMotion.ease))
                              .drive(Tween(begin: .3, end: 1.0)),
                          child: IndexedStack(
                              index: visibleIndex < 0 ? 0 : _index,
                              children: [
                                for (final tab in [0, 1, 2, 3])
                                  if (_visited.contains(tab))
                                    _ShellTab(
                                        index: tab,
                                        open: _open,
                                        child: _page(tab))
                                  else
                                    const SizedBox.shrink()
                              ]))))),
          floatingActionButton: _index == 0 || _index == 1
              ? FloatingActionButton(
                  tooltip: 'New note',
                  onPressed: () => createNote(context),
                  child: const ReferenceIcon('plus', size: 24))
              : null,
          bottomNavigationBar:
              Column(mainAxisSize: MainAxisSize.min, children: [
            SyncStatusBanner(uid: context.watch<AuthViewModel?>()?.user?.uid),
            CapsuleNav(
                items: [
                  for (final d in destinations) (label: d.label, icon: d.icon)
                ],
                index: visibleIndex < 0 ? 0 : visibleIndex,
                onSelect: (i) => _navigate(destinations[i].index)),
          ]),
        ));
  }
}

/// A tab that rests while another one is open. Its animations stop, and when
/// notes change it waits to be shown instead of rebuilding out of sight.
class _ShellTab extends StatelessWidget {
  const _ShellTab(
      {required this.index, required this.open, required this.child});
  final int index;
  final ValueListenable<int> open;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
      valueListenable: open,
      builder: (context, shown, page) =>
          TickerMode(enabled: shown == index, child: page!),
      child: InheritedProvider<NoteViewModel>.value(
          value: context.read<NoteViewModel>(),
          startListening: (element, notes) {
            var missed = false;
            void changed() {
              if (open.value == index) {
                element.markNeedsNotifyDependents();
              } else {
                missed = true;
              }
            }

            void shown() {
              if (!missed || open.value != index) return;
              missed = false;
              element.markNeedsNotifyDependents();
            }

            notes.addListener(changed);
            open.addListener(shown);
            return () {
              notes.removeListener(changed);
              open.removeListener(shown);
            };
          },
          child: child));
}
