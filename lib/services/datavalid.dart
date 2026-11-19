import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api_error.dart';
import 'data_source.dart';

/// Datavalid v5 (ambiente de demonstração do SERPRO), portado do projeto airsnap_datavalid.
/// O token abaixo é o token público de demonstração publicado pelo SERPRO.
const datavalidUrl =
    'https://gateway.apiserpro.serpro.gov.br/datavalid-demonstracao/v5/pessoa-fisica/validacao';
const datavalidToken = '06aef429-a981-3ec5-a1f8-71d38d86481e';

const _privacidade = {
  'rfb': {'id_template': '6a0b47bcc4af527c3b13681d'},
  'senatran': {
    'token':
        'eyJhbGciOiJSUzI1NiIsInR5cCI6IkpXVCJ9.eyJ0ZW1wbGF0ZUlkIjoiMDEyMDI2LTAwMDAxIiwiaXNDb25zZW50aW1lbnRvIjpmYWxzZSwiaWRDb25zZW50aW1lbnRvIjpudWxsLCJjbnBqVXN1YXJpbyI6IjMzNjgzMTExMDAwMTA3IiwiY25wakFudWVudGUiOiIzNzExNTM0MjAwNDE1NCIsImNucGpHY2MiOiIzMzY4MzExMTAwMDEwNyIsImRhdGFDcmlhY2FvIjoiMjAyNi0wMS0wMVQwMDowMDowMCIsImRhdGFFeHBpcmFjYW8iOiIyMDUwLTEyLTMxVDIzOjU5OjU5In0.demo',
    'cnpj_anuente': '37115342004154',
  },
};

/// Enum "posicao" do Datavalid, indexado pela posição usada no BioCapture (0..9),
/// que é a posição NIST - 1 (NIST 1 = polegar direito ... 10 = mínimo esquerdo).
const datavalidPosicoes = [
  'POLEGAR_DIREITO',
  'INDICADOR_DIREITO',
  'MEDIO_DIREITO',
  'ANELAR_DIREITO',
  'MINIMO_DIREITO',
  'POLEGAR_ESQUERDO',
  'INDICADOR_ESQUERDO',
  'MEDIO_ESQUERDO',
  'ANELAR_ESQUERDO',
  'MINIMO_ESQUERDO',
];

/// Nomes legíveis, na mesma ordem de [datavalidPosicoes].
const nomesDedos = [
  'Polegar direito',
  'Indicador direito',
  'Médio direito',
  'Anelar direito',
  'Mínimo direito',
  'Polegar esquerdo',
  'Indicador esquerdo',
  'Médio esquerdo',
  'Anelar esquerdo',
  'Mínimo esquerdo',
];

String posicaoFromIndex(int index) {
  if (index < 0 || index >= datavalidPosicoes.length) {
    throw ArgumentError('Posição de dedo inválida: $index');
  }
  return datavalidPosicoes[index];
}

/// Uma impressão digital pronta para o Datavalid.
class DatavalidDigital {
  const DatavalidDigital({
    required this.index,
    required this.formato,
    required this.base64,
  });

  /// Posição 0..9 (ver [datavalidPosicoes]).
  final int index;

  /// `WSQ`, `PNG`, `JPG` ou `ISO`.
  final String formato;
  final String base64;
}

Map<String, dynamic> buildDigitalRequest(
  String cpf,
  List<DatavalidDigital> digitais,
) => {
  'privacidade': _privacidade,
  'cpf': cpfDigits(cpf),
  'validacao': {
    'biometria_digital': [
      for (final d in digitais)
        {
          'essencial': false,
          'posicao': posicaoFromIndex(d.index),
          'formato': d.formato,
          'base64': d.base64,
        },
    ],
  },
};

/// [formato]: `JPG`, `PNG` ou `PDF`.
Map<String, dynamic> buildFacialRequest(
  String cpf,
  String base64, {
  String formato = 'JPG',
}) => {
  'privacidade': _privacidade,
  'cpf': cpfDigits(cpf),
  'validacao': {
    'biometria_facial': {'formato': formato, 'base64': base64},
  },
};

class DatavalidResponse {
  DatavalidResponse(this.statusCode, this.body);

  final int statusCode;
  final String body;

  Map<String, dynamic>? get _json {
    try {
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  String get prettyBody {
    try {
      return const JsonEncoder.withIndent('  ').convert(jsonDecode(body));
    } catch (_) {
      return body;
    }
  }

  Map<String, dynamic>? get facial {
    final value = _json?['biometria_facial'];
    return value is Map<String, dynamic> ? value : null;
  }

  List<Map<String, dynamic>> get digitais {
    final value = _json?['biometria_digital'];
    return value is List ? value.whereType<Map<String, dynamic>>().toList() : const [];
  }

  /// Verdadeiro quando o Datavalid indicou probabilidade "Alta" ou "Altíssima".
  static bool isHighProbability(Map<String, dynamic>? result) {
    final probabilidade = result?['probabilidade']?.toString().toLowerCase() ?? '';
    return probabilidade.startsWith('alta') || probabilidade.startsWith('altíssima');
  }

  bool get facialAprovada => statusCode == 200 && isHighProbability(facial);

  bool get digitaisAprovadas =>
      statusCode == 200 && digitais.isNotEmpty && digitais.every(isHighProbability);

  /// Resumo legível de um resultado (facial ou de um dedo).
  static String describe(Map<String, dynamic> result) {
    final parts = <String>[];
    if (result['disponivel'] != null) {
      parts.add(result['disponivel'] == true ? 'disponível' : 'indisponível');
    }
    if (result['probabilidade'] != null) parts.add('${result['probabilidade']}');
    final similaridade = result['similaridade'];
    if (similaridade is num) {
      parts.add('similaridade ${(similaridade * 100).toStringAsFixed(1)}%');
    }
    if (result['codigo_retorno'] != null) parts.add('código ${result['codigo_retorno']}');
    if (result['observacao'] != null && result['observacao'] != result['codigo_retorno']) {
      parts.add('${result['observacao']}');
    }
    return parts.isEmpty ? 'sem dados' : parts.join(' • ');
  }

  /// Linhas de resumo para exibir ao usuário.
  List<String> summaryLines() {
    final lines = <String>[];
    final face = facial;
    if (face != null) lines.add('Facial: ${describe(face)}');
    for (final d in digitais) {
      final posicao = d['posicao']?.toString();
      final index = posicao == null ? -1 : datavalidPosicoes.indexOf(posicao);
      final nome = index >= 0 ? nomesDedos[index] : (posicao ?? 'Dedo');
      lines.add('$nome: ${describe(d)}');
    }
    return lines.isEmpty ? ['Resposta sem resultado biométrico'] : lines;
  }
}

/// Lança [ApiException] em falha de rede, timeout ou status HTTP de erro.
Future<DatavalidResponse> _post(Map<String, dynamic> request, http.Client? client) async {
  final c = client ?? http.Client();
  try {
    final resp = await guardedRequest(
      'Datavalid',
      () => c.post(
        Uri.parse(datavalidUrl),
        headers: {
          'accept': 'application/json',
          'Authorization': 'Bearer $datavalidToken',
          'Content-Type': 'application/json',
        },
        body: jsonEncode(request),
      ),
    );
    return DatavalidResponse(resp.statusCode, utf8.decode(resp.bodyBytes));
  } finally {
    if (client == null) c.close();
  }
}

Future<DatavalidResponse> validarDigitais(
  String cpf,
  List<DatavalidDigital> digitais, {
  http.Client? client,
}) => _post(buildDigitalRequest(cpf, digitais), client);

Future<DatavalidResponse> validarFacial(
  String cpf,
  String base64, {
  String formato = 'JPG',
  http.Client? client,
}) => _post(buildFacialRequest(cpf, base64, formato: formato), client);
