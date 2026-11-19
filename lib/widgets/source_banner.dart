import 'package:flutter/material.dart';

import '../services/data_source.dart';
import '../services/registration.dart';
import '../theme.dart';

/// Faixa que mostra para onde a captura será enviada: consulta numa fonte ou cadastro no BioCapture.
class SourceBanner extends StatelessWidget {
  const SourceBanner({super.key, this.source = DataSource.biocapture, this.cpf, this.registration, this.detail});

  final DataSource source;
  final String? cpf;

  /// Quando presente, a captura é um cadastro (a [source] é ignorada).
  final Registration? registration;

  /// Informação extra exibida ao final (ex.: dedo selecionado).
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final reg = registration;
    final isDatavalid = reg == null && source == DataSource.datavalid;
    final color = isDatavalid ? datavalidColor : brandColor;
    final IconData icon;
    final List<String> parts;
    if (reg != null) {
      icon = Icons.person_add_alt_1;
      parts = ['Cadastro', reg.label];
    } else {
      icon = isDatavalid ? Icons.verified_user : Icons.storage;
      parts = ['Fonte: ${source.label}', if (isDatavalid && cpf != null) 'CPF ${formatCpf(cpf!)}'];
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              [...parts, ?detail].join(' • '),
              style: TextStyle(fontWeight: FontWeight.w600, color: color),
            ),
          ),
        ],
      ),
    );
  }
}
