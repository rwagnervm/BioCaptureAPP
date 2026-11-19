import 'dart:convert';

import 'package:biocapture/services/airsnap.dart';
import 'package:biocapture/services/api_error.dart';
import 'package:biocapture/services/data_source.dart';
import 'package:biocapture/services/datavalid.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('CPF', () {
    test('aceita CPF válido com ou sem máscara', () {
      expect(isValidCpf('87333953300'), isTrue);
      expect(isValidCpf('873.339.533-00'), isTrue);
    });

    test('rejeita dígito verificador errado, tamanho errado e repetidos', () {
      expect(isValidCpf('87333953301'), isFalse);
      expect(isValidCpf('8733395330'), isFalse);
      expect(isValidCpf('11111111111'), isFalse);
    });
  });

  group('payloads', () {
    test('biometria_digital usa posição Datavalid, formato e base64', () {
      final req = buildDigitalRequest('873.339.533-00', const [
        DatavalidDigital(index: 0, formato: 'WSQ', base64: 'AAA'),
        DatavalidDigital(index: 6, formato: 'PNG', base64: 'BBB'),
      ]);
      expect(req['cpf'], '87333953300');
      expect(req['privacidade'], isNotNull);
      expect(req['validacao']['biometria_digital'], [
        {'essencial': false, 'posicao': 'POLEGAR_DIREITO', 'formato': 'WSQ', 'base64': 'AAA'},
        {'essencial': false, 'posicao': 'INDICADOR_ESQUERDO', 'formato': 'PNG', 'base64': 'BBB'},
      ]);
    });

    test('biometria_facial é um objeto com formato e base64', () {
      final req = buildFacialRequest('87333953300', 'CCC');
      expect(req['validacao'], {
        'biometria_facial': {'formato': 'JPG', 'base64': 'CCC'},
      });
    });

    test('posição fora de 0..9 é rejeitada', () {
      expect(() => posicaoFromIndex(10), throwsArgumentError);
    });
  });

  group('resposta', () {
    test('resume resultado facial e digital', () {
      final response = DatavalidResponse(200, jsonEncode({
        'biometria_facial': {
          'disponivel': true,
          'probabilidade': 'Altíssima probabilidade',
          'similaridade': 0.9612,
        },
        'biometria_digital': [
          {'posicao': 'POLEGAR_DIREITO', 'codigo_retorno': 'DV035', 'observacao': 'DV035'},
        ],
      }));
      expect(response.facialAprovada, isTrue);
      expect(response.digitaisAprovadas, isFalse);
      expect(response.summaryLines(), [
        'Facial: disponível • Altíssima probabilidade • similaridade 96.1%',
        'Polegar direito: código DV035',
      ]);
    });

    test('baixa probabilidade não aprova', () {
      final baixa = DatavalidResponse(200, jsonEncode({
        'biometria_facial': {'disponivel': true, 'probabilidade': 'Baixa probabilidade'},
      }));
      expect(baixa.facialAprovada, isFalse);
    });

    test('erro HTTP vira HttpStatusException com o texto do Datavalid', () async {
      final client = MockClient(
        (_) async => http.Response.bytes(utf8.encode('validacao.biometria_face : não disponivel'), 400),
      );
      await expectLater(
        validarFacial('87333953300', 'CCC', client: client),
        throwsA(isA<HttpStatusException>()
            .having((e) => e.statusCode, 'statusCode', 400)
            .having((e) => e.userMessage, 'userMessage', contains('biometria_face : não disponivel'))),
      );
    });

    test('corpo de erro fora de UTF-8 não esconde o erro HTTP', () async {
      // http.Response(String) codifica em Latin-1: 'ã' vira um byte inválido em UTF-8.
      final client = MockClient((_) async => http.Response('não disponivel', 400));
      await expectLater(
        validarFacial('87333953300', 'CCC', client: client),
        throwsA(isA<HttpStatusException>().having((e) => e.statusCode, 'statusCode', 400)),
      );
    });

    test('validarFacial envia token e corpo esperados', () async {
      late http.Request sent;
      final client = MockClient((request) async {
        sent = request;
        return http.Response('{"biometria_facial":{"codigo_retorno":"DV042"}}', 200);
      });
      final response = await validarFacial('87333953300', 'CCC', client: client);
      expect(sent.url.toString(), datavalidUrl);
      expect(sent.headers['Authorization'], 'Bearer $datavalidToken');
      expect(jsonDecode(sent.body)['validacao']['biometria_facial']['base64'], 'CCC');
      expect(response.summaryLines(), ['Facial: código DV042']);
    });
  });

  group('AirSnap', () {
    test('modo combina quantidade e mão', () {
      expect(AirSnapMode.of(QuantidadeDedos.polegar, Mao.esquerda).code, 'LEFT_THUMB');
      expect(AirSnapMode.of(QuantidadeDedos.quatro, Mao.direita).code, 'RIGHT_SLAP');
    });

    test('vivacidade: aprova acima do mínimo, recusa abaixo e na ausência', () {
      AirSnapResult result(List<double> scores) => AirSnapResult.fromMap({
        'fingers': [
          {'pos': 1, 'wsq': 'AAA'},
        ],
        'liveness': [for (final s in scores) {'pos': 1, 'score': s}],
      });
      expect(result([0.99]).livenessPasses(0.9), isTrue);
      expect(result([0.99, 0.31]).livenessPasses(0.9), isFalse);
      expect(result([0.99, 0.31]).minLiveness, 0.31);
      expect(result([]).livenessPasses(0.9), isFalse, reason: 'sem score não é prova de vida');
      expect(result([]).livenessPasses(0), isTrue, reason: 'exigência desligada');
    });

    test('NFIQ2 vem do canal, com faixa para colorir a interface', () {
      expect(CapturedFinger.fromMap({'pos': 1, 'wsq': 'AAA', 'nfiq2': 73}).nfiq2, 73);
      expect(CapturedFinger.fromMap({'pos': 1, 'wsq': 'AAA'}).nfiq2, isNull);
      expect(describeNfiq2(73), 'NFIQ2 73 / 100');
      expect(describeNfiq2(null), 'NFIQ2 não calculado');
      expect(nfiq2Band(60), Nfiq2Band.high);
      expect(nfiq2Band(35), Nfiq2Band.medium);
      expect(nfiq2Band(0), Nfiq2Band.low);
      expect(nfiq2Band(null), Nfiq2Band.unknown);
    });

    test('posição NIST vira índice 0..9', () {
      final finger = CapturedFinger.fromMap({'pos': 7, 'wsq': 'AAA'});
      expect(finger.index, 6);
      expect(nomesDedos[finger.index], 'Indicador esquerdo');
    });
  });
}
