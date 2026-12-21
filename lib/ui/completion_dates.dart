import 'package:flutter/material.dart';

import '../models/calendar_day.dart';
import '../models/game.dart';
import '../state/vault_controller.dart';

Future<void> editCompletionDates(
  BuildContext context,
  VaultController controller,
  VaultGame game,
) async {
  final result = await showDialog<({DateTime? first, DateTime? full})>(
    context: context,
    builder: (_) => _CompletionDialog(game: game),
  );
  if (result == null) return;
  await controller.update(
    game.appId,
    (current) => current.withCompletionDates(result.first, result.full),
  );
}

class _CompletionDialog extends StatefulWidget {
  const _CompletionDialog({required this.game});
  final VaultGame game;
  @override
  State<_CompletionDialog> createState() => _CompletionDialogState();
}

class _CompletionDialogState extends State<_CompletionDialog> {
  late DateTime? first = widget.game.firstCompletionDay;
  late DateTime? full = widget.game.firstFullCompletionDay;

  Future<void> _pick(bool isFull) async {
    final current = isFull ? full : first;
    final today = DateTime.now();
    final initial = current == null
        ? today
        : DateTime(current.year, current.month, current.day);
    final value = await showDatePicker(
      context: context,
      firstDate: DateTime(1900),
      lastDate: today,
      initialDate: initial.isAfter(today) || initial.year < 1900
          ? today
          : initial,
    );
    if (!mounted || value == null) return;
    setState(() {
      if (isFull) {
        full = calendarDay(value);
      } else {
        first = calendarDay(value);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final invalid = first != null && full != null && full!.isBefore(first!);
    Widget field(String name, DateTime? day, bool isFull) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(name),
          Wrap(
            spacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: () => _pick(isFull),
                icon: const Icon(Icons.calendar_today, size: 16),
                label: Text(day == null ? 'Set date' : calendarKey(day)),
              ),
              if (day != null)
                IconButton(
                  tooltip: 'Clear $name',
                  icon: const Icon(Icons.clear),
                  onPressed: () => setState(() {
                    if (isFull) {
                      full = null;
                    } else {
                      first = null;
                    }
                  }),
                ),
              if (day == null) const Text('Unknown'),
            ],
          ),
        ],
      ),
    );
    return AlertDialog(
      title: const Text('Completion dates'),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Enter dates you know. Leave earlier dates unknown when unsure.',
          ),
          field('First completion', first, false),
          field('First 100% completion', full, true),
          if (invalid)
            Text(
              '100% completion must be on or after first completion.',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: invalid
              ? null
              : () => Navigator.pop(context, (first: first, full: full)),
          child: const Text('Save dates'),
        ),
      ],
    );
  }
}
