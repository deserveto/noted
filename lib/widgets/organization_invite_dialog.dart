import 'package:flutter/material.dart';

import 'reference_icon.dart';

Future<({String email, T role})?> showOrganizationInviteDialog<T extends Enum>(
  BuildContext context, {
  required List<T> roles,
  required T initialRole,
  required String Function(T) roleLabel,
  String Function(T)? roleDescription,
}) {
  final form = GlobalKey<FormState>();
  var selected = roles.contains(initialRole) ? initialRole : roles.first;
  var email = '';

  return showDialog<({String email, T role})>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final note = roleDescription?.call(selected);
        return AlertDialog(
          title: const Text('Invite member'),
          scrollable: true,
          content: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextFormField(
                  autofocus: true,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(labelText: 'Email address'),
                  onChanged: (value) => email = value.trim(),
                  validator: (value) =>
                      RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)
                          ? null
                          : 'Enter a valid email address.',
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<T>(
                  icon: const ReferenceIcon('chevronDown', size: 16),
                  decoration: const InputDecoration(labelText: 'Role'),
                  initialValue: selected,
                  items: [
                    for (final role in roles)
                      DropdownMenuItem(
                        value: role,
                        child: Text(roleLabel(role)),
                      ),
                  ],
                  onChanged: (role) {
                    if (role != null) setState(() => selected = role);
                  },
                ),
                if (note != null && note.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    note,
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(fontSize: 12),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                if (form.currentState!.validate()) {
                  Navigator.pop(context, (email: email, role: selected));
                }
              },
              child: const Text('Send invitation'),
            ),
          ],
        );
      },
    ),
  );
}
