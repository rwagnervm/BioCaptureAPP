import 'package:flutter/material.dart';

import '../services/registration.dart';

/// Pergunta se o cadastro deve seguir mesmo com digitais que já pertencem a outra pessoa.
/// Retorna `true` para "Cadastrar mesmo assim".
Future<bool> confirmFingerprintDuplicates(BuildContext context, List<FingerprintDuplicate> duplicates) async {
  final proceed = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      icon: Icon(Icons.warning_amber_rounded, color: Colors.orange.shade800, size: 40),
      title: const Text('Digital já cadastrada'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              duplicates.length == 1
                  ? 'Esta digital corresponde a outra pessoa já cadastrada:'
                  : '${duplicates.length} digitais correspondem a outras pessoas já cadastradas:',
            ),
            const SizedBox(height: 8),
            for (final d in duplicates)
              Padding(padding: const EdgeInsets.only(bottom: 4), child: Text('• ${d.description}')),
            const SizedBox(height: 8),
            const Text('Cadastrar mesmo assim?'),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Cadastrar mesmo assim')),
      ],
    ),
  );
  return proceed ?? false;
}
