import 'package:http/http.dart' as http;

import '../config.dart';
import 'airsnap.dart';
import 'biocapture_api.dart';
import 'data_source.dart';
import 'datavalid.dart' show nomesDedos;
import 'verification.dart';

/// Dados da pessoa informados na tela inicial para o cadastro no BioCapture.
class Registration {
  const Registration({required this.cpf, this.name});

  /// CPF só com dígitos; vai para a API como `identifier`.
  final String cpf;
  final String? name;

  String? get trimmedName {
    final n = name?.trim();
    return (n == null || n.isEmpty) ? null : n;
  }

  /// "Nome (000.000.000-00)" ou só o CPF formatado.
  String get label => trimmedName == null ? formatCpf(cpf) : '$trimmedName (${formatCpf(cpf)})';
}

/// NFIQ2 mínimo para uma digital entrar no cadastro (abaixo disso é a faixa vermelha).
/// Digital sem NFIQ2 calculado não é bloqueada.
bool passesRegistrationQuality(int? nfiq2) => nfiq2Band(nfiq2) != Nfiq2Band.low;

String fingerName(int index) => nomesDedos.elementAtOrNull(index) ?? 'Posição $index';

/// Um dedo capturado que já está cadastrado para outra pessoa.
class FingerprintDuplicate {
  const FingerprintDuplicate({required this.fingerIndex, required this.match});

  /// Posição (0..9) do dedo capturado.
  final int fingerIndex;

  /// Melhor match de outra pessoa para este dedo.
  final FingerprintMatch match;

  String get description =>
      '${fingerName(fingerIndex)}: ${match.label} (${match.identifier}), '
      '${fingerName(match.position)}, score ${match.score.toStringAsFixed(1)}';
}

/// Busca cada digital (em paralelo) e devolve as que batem com um identificador diferente
/// de [cpf]. Match com o próprio CPF é recadastro e não conta.
Future<List<FingerprintDuplicate>> findFingerprintDuplicates({
  required String cpf,
  required List<FingerprintSample> samples,
  http.Client? client,
}) async {
  final perSample = await Future.wait([
    for (final s in samples) searchFingerprint(s.base64, limit: AppConfig.fingerprintSearchLimit, client: client),
  ]);
  final duplicates = <FingerprintDuplicate>[];
  for (var i = 0; i < samples.length; i++) {
    // A API devolve os matches do maior para o menor score.
    final other = perSample[i].where((m) => m.identifier != cpf).firstOrNull;
    if (other != null) duplicates.add(FingerprintDuplicate(fingerIndex: samples[i].index!, match: other));
  }
  return duplicates;
}

String _title(RegisterResponse response) => response.created ? 'Pessoa cadastrada' : 'Cadastro atualizado';

/// Cadastra as digitais (todas com posição) da pessoa. Lança [ApiException] em falha.
Future<VerificationOutcome> registerFingerprints({
  required Registration registration,
  required List<FingerprintSample> samples,
  http.Client? client,
}) async {
  if (samples.isEmpty) throw ArgumentError('Nenhuma digital para cadastrar');
  if (samples.any((s) => s.index == null)) throw ArgumentError('O cadastro exige a posição de cada dedo');
  final response = await registerPerson(
    identifier: registration.cpf,
    name: registration.trimmedName,
    fingerprints: {for (final s in samples) s.index!: s.base64},
    client: client,
  );
  final saved = response.positions.toSet();
  final n = response.positions.length;
  return VerificationOutcome(
    source: DataSource.biocapture,
    success: true,
    title: _title(response),
    lines: [
      registration.label,
      n == 1 ? '1 digital gravada: ${fingerName(response.positions.single)}' : '$n digitais gravadas',
    ],
    perSample: {
      for (final (i, s) in samples.indexed) i: saved.contains(s.index) ? 'Cadastrada' : 'Não gravada pela API',
    },
  );
}

/// Cadastra a face (JPEG em base64) da pessoa. Lança [ApiException] em falha
/// (HTTP 409 quando a face já pertence a outro identificador).
Future<VerificationOutcome> registerFace({
  required Registration registration,
  required String base64Jpeg,
  http.Client? client,
}) async {
  final response = await registerPerson(
    identifier: registration.cpf,
    name: registration.trimmedName,
    faceBase64: base64Jpeg,
    client: client,
  );
  return VerificationOutcome(
    source: DataSource.biocapture,
    success: true,
    title: _title(response),
    lines: [registration.label, 'Face gravada'],
  );
}
