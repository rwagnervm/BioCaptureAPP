import 'dart:convert';

import 'package:biocapture/services/api_error.dart';
import 'package:biocapture/services/registration.dart';
import 'package:biocapture/services/verification.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response jsonResponse(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _ana = Registration(cpf: '87333953300', name: '  Ana Souza ');

FingerprintSample sample(int index, String base64) => FingerprintSample(index: index, formato: 'WSQ', base64: base64);

void main() {
  group('registerFingerprints', () {
    test('envia CPF, nome aparado e as digitais por posição; 201 = pessoa cadastrada', () async {
      late http.Request sent;
      final client = MockClient((request) async {
        sent = request;
        return jsonResponse({'identifier': '87333953300', 'positions': [1, 2], 'faceId': null, 'created': true}, 201);
      });

      final outcome = await registerFingerprints(
        registration: _ana,
        samples: [sample(1, 'd1'), sample(2, 'd2')],
        client: client,
      );

      expect(sent.url.path, '/register');
      expect(jsonDecode(sent.body), {
        'identifier': '87333953300',
        'name': 'Ana Souza',
        'fingerprints': [
          {'position': 1, 'base64': 'd1'},
          {'position': 2, 'base64': 'd2'},
        ],
      });
      expect(outcome.success, isTrue);
      expect(outcome.title, 'Pessoa cadastrada');
      expect(outcome.lines, ['Ana Souza (873.339.533-00)', '2 digitais gravadas']);
      expect(outcome.perSample, {0: 'Cadastrada', 1: 'Cadastrada'});
    });

    test('200 = cadastro atualizado; sem nome não envia o campo', () async {
      late Map<String, dynamic> body;
      final client = MockClient((request) async {
        body = jsonDecode(request.body);
        return jsonResponse({'identifier': '87333953300', 'positions': [0], 'created': false});
      });
      final outcome = await registerFingerprints(
        registration: const Registration(cpf: '87333953300', name: ' '),
        samples: [sample(0, 'd0')],
        client: client,
      );
      expect(body.containsKey('name'), isFalse);
      expect(outcome.title, 'Cadastro atualizado');
      expect(outcome.lines, ['873.339.533-00', '1 digital gravada: Polegar direito']);
    });

    test('exige a posição de cada dedo', () {
      expect(
        () => registerFingerprints(
          registration: _ana,
          samples: [const FingerprintSample(index: null, formato: 'PNG', base64: 'x')],
        ),
        throwsArgumentError,
      );
    });
  });

  group('registerFace', () {
    test('envia a face com a chave de API', () async {
      late http.Request sent;
      final client = MockClient((request) async {
        sent = request;
        return jsonResponse({'identifier': '87333953300', 'positions': [], 'faceId': 7, 'created': false});
      });
      final outcome = await registerFace(registration: _ana, base64Jpeg: 'jpg', client: client);
      expect(jsonDecode(sent.body)['face'], {'base64': 'jpg'});
      expect(outcome.title, 'Cadastro atualizado');
      expect(outcome.lines.last, 'Face gravada');
    });

    test('409 da API vira mensagem de conflito com o detalhe', () async {
      final client = MockClient(
        (_) async => jsonResponse({
          'status': 409,
          'detail': 'Face já cadastrada para outro identificador: 11122233344',
        }, 409),
      );
      await expectLater(
        registerFace(registration: _ana, base64Jpeg: 'jpg', client: client),
        throwsA(isA<HttpStatusException>().having(
          (e) => e.userMessage,
          'userMessage',
          'BioCapture: Conflito com um cadastro existente (HTTP 409)\n'
              'Face já cadastrada para outro identificador: 11122233344',
        )),
      );
    });
  });

  group('findFingerprintDuplicates', () {
    test('aponta só dedos que batem com outro CPF, pelo melhor match de outra pessoa', () async {
      final client = MockClient((request) async {
        final base64 = jsonDecode(request.body)['base64'];
        return jsonResponse({
          'matches': switch (base64) {
            // O próprio CPF (recadastro) vem antes, mas não conta.
            'd1' => [
              {'identifier': '87333953300', 'name': 'Ana', 'position': 1, 'score': 300.0},
              {'identifier': '11122233344', 'name': 'Bia', 'position': 6, 'score': 80.0},
            ],
            'd2' => [
              {'identifier': '87333953300', 'name': 'Ana', 'position': 2, 'score': 250.0},
            ],
            _ => [],
          },
        });
      });

      final duplicates = await findFingerprintDuplicates(
        cpf: '87333953300',
        samples: [sample(1, 'd1'), sample(2, 'd2'), sample(3, 'd3')],
        client: client,
      );

      expect(duplicates, hasLength(1));
      expect(duplicates.single.fingerIndex, 1);
      expect(duplicates.single.match.identifier, '11122233344');
      expect(duplicates.single.description, 'Indicador direito: Bia (11122233344), Indicador esquerdo, score 80.0');
    });
  });

  test('qualidade: bloqueia só NFIQ2 baixo; sem NFIQ2 passa', () {
    expect(passesRegistrationQuality(34), isFalse);
    expect(passesRegistrationQuality(35), isTrue);
    expect(passesRegistrationQuality(90), isTrue);
    expect(passesRegistrationQuality(null), isTrue);
  });
}
