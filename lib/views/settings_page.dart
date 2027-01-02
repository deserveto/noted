import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/account_services.dart';
import '../services/media_url_resolver.dart';
import '../services/offline_note_store.dart';
import '../services/room_draft_store.dart';
import '../services/workspace_cache_store.dart';
import '../utils/app_tokens.dart';
import '../widgets/noted_ui.dart';
import '../services/recently_deleted_page.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../viewmodels/note_viewmodel.dart';
import '../viewmodels/settings_viewmodel.dart';
import '../viewmodels/update_viewmodel.dart';
import '../services/update_service.dart';
import '../models/settings_model.dart';
import 'updates_page.dart';
import 'workspaces_page.dart';

/// The person's profile and everything they can change. Each group opens on its
/// own page; a search shows the matching settings of all of them at once.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, this.group});

  /// The one group to show. Null for the overview.
  final String? group;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  int _matchingRows = 0;
  String _query = '', _version = 'Loading…';
  final _search = TextEditingController();
  @override
  void initState() {
    super.initState();
    PackageInfo.fromPlatform().then((info) {
      if (mounted) {
        setState(() => _version =
            '${info.version} (${info.buildNumber})${UpdateService.channel.isEmpty ? '' : ' · ${UpdateService.channel}'}');
      }
    }).catchError((Object _) {
      if (mounted) setState(() => _version = 'Unavailable');
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _toast(String text) {
    if (mounted) {
      notedToast(context, text);
    }
  }

  Future<void> _action(Future<void> Function() action,
      [String? success]) async {
    try {
      await action();
      if (success != null) _toast(success);
    } catch (error) {
      _toast('Couldn’t complete this action. Try again.');
    }
  }

  Future<void> _clearAiHistory() async {
    final vm = context.read<SettingsViewModel>();
    await clearNotedAIHistory();
    vm.invalidateAiHistory();
  }

  Future<bool> _confirmPartialExport(List<String> unavailableSections) async {
    if (!mounted) return false;
    const labels = {
      'workspaces': 'Workspaces',
      'workspaceAssignments': 'Note assignments',
      'studyDecks': 'Other saved items',
    };
    final names = unavailableSections
        .map((section) => labels[section] ?? section)
        .join(', ');
    return notedConfirm(context,
        title: 'Some export data is unavailable',
        message: 'Could not load: $names. The file will contain notes only. '
            'Attachment files are not included, and Noted cannot restore '
            'this JSON automatically. Export notes only?',
        confirmLabel: 'Export notes only');
  }

  Future<void> _set(String key, Object value) async {
    final vm = context.read<SettingsViewModel>();
    if (key == 'appLock') {
      try {
        if (!await AppLockService().authenticate()) return;
      } catch (error) {
        _toast('Couldn’t complete this action. Try again.');
        return;
      }
    }
    if (key == 'aiHistory' && value == false) {
      // Turning history off keeps existing chats; clearing is explicit.
    }
    if (!await vm.update({key: value})) {
      _toast(vm.errorMessage ?? 'Couldn’t save settings.');
    }
  }

  Widget _toggle(String key, String label, [String? desc]) {
    final settings = context.watch<SettingsViewModel>().settings;
    return NotedRow.toggle(
        title: label,
        subtitle: desc,
        on: key == 'nOrganizations'
            ? settings.organizationEmails
            : settings.toMap()[key] == true,
        onChanged: (v) => _set(key, v));
  }

  Widget _choice(String key, String label, Map<String, String> options) {
    final value = context.watch<SettingsViewModel>().settings.toMap()[key];
    return NotedRow(
        title: label,
        value: options[value] ?? '$value',
        onTap: () async {
          final picked =
              await showNotedOptions<String>(context, title: label, options: [
            for (final option in options.entries)
              NotedOption(option.key, option.value,
                  selected: option.key == value)
          ]);
          if (picked != null && mounted) await _set(key, picked.value);
        });
  }

  /// A group shows the rows that match the search, or nothing. Each row is
  /// found by its title, its description and its group.
  ///
  /// Without a search the overview has one row for each group, with its most
  /// important [value].
  Widget _group(String title, List<Widget> rows, {String? value}) {
    if (widget.group != null) {
      return widget.group == title
          ? NotedSection(children: rows)
          : const SizedBox.shrink();
    }
    final query = _query.toLowerCase().trim();
    if (query.isEmpty) {
      return NotedRow(
          title: title,
          value: value,
          onTap: () => _open(SettingsPage(group: title)));
    }
    final found = [
      for (final row in rows)
        if ('$title ${_words(row)}'.toLowerCase().contains(query)) row
    ];
    if (found.isEmpty) return const SizedBox.shrink();
    _matchingRows += found.length;
    return NotedSection(title: title, children: found);
  }

  Widget _workspaces() {
    if (_query.trim().isNotEmpty) _matchingRows++;
    return NotedRow(
        title: 'Workspaces', onTap: () => _open(const WorkspacesPage()));
  }

  String _words(Widget row) => switch (row) {
        NotedRow(:final title, :final subtitle) => '$title ${subtitle ?? ''}',
        _Labelled(:final title) => title,
        _ => '',
      };

  void _open(Widget page) =>
      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    _matchingRows = 0;
    final user = context.watch<AuthViewModel>().user;
    final vm = context.watch<SettingsViewModel>();
    final s = vm.settings;
    final updates = context.watch<UpdateViewModel?>();
    final theme = Theme.of(context);
    final group = widget.group;
    final groups = _groups(context, s, updates);
    final error = vm.errorMessage == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(top: 12),
            child: NotedStatus.error(vm.errorMessage!));
    if (group != null) {
      return NotedPage(
          title: group, children: [if (error != null) error, ...groups]);
    }
    return NotedPage(title: 'Settings', children: [
      if (_query.isEmpty)
        Semantics(
            button: true,
            hint: 'Edit profile',
            child: InkWell(
                borderRadius: AppRadii.controlAll,
                onTap: () => showEditProfile(context),
                child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(children: [
                      NotedAvatar(
                          name: user?.name ?? '',
                          photoUrl: user?.avatarUrl,
                          size: 64),
                      const SizedBox(width: 16),
                      Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                            Text(user?.name ?? '',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.headlineSmall?.copyWith(
                                    fontSize: 24,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: -.5)),
                            Text(user?.email ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant)),
                          ])),
                    ])))),
      const SizedBox(height: 10),
      NotedSearchField(
          controller: _search,
          label: 'Search settings',
          onChanged: (v) => setState(() => _query = v)),
      if (error != null) error,
      const SizedBox(height: 10),
      if (_query.trim().isEmpty)
        NotedSection(children: [
          ...groups,
          NotedRow(
              title: 'Log out', danger: true, chevron: false, onTap: _logOut),
        ])
      else ...[
        ...groups,
        if (_matchingRows == 0)
          NotedStatus.empty('No settings match “$_query”'),
      ],
    ]);
  }

  List<Widget> _groups(
          BuildContext context, SettingsModel s, UpdateViewModel? updates) =>
      [
        _group(
            'Appearance',
            [
              _Labelled('Theme',
                  child: SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<String>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(value: 'light', label: Text('Light')),
                            ButtonSegment(value: 'dark', label: Text('Dark')),
                            ButtonSegment(
                                value: 'system', label: Text('System')),
                          ],
                          selected: {s.theme},
                          onSelectionChanged: (v) => _set('theme', v.single)))),
              _choice('density', 'Card density',
                  {'comfortable': 'Comfortable', 'compact': 'Compact'}),
              _toggle('reduceMotion', 'Reduce motion'),
            ],
            value:
                const {'light': 'Light', 'dark': 'Dark'}[s.theme] ?? 'System'),
        _group(
            'Writing',
            [
              _Labelled('Editor text size',
                  value: '${s.textSize.round()}px',
                  child: Column(children: [
                    Slider(
                        value: s.textSize.clamp(14, 20),
                        min: 14,
                        max: 20,
                        divisions: 6,
                        label: '${s.textSize.round()}px',
                        onChanged: (v) => _set('textSize', v)),
                    Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                            'Send the revised project brief before Friday.',
                            style:
                                TextStyle(fontSize: s.textSize, height: 1.6))),
                  ])),
              _choice('defaultCat', 'Default category', {
                for (final cat in {
                  ...context.watch<NoteViewModel>().categories,
                  'Personal'
                })
                  cat: cat
              }),
              _choice('defaultColor', 'New note color', {
                'auto': 'Rotate automatically',
                'blue': 'Powder blue',
                'pink': 'Blush pink',
                'mint': 'Mint',
                'yellow': 'Butter yellow',
                'peach': 'Peach',
                'lav': 'Lavender'
              }),
              _toggle('spellcheck', 'Spell check'),
              _toggle('wordCount', 'Show word count'),
            ],
            value: '${s.textSize.round()}px'),
        if (widget.group == null &&
            'workspaces'.contains(_query.toLowerCase().trim()))
          _workspaces(),
        _group('Library & calendar', [
          _choice(
              'defaultView', 'Default view', {'grid': 'Grid', 'list': 'List'}),
          _choice('defaultSort', 'Default sort', {
            'Last edited': 'Last edited',
            'Date created': 'Date created',
            'Title A–Z': 'Title A–Z'
          }),
          _choice('weekStart', 'Week starts on',
              {'mon': 'Monday', 'sun': 'Sunday'}),
          _toggle('calendarDots', 'Show note dots on Home'),
        ]),
        _group(
            'Noted AI',
            [
              _toggle('aiEnabled', 'Enable Noted AI',
                  'AI never changes a note without your approval.'),
              if (s.aiEnabled) ...[
                _choice('aiLength', 'Response length', {
                  'concise': 'Concise',
                  'balanced': 'Balanced',
                  'detailed': 'Detailed'
                }),
                _choice('aiTone', 'Tone',
                    {'friendly': 'Friendly', 'academic': 'Academic'}),
                _toggle('aiSources', 'Always show sources'),
                _toggle('aiHistory', 'Keep chat history'),
                NotedRow(
                    title: 'Clear AI chat history',
                    danger: true,
                    chevron: false,
                    onTap: () => _confirm(
                        'Clear AI chat history?',
                        'This permanently removes your saved AI conversations.',
                        'Clear',
                        () => _action(
                            _clearAiHistory, 'AI chat history cleared'))),
              ],
            ],
            value: s.aiEnabled ? 'On' : 'Off'),
        _group('Sharing & collaboration', [
          _choice('requests', 'Who can send requests', {
            'everyone': 'Everyone',
            'mutual': 'Friends of connections',
            'nobody': 'No one'
          }),
          _choice('livePerm', 'Default live permission',
              {'edit': 'Can edit', 'view': 'Can view'}),
          _toggle('presence', 'Show my presence',
              'Let others see when you’re in a live note'),
          _toggle('reshare', 'Allow copies to be re-shared'),
        ]),
        _group('Notifications', [
          _toggle('nLive', 'Live note activity'),
          _toggle('nOrganizations', 'Organization emails',
              'Assigned tasks and access changes'),
          _toggle('nRequests', 'Connection requests'),
          _toggle('nCopies', 'Notes shared with me'),
          _toggle('nRecap', 'Weekly recap'),
          _toggle('quietHours', 'Quiet hours', '10 pm – 7 am'),
        ]),
        _group('Privacy & data', [
          _toggle('appLock', 'App lock'),
          NotedRow(
              title: 'Export all notes',
              subtitle:
                  'JSON, without attachments. Can’t be restored automatically.',
              onTap: () => _action(() => ExportService().share(
                  context.read<NoteViewModel>().notes,
                  confirmPartial: _confirmPartialExport))),
          NotedRow(
              title: 'Recently deleted',
              onTap: () => _open(const RecentlyDeletedPage())),
          NotedRow(
              title: 'Remove downloaded data',
              subtitle: 'Notes, workspaces and room drafts on this device',
              chevron: false,
              onTap: _removeDownloadedData),
          NotedRow(
              title: 'Reset settings', chevron: false, onTap: () => _reset(s)),
        ]),
        _group('Account', [
          NotedRow(
              title: 'Edit profile', onTap: () => showEditProfile(context)),
          NotedRow(title: 'Change password', onTap: _password),
          NotedRow(
              title: 'Delete account',
              danger: true,
              chevron: false,
              onTap: _delete),
        ]),
        _group(
            'Support & about',
            [
              NotedRow(title: 'Send feedback', onTap: _sendFeedback),
              NotedRow(title: 'Version', value: _version),
              if (updates != null && updates.enabled) ...[
                NotedRow(
                    title: 'Check for updates',
                    onTap: () => _open(UpdatesPage(vm: updates))),
                NotedRow(
                    title: 'Release history',
                    onTap: () =>
                        _open(UpdatesPage(vm: updates, history: true))),
              ],
            ],
            value: _version.split(' ').first),
      ];

  Future<void> _reset(SettingsModel current) => _confirm(
          'Reset all settings?',
          'Appearance, writing, AI and notification preferences go back to defaults. Your notes aren’t affected.',
          'Reset', () async {
        final vm = context.read<SettingsViewModel>();
        if (current.appLock) {
          try {
            if (!await AppLockService().authenticate()) return;
          } catch (_) {
            _toast('Authenticate to reset settings.');
            return;
          }
        }
        if (await vm.reset()) _toast('Settings reset');
      });

  Future<void> _sendFeedback() => _action(() async {
        const email = String.fromEnvironment('NOTED_FEEDBACK_EMAIL');
        final target = email.isEmpty
            ? Uri.https('github.com', '/deserveto/noted/issues/new')
            : Uri(scheme: 'mailto', path: email);
        if (!await launchUrl(target)) {
          throw StateError('Couldn’t open feedback.');
        }
      });

  Future<void> _removeDownloadedData() async {
    final uid = context.read<AuthViewModel>().user?.uid ?? '';
    if (uid.isEmpty) return;
    await const OfflineNoteStore().loadOutbox(uid);
    if (!mounted) return;
    if ((OfflineNoteStore.pendingWrites.value[uid] ?? 0) > 0) {
      _toast('Changes are waiting to sync. Upload them before removing data.');
      return;
    }
    final confirmed = await notedConfirm(context,
        title: 'Remove downloaded data?',
        message:
            'Downloaded note copies, cached workspaces and room drafts are removed from this device. Notes on the server are not deleted.',
        confirmLabel: 'Remove',
        destructive: true);
    if (!confirmed) return;
    await const OfflineNoteStore().clearUser(uid);
    await const WorkspaceCacheStore().clearUser(uid);
    await const RoomDraftStore().clearUser(uid);
    MediaUrlResolver.clearCache();
    if (mounted) _toast('Downloaded data removed');
  }

  Future<void> _logOut() async {
    final auth = context.read<AuthViewModel>();
    final uid = auth.user?.uid ?? '';
    if (uid.isNotEmpty) {
      await const OfflineNoteStore().loadOutbox(uid);
    }
    if (!mounted) return;
    final pending = OfflineNoteStore.pendingWrites.value[uid] ?? 0;
    final choice = await showNotedOptions<bool>(context,
        title: 'Log out of Noted?',
        message: pending > 0
            ? 'Changes waiting to sync must upload before downloaded notes can be removed from this device.'
            : null,
        options: [
          const NotedOption(false, 'Log out and keep a local copy',
              detail:
                  'Downloaded notes stay for this account. Room drafts are cleared.'),
          NotedOption(true, 'Log out and remove notes',
              detail: pending > 0
                  ? 'Unavailable while changes are waiting to sync.'
                  : 'Clears downloaded notes from this device.',
              danger: true,
              enabled: pending == 0),
        ]);
    final remove = choice?.value;
    if (remove == null || !mounted) return;
    try {
      await auth.signOut(removeDownloadedNotes: remove);
      if (mounted) Navigator.popUntil(context, (route) => route.isFirst);
    } catch (_) {
      _toast('Couldn’t log out. Check your connection and try again.');
    }
  }

  Future<void> _confirm(String title, String body, String cta,
      Future<void> Function() action) async {
    final accepted = await notedConfirm(context,
        title: title, message: body, confirmLabel: cta, destructive: true);
    if (accepted) await action();
  }

  Future<void> _password() => _accountForm(context, 'password');

  Future<void> _delete() => _accountForm(context, 'delete');
}

/// A setting with its control below the title.
class _Labelled extends StatelessWidget {
  const _Labelled(this.title, {required this.child, this.value});
  final String title;
  final String? value;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
                child: Text(title,
                    style: theme.bodyLarge?.copyWith(fontSize: 16))),
            if (value != null) Text(value!, style: theme.bodySmall),
          ]),
          const SizedBox(height: 8),
          child,
        ]));
  }
}

Future<void> _accountForm(BuildContext context, String mode) =>
    showNotedSheet<void>(context,
        title: switch (mode) {
          'profile' => 'Edit profile',
          'delete' => 'Delete your account?',
          'recovery' => 'Set new password',
          _ => 'Change password',
        },
        locked: mode == 'recovery',
        builder: (_) => PopScope(
            canPop: mode != 'recovery', child: _AccountForm(mode: mode)));

Future<void> showEditProfile(BuildContext context) =>
    _accountForm(context, 'profile');

/// Closes only through its own buttons, so a stray tap cannot end recovery.
Future<void> showPasswordRecoverySheet(BuildContext context) =>
    _accountForm(context, 'recovery');

class _AccountForm extends StatefulWidget {
  const _AccountForm({required this.mode});
  final String mode;
  @override
  State<_AccountForm> createState() => _AccountFormState();
}

class _AccountFormState extends State<_AccountForm> {
  final _form = GlobalKey<FormState>();
  final _a = TextEditingController(),
      _b = TextEditingController(),
      _c = TextEditingController();
  bool _busy = false;
  String? _error;
  String? _avatarUrl;
  @override
  void initState() {
    super.initState();
    if (widget.mode == 'profile') {
      final u = context.read<AuthViewModel>().user;
      _a.text = u?.name ?? '';
      _avatarUrl = u?.avatarUrl;
      _b.text = u?.fieldOfStudy ?? '';
    }
  }

  @override
  void dispose() {
    _a.dispose();
    _b.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final profile = widget.mode == 'profile',
        deleting = widget.mode == 'delete',
        recovery = widget.mode == 'recovery';
    Widget field(String label, TextEditingController controller,
            {bool secret = false, String? Function(String?)? validator}) =>
        Padding(
            padding: const EdgeInsets.only(top: 16),
            child: NotedField(
                controller: controller,
                label: label,
                secret: secret,
                validator: validator));
    return Form(
        key: _form,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (deleting)
                const Text(
                    'This permanently removes your notes, connections and live-note memberships. Export your notes first if you want to keep them.'),
              if (recovery)
                const Text(
                    'If you keep your current password, you’ll need it the next time you sign in.'),
              if (profile)
                Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      NotedAvatar(
                          name: _a.text, photoUrl: _avatarUrl, size: 64),
                      NotedButton('Change photo',
                          kind: NotedButtonKind.secondary,
                          expand: false,
                          onPressed: _busy ? null : _pickAvatar),
                    ]),
              if (!recovery)
                field(
                    profile
                        ? 'Name'
                        : deleting
                            ? 'Type DELETE to confirm'
                            : 'Current password',
                    _a,
                    secret: !profile && !deleting,
                    validator: (v) => deleting
                        ? (v == 'DELETE' ? null : 'Type DELETE to confirm.')
                        : (v?.trim().isNotEmpty == true
                            ? null
                            : profile
                                ? 'Name can’t be empty.'
                                : 'Enter your current password.')),
              field(
                  profile
                      ? 'Role or department'
                      : deleting
                          ? 'Current password'
                          : 'New password',
                  _b,
                  secret: !profile,
                  validator: profile
                      ? null
                      : (v) => v == null || v.length < (deleting ? 1 : 8)
                          ? deleting
                              ? 'Enter your current password.'
                              : 'Use at least 8 characters.'
                          : null),
              if (!profile && !deleting) ...[
                ValueListenableBuilder(
                    valueListenable: _b,
                    builder: (context, value, child) {
                      final text = value.text;
                      final strength = (text.length >= 8 ? 1 : 0) +
                          (RegExp('[A-Z]').hasMatch(text) &&
                                  RegExp('[a-z]').hasMatch(text)
                              ? 1
                              : 0) +
                          (RegExp(r'\d|[^\w]').hasMatch(text) ? 1 : 0);
                      return Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                LinearProgressIndicator(
                                    value: strength / 3, minHeight: 4),
                                const SizedBox(height: 4),
                                Text(
                                    text.isEmpty
                                        ? '8+ characters, mixed case and a number or symbol'
                                        : [
                                            'Weak',
                                            'Weak',
                                            'Okay',
                                            'Strong'
                                          ][strength],
                                    style:
                                        Theme.of(context).textTheme.bodySmall)
                              ]));
                    }),
                field('Confirm new password', _c,
                    secret: true,
                    validator: (v) =>
                        v != _b.text ? 'Passwords don’t match.' : null)
              ],
              if (_error != null)
                Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: NotedStatus.error(_error!)),
              const SizedBox(height: 20),
              NotedButton(
                  profile
                      ? 'Save'
                      : deleting
                          ? 'Delete account'
                          : recovery
                              ? 'Set new password'
                              : 'Update password',
                  kind: deleting
                      ? NotedButtonKind.danger
                      : NotedButtonKind.primary,
                  busy: _busy,
                  onPressed: _save),
              if (recovery) ...[
                const SizedBox(height: 8),
                NotedButton('Keep current password',
                    kind: NotedButtonKind.quiet,
                    onPressed: _busy ? null : _keepPassword)
              ],
            ]));
  }

  void _keepPassword() {
    context.read<AuthViewModel>().dismissPasswordRecovery();
    Navigator.pop(context);
  }

  Future<void> _pickAvatar() async {
    try {
      final picked = await ImagePicker().pickImage(
          source: ImageSource.gallery,
          maxWidth: 512,
          maxHeight: 512,
          imageQuality: 85);
      if (picked == null) return;
      if (!mounted) return;
      setState(() {
        _busy = true;
        _error = null;
      });
      final url = await context
          .read<AuthViewModel>()
          .uploadAvatar(await picked.readAsBytes());
      if (mounted) {
        setState(() {
          _avatarUrl = url;
          _busy = false;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Couldn’t upload the photo. Try again.';
        });
      }
    }
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final auth = context.read<AuthViewModel>();
    final ok = widget.mode == 'profile'
        ? await auth.updateProfile(
            name: _a.text, fieldOfStudy: _b.text, avatarUrl: _avatarUrl)
        : widget.mode == 'delete'
            ? await auth.deleteAccount(_b.text)
            : widget.mode == 'recovery'
                ? await auth.completePasswordRecovery(_b.text)
                : await auth.changePassword(
                    currentPassword: _a.text, newPassword: _b.text);
    if (!mounted) return;
    if (ok) {
      final messenger = Navigator.of(context).context;
      if (widget.mode == 'delete') {
        Navigator.popUntil(context, (route) => route.isFirst);
      } else {
        Navigator.pop(context);
      }
      if (!messenger.mounted) return;
      notedToast(
          messenger,
          switch (widget.mode) {
            'profile' => 'Profile updated',
            'delete' => 'Account deleted',
            _ => 'Password changed',
          });
    } else {
      setState(() {
        _busy = false;
        _error = auth.errorMessage;
      });
    }
  }
}
