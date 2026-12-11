import 'package:flutter/material.dart';

Future<({String email, T role})?> showOrganizationInviteDialog<T extends Enum>(
  BuildContext context, {
  required List<T> roles,
  required T initialRole,
  required String Function(T) roleLabel,
}) {
  final form = GlobalKey<FormState>();
  var selected = initialRole;
  var email = '';

  return showDialog<({String email, T role})>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: const Text('Invite member'),
        scrollable: true,
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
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
              DropdownButtonFormField<T>(
                decoration: const InputDecoration(labelText: 'Role'),
                initialValue: selected,
                items: [
                  for (final role in roles)
                    DropdownMenuItem(value: role, child: Text(roleLabel(role))),
                ],
                onChanged: (role) {
                  if (role != null) setState(() => selected = role);
                },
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
              if (form.currentState!.validate()) {
                Navigator.pop(context, (email: email, role: selected));
              }
            },
            child: const Text('Send invitation'),
          ),
        ],
      ),
    ),
  );
}
