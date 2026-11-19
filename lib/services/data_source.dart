/// Para onde a biometria capturada é enviada.
enum DataSource {
  /// API própria (busca 1:N em https://biocapture.rwagnervm.com).
  biocapture('BioCapture'),

  /// SERPRO Datavalid v5 (validação 1:1 contra a base oficial, exige CPF).
  datavalid('Datavalid');

  const DataSource(this.label);

  final String label;
}

/// Mantém só os dígitos de um CPF digitado com ou sem máscara.
String cpfDigits(String value) => value.replaceAll(RegExp(r'\D'), '');

/// Valida tamanho e dígitos verificadores de um CPF.
bool isValidCpf(String value) {
  final cpf = cpfDigits(value);
  if (cpf.length != 11 || RegExp(r'^(\d)\1{10}$').hasMatch(cpf)) {
    return false;
  }
  final digits = cpf.split('').map(int.parse).toList();
  int checkDigit(int length) {
    var sum = 0;
    for (var i = 0; i < length; i++) {
      sum += digits[i] * (length + 1 - i);
    }
    final rest = (sum * 10) % 11;
    return rest == 10 ? 0 : rest;
  }

  return checkDigit(9) == digits[9] && checkDigit(10) == digits[10];
}

/// Formata um CPF como 000.000.000-00 (retorna o valor original se não tiver 11 dígitos).
String formatCpf(String value) {
  final d = cpfDigits(value);
  if (d.length != 11) return value;
  return '${d.substring(0, 3)}.${d.substring(3, 6)}.${d.substring(6, 9)}-${d.substring(9)}';
}
