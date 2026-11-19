import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config.dart';
import 'api_error.dart';

const _service = 'BioCapture';

class FingerprintMatch {
  const FingerprintMatch({
    required this.identifier,
    required this.name,
    required this.position,
    required this.score,
  });

  factory FingerprintMatch.fromJson(Map<String, dynamic> json) => FingerprintMatch(
    identifier: json['identifier']?.toString() ?? '',
    name: json['name']?.toString(),
    position: (json['position'] as num?)?.toInt() ?? -1,
    score: (json['score'] as num?)?.toDouble() ?? 0,
  );

  final String identifier;
  final String? name;

  /// Posição (0..9) do dedo cadastrado que bateu.
  final int position;
  final double score;

  String get label => (name == null || name!.isEmpty) ? identifier : name!;
}

class FaceSearchResult {
  const FaceSearchResult({required this.matched, this.score, this.identifier, this.name});

  factory FaceSearchResult.fromJson(Map<String, dynamic> json) => FaceSearchResult(
    matched: json['matched'] == true,
    score: (json['score'] as num?)?.toDouble(),
    identifier: json['identifier']?.toString(),
    name: json['name']?.toString(),
  );

  final bool matched;

  /// Similaridade do rosto mais próximo (presente mesmo abaixo do limiar).
  final double? score;
  final String? identifier;
  final String? name;

  String? get label => (name == null || name!.isEmpty) ? identifier : name;
}

Uri _uri(String path, [Map<String, String>? query]) =>
    Uri.parse('${AppConfig.biocaptureBaseUrl}$path').replace(queryParameters: query);

/// Cabeçalhos das chamadas à API; `X-API-Key` só vai quando há chave configurada.
Map<String, String> biocaptureHeaders({String? apiKey}) {
  final key = apiKey ?? AppConfig.biocaptureApiKey;
  return {
    'accept': 'application/json',
    'Content-Type': 'application/json',
    if (key.isNotEmpty) 'X-API-Key': key,
  };
}

Future<Map<String, dynamic>> _postJson(
  Uri uri,
  Map<String, dynamic> body,
  http.Client? client,
  String? apiKey,
) async {
  final c = client ?? http.Client();
  try {
    final response = await guardedRequest(
      _service,
      () => c.post(uri, headers: biocaptureHeaders(apiKey: apiKey), body: jsonEncode(body)),
    );
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic>) {
      throw HttpStatusException(_service, response.statusCode, 'Resposta inesperada');
    }
    return decoded;
  } finally {
    if (client == null) c.close();
  }
}

/// Busca 1:N de uma digital (PNG ou WSQ em base64). Retorna os matches acima do limiar,
/// do maior para o menor score.
Future<List<FingerprintMatch>> searchFingerprint(
  String base64, {
  int? limit,
  http.Client? client,
  String? apiKey,
}) async {
  final json = await _postJson(
    _uri('/searchFingerprint', limit == null ? null : {'limit': '$limit'}),
    {'base64': base64},
    client,
    apiKey,
  );
  final matches = json['matches'];
  return matches is List
      ? matches.whereType<Map<String, dynamic>>().map(FingerprintMatch.fromJson).toList()
      : const [];
}

/// Busca 1:N de um rosto (JPEG ou PNG em base64).
Future<FaceSearchResult> searchFace(String base64, {http.Client? client, String? apiKey}) async =>
    FaceSearchResult.fromJson(await _postJson(_uri('/searchFace'), {'base64': base64}, client, apiKey));

/// Resposta do `/register`.
class RegisterResponse {
  const RegisterResponse({required this.identifier, required this.positions, this.faceId, required this.created});

  factory RegisterResponse.fromJson(Map<String, dynamic> json) => RegisterResponse(
    identifier: json['identifier']?.toString() ?? '',
    positions: [
      for (final p in (json['positions'] as List? ?? const [])) (p as num).toInt(),
    ],
    faceId: (json['faceId'] as num?)?.toInt(),
    created: json['created'] == true,
  );

  final String identifier;

  /// Posições (0..9) das digitais gravadas nesta chamada.
  final List<int> positions;

  /// Id da face gravada, quando a chamada levou uma face.
  final int? faceId;

  /// `true` quando a pessoa foi criada (HTTP 201); `false` quando o cadastro já existia (HTTP 200).
  final bool created;
}

/// Cadastra (ou atualiza) uma pessoa. A API faz upsert pelo [identifier]: digitais da mesma
/// posição são substituídas e a face é acrescentada. Face semelhante à de outro
/// identificador é recusada com HTTP 409.
Future<RegisterResponse> registerPerson({
  required String identifier,
  String? name,
  Map<int, String> fingerprints = const {},
  String? faceBase64,
  http.Client? client,
  String? apiKey,
}) async {
  final trimmedName = name?.trim();
  final json = await _postJson(
    _uri('/register'),
    {
      'identifier': identifier,
      if (trimmedName != null && trimmedName.isNotEmpty) 'name': trimmedName,
      if (fingerprints.isNotEmpty)
        'fingerprints': [
          for (final entry in fingerprints.entries) {'position': entry.key, 'base64': entry.value},
        ],
      if (faceBase64 != null) 'face': {'base64': faceBase64},
    },
    client,
    apiKey,
  );
  return RegisterResponse.fromJson(json);
}
