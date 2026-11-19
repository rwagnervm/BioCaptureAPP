import 'dart:async';
import 'dart:convert';

import 'package:biocapture/services/api_error.dart';
import 'package:biocapture/services/biocapture_api.dart';
import 'package:biocapture/services/data_source.dart';
import 'package:biocapture/services/verification.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

FingerprintMatch m(String id, double score, {int position = 0}) =>
    FingerprintMatch(identifier: id, name: id.toUpperCase(), position: position, score: score);

http.Response jsonResponse(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

FingerprintSample sample(int? index, String base64) =>
    FingerprintSample(index: index, formato: 'WSQ', base64: base64);

void main() {
  group('fusão de dedos', () {
    test('identifica quem bate na maioria dos dedos (3 de 4)', () {
      final fusion = fuseFingerprintMatches([
        [m('ana', 120), m('bia', 60)],
        [m('ana', 90)],
        [m('ana', 70), m('bia', 200)],
        [],
      ]);
      expect(fusion.required, 3);
      expect(fusion.best!.identifier, 'ana');
      expect(fusion.best!.samples, {0, 1, 2});
      expect(fusion.identified, isTrue);
    });

    test('um dedo batendo com dois dedos da mesma pessoa conta uma vez', () {
      final fusion = fuseFingerprintMatches([
        [m('ana', 100, position: 0), m('ana', 80, position: 1)],
      ]);
      expect(fusion.best!.samples, {0});
      expect(fusion.best!.totalScore, 100);
      expect(fusion.identified, isTrue);
    });

    test('empate ou abaixo da maioria é inconclusivo', () {
      final empate = fuseFingerprintMatches([
        [m('ana', 100)],
        [m('bia', 100)],
      ]);
      expect(empate.identified, isFalse);

      final minoria = fuseFingerprintMatches([
        [m('ana', 100)],
        [],
        [],
        [],
      ]);
      expect(minoria.identified, isFalse);
    });

    test('sem matches não há candidato', () {
      final fusion = fuseFingerprintMatches([[], []]);
      expect(fusion.best, isNull);
      expect(fusion.identified, isFalse);
    });
  });

  group('verifyFingerprints no BioCapture', () {
    test('faz as buscas em paralelo e resume por pessoa', () async {
      var inFlight = 0;
      var maxInFlight = 0;
      final release = Completer<void>();
      final client = MockClient((request) async {
        inFlight++;
        maxInFlight = inFlight > maxInFlight ? inFlight : maxInFlight;
        if (inFlight == 4) release.complete();
        await release.future;
        inFlight--;
        final base64 = jsonDecode(request.body)['base64'];
        expect(request.url.path, '/searchFingerprint');
        expect(request.url.queryParameters['limit'], '5');
        return jsonResponse({
          'matches': base64 == 'd4'
              ? []
              : [
                  {'identifier': 'ana', 'name': 'Ana', 'position': 1, 'score': 99.5},
                ],
        });
      });

      final outcome = await verifyFingerprints(
        source: DataSource.biocapture,
        samples: [sample(1, 'd1'), sample(2, 'd2'), sample(3, 'd3'), sample(4, 'd4')],
        client: client,
      );

      expect(maxInFlight, 4, reason: 'as 4 buscas devem estar em andamento ao mesmo tempo');
      expect(outcome.success, isTrue);
      expect(outcome.title, 'Pessoa identificada');
      expect(outcome.lines, contains('Confirmado em 3 de 4 dedos'));
      expect(outcome.perSample[0], contains('Ana (Indicador direito)'));
      expect(outcome.perSample[3], 'Nenhum match');
    });

    test('erro da API vira mensagem com o detalhe do Problem Details', () async {
      final client = MockClient(
        (_) async => jsonResponse({'status': 413, 'detail': 'Imagem excede os limites configurados'}, 413),
      );
      await expectLater(
        verifyFingerprints(source: DataSource.biocapture, samples: [sample(0, 'x')], client: client),
        throwsA(isA<HttpStatusException>().having(
          (e) => e.userMessage,
          'userMessage',
          'BioCapture: Imagem grande demais (HTTP 413)\nImagem excede os limites configurados',
        )),
      );
    });

    test('falha de conexão vira NetworkException', () async {
      final client = MockClient((_) async => throw http.ClientException('Connection refused'));
      await expectLater(
        verifyFingerprints(source: DataSource.biocapture, samples: [sample(0, 'x')], client: client),
        throwsA(isA<NetworkException>()),
      );
    });
  });

  group('verifyFingerprints no Datavalid', () {
    test('associa o resultado de cada dedo pela posição', () async {
      late Map<String, dynamic> sent;
      final client = MockClient((request) async {
        sent = jsonDecode(request.body);
        return jsonResponse({
          'biometria_digital': [
            {'posicao': 'POLEGAR_DIREITO', 'disponivel': true, 'probabilidade': 'Alta probabilidade', 'similaridade': 0.91},
          ],
        });
      });
      final outcome = await verifyFingerprints(
        source: DataSource.datavalid,
        cpf: '87333953300',
        samples: [const FingerprintSample(index: 0, formato: 'PNG', base64: 'AAA')],
        client: client,
      );
      expect(sent['validacao']['biometria_digital'][0]['formato'], 'PNG');
      expect(outcome.success, isTrue);
      expect(outcome.perSample[0], contains('similaridade 91.0%'));
      expect(outcome.rawResponse, contains('POLEGAR_DIREITO'));
    });

    test('exige a posição de cada dedo', () {
      expect(
        () => verifyFingerprints(source: DataSource.datavalid, cpf: '87333953300', samples: [sample(null, 'x')]),
        throwsArgumentError,
      );
    });
  });

  group('verifyFace no BioCapture', () {
    test('match mostra pessoa e similaridade', () async {
      final client = MockClient(
        (_) async => jsonResponse({'matched': true, 'score': 0.873, 'identifier': 'p-1', 'name': 'Ana'}),
      );
      final outcome = await verifyFace(source: DataSource.biocapture, base64Jpeg: 'x', client: client);
      expect(outcome.success, isTrue);
      expect(outcome.lines, ['Ana (p-1)', 'Similaridade: 87.3%']);
    });

    test('abaixo do limiar informa a similaridade do mais próximo', () async {
      final client = MockClient((_) async => jsonResponse({'matched': false, 'score': 0.21}));
      final outcome = await verifyFace(source: DataSource.biocapture, base64Jpeg: 'x', client: client);
      expect(outcome.success, isFalse);
      expect(outcome.lines.single, contains('21.0%'));
    });
  });

  group('autenticação por API key', () {
    test('envia X-API-Key em busca de digital e de face quando há chave', () async {
      final seen = <String, String?>{};
      final client = MockClient((request) async {
        seen[request.url.path] = request.headers['X-API-Key'];
        return jsonResponse(request.url.path == '/searchFace' ? {'matched': false} : {'matches': []});
      });
      await searchFingerprint('x', client: client, apiKey: 'chave-de-teste');
      await searchFace('x', client: client, apiKey: 'chave-de-teste');
      expect(seen, {'/searchFingerprint': 'chave-de-teste', '/searchFace': 'chave-de-teste'});
    });

    test('sem chave configurada não envia o header', () {
      expect(biocaptureHeaders(apiKey: '').containsKey('X-API-Key'), isFalse);
      expect(biocaptureHeaders(apiKey: 'k')['X-API-Key'], 'k');
      // Sem --dart-define nos testes, o padrão é vazio.
      expect(biocaptureHeaders().containsKey('X-API-Key'), isFalse);
    });

    test('401 da API vira mensagem sobre a chave, com o detalhe do servidor', () async {
      final client = MockClient(
        (_) async => http.Response.bytes(
          utf8.encode(jsonEncode({'status': 401, 'detail': 'Autenticação obrigatória'})),
          401,
          headers: {'content-type': 'application/problem+json'},
        ),
      );
      await expectLater(
        searchFace('x', client: client),
        throwsA(isA<HttpStatusException>().having(
          (e) => e.userMessage,
          'userMessage',
          allOf(contains('chave de API'), contains('Autenticação obrigatória'), contains('HTTP 401')),
        )),
      );
    });
  });

  test('422 da prova de vida mostra o motivo do servidor', () async {
    final client = MockClient(
      (_) async => http.Response.bytes(
        utf8.encode(jsonEncode({
          'status': 422,
          'detail': 'Prova de vida não aprovada: a imagem parece ser foto de foto ou de tela (score 0.07; mínimo 0.50)',
        })),
        422,
        headers: {'content-type': 'application/problem+json'},
      ),
    );
    await expectLater(
      verifyFace(source: DataSource.biocapture, base64Jpeg: 'x', client: client),
      throwsA(isA<HttpStatusException>().having(
        (e) => e.userMessage,
        'userMessage',
        allOf(contains('Imagem recusada (HTTP 422)'), contains('Prova de vida não aprovada')),
      )),
    );
  });

  test('describeError dá mensagem para qualquer erro', () {
    expect(describeError(const RequestTimeoutException('Datavalid')), contains('demorou demais'));
    expect(describeError(StateError('x')), startsWith('Erro inesperado'));
  });
}
