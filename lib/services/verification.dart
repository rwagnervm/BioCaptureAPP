import 'package:http/http.dart' as http;

import '../config.dart';
import 'biocapture_api.dart';
import 'data_source.dart';
import 'datavalid.dart';

/// Uma digital capturada, pronta para verificação.
class FingerprintSample {
  const FingerprintSample({required this.index, required this.formato, required this.base64});

  /// Posição do dedo (0..9, ver [nomesDedos]); `null` quando o leitor não a informa.
  final int? index;

  /// `WSQ` ou `PNG`.
  final String formato;
  final String base64;
}

/// Resultado de uma verificação, independente da fonte, pronto para exibir.
class VerificationOutcome {
  const VerificationOutcome({
    required this.source,
    required this.success,
    required this.title,
    required this.lines,
    this.perSample = const {},
    this.rawResponse,
  });

  final DataSource source;

  /// BioCapture: pessoa identificada. Datavalid: identidade confirmada com probabilidade alta.
  final bool success;
  final String title;
  final List<String> lines;

  /// Resultado de cada amostra, pelo índice na lista enviada.
  final Map<int, String> perSample;

  /// Resposta completa do serviço, quando útil para conferência (Datavalid).
  final String? rawResponse;
}

// ---------------------------------------------------------------------------
// Fusão de resultados de vários dedos (BioCapture)
// ---------------------------------------------------------------------------

class FusedCandidate {
  FusedCandidate(this.identifier, this.label);

  final String identifier;
  final String label;

  /// Amostras (índices na lista enviada) em que este candidato apareceu.
  final Set<int> samples = {};
  double bestScore = 0;
  double totalScore = 0;
}

class FusionResult {
  const FusionResult({required this.candidates, required this.sampleCount, required this.required});

  /// Candidatos ordenados: mais dedos primeiro, depois maior soma de scores.
  final List<FusedCandidate> candidates;
  final int sampleCount;

  /// Quantos dedos precisam concordar para identificar (maioria).
  final int required;

  FusedCandidate? get best => candidates.isEmpty ? null : candidates.first;

  /// Identificado quando o melhor candidato atinge a maioria e não empata em número de dedos.
  bool get identified {
    final top = best;
    if (top == null || top.samples.length < required) return false;
    return candidates.length < 2 || candidates[1].samples.length < top.samples.length;
  }
}

/// Agrupa os matches de cada amostra por pessoa. Um dedo conta uma única vez por pessoa
/// (mesmo que bata com mais de um dedo cadastrado dela).
FusionResult fuseFingerprintMatches(List<List<FingerprintMatch>> perSample) {
  final byIdentifier = <String, FusedCandidate>{};
  for (var i = 0; i < perSample.length; i++) {
    final bestPerPerson = <String, FingerprintMatch>{};
    for (final match in perSample[i]) {
      final current = bestPerPerson[match.identifier];
      if (current == null || match.score > current.score) bestPerPerson[match.identifier] = match;
    }
    for (final match in bestPerPerson.values) {
      final candidate = byIdentifier.putIfAbsent(
        match.identifier,
        () => FusedCandidate(match.identifier, match.label),
      );
      candidate.samples.add(i);
      candidate.totalScore += match.score;
      if (match.score > candidate.bestScore) candidate.bestScore = match.score;
    }
  }
  final candidates = byIdentifier.values.toList()
    ..sort((a, b) {
      final bySamples = b.samples.length.compareTo(a.samples.length);
      return bySamples != 0 ? bySamples : b.totalScore.compareTo(a.totalScore);
    });
  final n = perSample.length;
  return FusionResult(candidates: candidates, sampleCount: n, required: n <= 1 ? 1 : n ~/ 2 + 1);
}

String _fingerName(int? index) =>
    index == null ? 'Digital' : (nomesDedos.elementAtOrNull(index) ?? 'Posição $index');

// ---------------------------------------------------------------------------
// Digitais
// ---------------------------------------------------------------------------

/// Verifica as digitais na fonte escolhida. Lança [ApiException] em falha de comunicação.
Future<VerificationOutcome> verifyFingerprints({
  required DataSource source,
  String? cpf,
  required List<FingerprintSample> samples,
  http.Client? client,
}) async {
  if (samples.isEmpty) throw ArgumentError('Nenhuma digital para verificar');
  return switch (source) {
    DataSource.biocapture => _searchFingerprints(samples, client),
    DataSource.datavalid => _validateFingerprints(cpf!, samples, client),
  };
}

Future<VerificationOutcome> _searchFingerprints(List<FingerprintSample> samples, http.Client? client) async {
  // Todas as buscas em paralelo: cada uma leva ~1,5 s no servidor.
  final perSample = await Future.wait([
    for (final s in samples)
      searchFingerprint(s.base64, limit: AppConfig.fingerprintSearchLimit, client: client),
  ]);
  final fusion = fuseFingerprintMatches(perSample);

  final perSampleText = <int, String>{};
  for (var i = 0; i < samples.length; i++) {
    final matches = perSample[i];
    if (matches.isEmpty) {
      perSampleText[i] = 'Nenhum match';
    } else {
      final m = matches.first;
      perSampleText[i] =
          'Match: ${m.label} (${_fingerName(m.position)}) • score ${m.score.toStringAsFixed(1)}';
    }
  }

  final best = fusion.best;
  final n = samples.length;
  final String title;
  final List<String> lines;
  if (best == null) {
    title = 'Nenhum match encontrado';
    lines = [n == 1 ? 'A digital não corresponde a ninguém cadastrado.' : 'Nenhum dos $n dedos corresponde a alguém cadastrado.'];
  } else if (fusion.identified) {
    title = 'Pessoa identificada';
    lines = [
      '${best.label} (${best.identifier})',
      if (n > 1) 'Confirmado em ${best.samples.length} de $n dedos',
      'Melhor score: ${best.bestScore.toStringAsFixed(1)}',
    ];
  } else {
    title = 'Resultado inconclusivo';
    lines = [
      'Melhor candidato: ${best.label} em ${best.samples.length} de $n dedos '
          '(são necessários ${fusion.required}).',
      if (fusion.candidates.length > 1 && fusion.candidates[1].samples.length == best.samples.length)
        'Empate com ${fusion.candidates[1].label}.',
    ];
  }
  return VerificationOutcome(
    source: DataSource.biocapture,
    success: fusion.identified,
    title: title,
    lines: lines,
    perSample: perSampleText,
  );
}

Future<VerificationOutcome> _validateFingerprints(
  String cpf,
  List<FingerprintSample> samples,
  http.Client? client,
) async {
  if (samples.any((s) => s.index == null)) {
    throw ArgumentError('O Datavalid exige a posição de cada dedo');
  }
  final response = await validarDigitais(cpf, [
    for (final s in samples) DatavalidDigital(index: s.index!, formato: s.formato, base64: s.base64),
  ], client: client);

  final perSampleText = <int, String>{};
  for (var i = 0; i < samples.length; i++) {
    final posicao = datavalidPosicoes[samples[i].index!];
    final result = response.digitais.where((d) => d['posicao'] == posicao).firstOrNull;
    perSampleText[i] = result == null ? 'Sem resultado do Datavalid' : DatavalidResponse.describe(result);
  }
  final success = response.digitaisAprovadas;
  return VerificationOutcome(
    source: DataSource.datavalid,
    success: success,
    title: success ? 'Digitais confirmadas' : 'Resultado do Datavalid',
    lines: response.summaryLines(),
    perSample: perSampleText,
    rawResponse: response.prettyBody,
  );
}

// ---------------------------------------------------------------------------
// Face
// ---------------------------------------------------------------------------

/// Verifica uma selfie (JPEG em base64) na fonte escolhida. Lança [ApiException] em falha.
Future<VerificationOutcome> verifyFace({
  required DataSource source,
  String? cpf,
  required String base64Jpeg,
  http.Client? client,
}) async {
  if (source == DataSource.datavalid) {
    final response = await validarFacial(cpf!, base64Jpeg, formato: 'JPG', client: client);
    final success = response.facialAprovada;
    return VerificationOutcome(
      source: source,
      success: success,
      title: success ? 'Identidade confirmada' : 'Resultado do Datavalid',
      lines: response.summaryLines(),
      rawResponse: response.prettyBody,
    );
  }

  final result = await searchFace(base64Jpeg, client: client);
  final similarity = result.score == null ? null : '${(result.score! * 100).toStringAsFixed(1)}%';
  if (result.matched) {
    return VerificationOutcome(
      source: source,
      success: true,
      title: 'Pessoa identificada',
      lines: [
        '${result.label ?? 'Sem nome'}${result.identifier == null ? '' : ' (${result.identifier})'}',
        if (similarity != null) 'Similaridade: $similarity',
      ],
    );
  }
  return VerificationOutcome(
    source: source,
    success: false,
    title: 'Nenhum match encontrado',
    lines: [
      similarity == null
          ? 'Não há rostos cadastrados para comparar.'
          : 'O rosto mais parecido ficou abaixo do limiar (similaridade $similarity).',
    ],
  );
}
