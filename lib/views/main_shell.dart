import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../utils/note_navigation.dart';
import '../utils/app_colors.dart';
import '../utils/app_tokens.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../viewmodels/note_viewmodel.dart';
import '../viewmodels/settings_viewmodel.dart';
import '../widgets/noted_ui.dart' show notedToast;
import '../widgets/reference_icon.dart';
import '../widgets/sync_status_banner.dart';
import 'ai_page.dart';
import 'connections_page.dart';
import 'home_page.dart';
import 'notes_page.dart';
import 'profile_page.dart';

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
    setState(() {
      _index = index;
      _visited.add(index);
    });
  }

  @override
  void dispose() {
    MainShell.tabRequests.removeListener(_onTabRequest);
    _transition.dispose();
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
    final theme = Theme.of(context),
        ai = context.watch<SettingsViewModel>().settings.aiEnabled;
    final destinations = <({int index, String label, String icon})>[
      (index: 0, label: 'Home', icon: 'home'),
      (index: 1, label: 'Notes', icon: 'notes'),
      if (ai) (index: 2, label: 'AI', icon: 'spark'),
      (index: 3, label: 'Teams', icon: 'people'),
      (index: 4, label: 'Profile', icon: 'user')
    ];
    final visibleIndex = destinations.indexWhere((d) => d.index == _index);
    if (visibleIndex < 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _index = 0);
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
              body: Center(
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 700),
                      child: FadeTransition(
                  opacity: _transition.drive(Tween(begin: .94, end: 1.0)),
                  child: IndexedStack(
                      index: visibleIndex < 0 ? 0 : _index,
                      children: [
                        if (_visited.contains(0))
                          HomePage(
                              onConnections: () => _navigate(3),
                              onTeams: () => _navigate(3),
                              onNavigate: _library,
                              onProfile: () => _navigate(4))
                        else
                          const SizedBox.shrink(),
                        if (_visited.contains(1))
                          NotesPage(onAsk: _ask)
                        else
                          const SizedBox.shrink(),
                        if (_visited.contains(2))
                          AiPage(
                              embedded: true,
                              initialScope: _aiScope,
                              initialPrompt: _aiPrompt,
                              prefillToken: _aiPrefill)
                        else
                          const SizedBox.shrink(),
                        if (_visited.contains(3))
                          ConnectionsPage(active: _index == 3)
                        else
                          const SizedBox.shrink(),
                        if (_visited.contains(4))
                          ProfilePage(onConnections: () => _navigate(3))
                        else
                          const SizedBox.shrink()
                      ])))),
              floatingActionButton: _index == 0 || _index == 1
                  ? FloatingActionButton(
                      tooltip: 'New note',
                      onPressed: () => createNote(context),
                      child: const ReferenceIcon('plus', size: 24))
                  : null,
              bottomNavigationBar:
                  Column(mainAxisSize: MainAxisSize.min, children: [
                SyncStatusBanner(
                    uid: context.watch<AuthViewModel?>()?.user?.uid),
                DecoratedBox(
                    decoration: BoxDecoration(
                        border:
                            Border(top: BorderSide(color: theme.dividerColor))),
                    child: NavigationBar(
                        indicatorColor: Colors.transparent,
                        selectedIndex: visibleIndex < 0 ? 0 : visibleIndex,
                        onDestinationSelected: (i) =>
                            _navigate(destinations[i].index),
                        backgroundColor: theme.scaffoldBackgroundColor,
                        height: 72 +
                            (MediaQuery.textScalerOf(context).scale(11) - 11)
                                .clamp(0, 22)
                                .toDouble(),
                        labelBehavior:
                            MediaQuery.textScalerOf(context).scale(11) > 15
                                ? NavigationDestinationLabelBehavior
                                    .onlyShowSelected
                                : NavigationDestinationLabelBehavior.alwaysShow,
                        destinations: [
                          for (final d in destinations)
                            NavigationDestination(
                                icon: ReferenceIcon(d.icon),
                                selectedIcon: Container(
                                    width: 48,
                                    height: 28,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                        color: AppColors.noteColorFor(
                                            theme.brightness, 2),
                                        borderRadius: BorderRadius.circular(
                                            AppRadii.pill)),
                                    child: ReferenceIcon(d.icon,
                                        color:
                                            theme.brightness == Brightness.dark
                                                ? theme.colorScheme.onSurface
                                                : theme.colorScheme.primary)),
                                tooltip: d.label,
                                label: d.label)
                        ])),
              ]),
            ));
  }
}
