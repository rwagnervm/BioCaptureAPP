import 'package:flutter/material.dart';

import '../services/verification.dart';
import '../theme.dart';

/// Ícone, cor e textos de um [VerificationOutcome], reaproveitados no card e no diálogo.
class _OutcomeBody extends StatelessWidget {
  const _OutcomeBody({required this.outcome});

  final VerificationOutcome outcome;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final line in outcome.lines)
          Padding(padding: const EdgeInsets.only(bottom: 2), child: Text('• $line')),
        if (outcome.rawResponse != null)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text('Resposta completa do ${outcome.source.label}'),
            children: [
              SelectableText(
                outcome.rawResponse!,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
              ),
            ],
          ),
      ],
    );
  }
}

Color _outcomeColor(VerificationOutcome outcome) => outcome.success ? Colors.green : Colors.orange;

IconData _outcomeIcon(VerificationOutcome outcome) =>
    outcome.success ? Icons.check_circle : Icons.info_outline;

/// Card com o resultado da verificação, para telas com lista (câmera de digitais, USB).
class VerificationResultCard extends StatelessWidget {
  const VerificationResultCard({super.key, required this.outcome});

  final VerificationOutcome outcome;

  @override
  Widget build(BuildContext context) {
    final color = _outcomeColor(outcome);
    return Card(
      margin: const EdgeInsets.only(top: 16),
      color: outcome.success ? Colors.green.shade50 : Colors.orange.shade50,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(_outcomeIcon(outcome), color: color),
                const SizedBox(width: 8),
                Expanded(child: Text(outcome.title, style: Theme.of(context).textTheme.titleMedium)),
              ],
            ),
            const SizedBox(height: 8),
            _OutcomeBody(outcome: outcome),
          ],
        ),
      ),
    );
  }
}

/// Diálogo com o resultado da verificação (captura facial).
Future<void> showVerificationResultDialog(BuildContext context, VerificationOutcome outcome) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      icon: Icon(_outcomeIcon(outcome), color: _outcomeColor(outcome), size: 40),
      title: Text(
        outcome.title,
        style: TextStyle(color: outcome.success ? brandColor : Colors.orange.shade800),
      ),
      content: SingleChildScrollView(child: _OutcomeBody(outcome: outcome)),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
    ),
  );
}
