import 'dart:convert';

import 'package:biocapture/screens/fingerprint_capture_screen.dart';
import 'package:biocapture/services/data_source.dart';
import 'package:biocapture/services/registration.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _channel = MethodChannel('com.example.biocapture/airsnap');

/// Simula a captura nativa do Tech5: quatro dedos da mão direita (NIST 2..5) com o score de
/// vivacidade dado. NFIQ2 padrão: posição × 20, e o mínimo (NIST 5) sem NFIQ2.
void mockAirSnap(double liveness, {int? Function(int pos)? nfiq2}) {
  final quality = nfiq2 ?? (pos) => pos == 5 ? null : pos * 20;
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
    call,
  ) async {
    switch (call.method) {
      case 'sdkVersion':
        return '6.10.0';
      case 'capture':
        expect(call.arguments, {'mode': 'RIGHT_SLAP'});
        return {
          'fingers': [
            // O mínimo (NIST 5) vem sem NFIQ2, como quando o SDK não consegue calcular.
            for (var pos = 2; pos <= 5; pos++)
              {'pos': pos, 'wsq': base64Encode([0xff, 0xa0, pos]), 'nfiq2': quality(pos)},
          ],
          'liveness': [
            {'pos': 13, 'score': liveness},
          ],
        };
    }
    return null;
  });
}

Future<void> captureFourFingers(WidgetTester tester) async {
  await tester.tap(find.text('4 dedos'));
  await tester.pump();
  await tester.tap(find.text('Capturar'));
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
  });

  testWidgets('vivacidade baixa bloqueia o envio', (tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    mockAirSnap(0.31);
    await tester.pumpWidget(
      const MaterialApp(home: FingerprintCaptureScreen(source: DataSource.biocapture, livenessMinimum: 0.9)),
    );
    await captureFourFingers(tester);

    expect(find.textContaining('Vivacidade insuficiente (31.0%'), findsOneWidget);
    expect(find.text('Buscar no BioCapture'), findsNothing);
    expect(find.text('Indicador direito'), findsOneWidget);

    // NFIQ2 de cada dedo no lugar do tamanho do WSQ.
    expect(find.textContaining('NFIQ2 40 / 100'), findsOneWidget);
    expect(find.textContaining('NFIQ2 80 / 100'), findsOneWidget);
    expect(find.textContaining('NFIQ2 não calculado'), findsOneWidget);
    expect(find.textContaining('KB'), findsNothing);
  });

  testWidgets('captura aprovada busca no BioCapture e mostra a pessoa identificada', (tester) async {
    // Tela alta o bastante para a ListView construir os 4 dedos, o botão e o resultado.
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    mockAirSnap(0.998);
    final client = MockClient((request) async {
      final wsq = base64Decode(jsonDecode(request.body)['base64'] as String);
      // Os dedos 2, 3 e 4 (NIST) batem com a Ana; o mínimo (5) não bate com ninguém.
      final matches = wsq.last == 5
          ? []
          : [
              {'identifier': 'p-1', 'name': 'Ana', 'position': wsq.last - 1, 'score': 150.0},
            ];
      return http.Response(jsonEncode({'matches': matches}), 200);
    });

    await http.runWithClient(() async {
      await tester.pumpWidget(
        const MaterialApp(home: FingerprintCaptureScreen(source: DataSource.biocapture, livenessMinimum: 0.9)),
      );
      await captureFourFingers(tester);
      expect(find.textContaining('Vivacidade aprovada: 99.8%'), findsOneWidget);

      await tester.tap(find.text('Buscar no BioCapture'));
      await tester.pumpAndSettle();
    }, () => client);

    expect(find.text('Pessoa identificada'), findsOneWidget);
    expect(find.textContaining('Confirmado em 3 de 4 dedos'), findsOneWidget);
    expect(find.textContaining('Nenhum match'), findsOneWidget);
  });

  testWidgets('cadastro ignora dedo de qualidade baixa e confirma duplicidade antes de gravar', (tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Indicador (NIST 2) com NFIQ2 20: fica fora do cadastro.
    mockAirSnap(0.998, nfiq2: (pos) => pos == 2 ? 20 : 70);
    Map<String, dynamic>? registered;
    final client = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      if (request.url.path == '/register') {
        registered = body;
        return http.Response(jsonEncode({'identifier': '87333953300', 'positions': [2, 3, 4], 'created': true}), 201);
      }
      // O médio (NIST 3) já pertence a outra pessoa.
      final wsq = base64Decode(body['base64'] as String);
      final matches = wsq.last == 3
          ? [
              {'identifier': '11122233344', 'name': 'Bia', 'position': 2, 'score': 120.0},
            ]
          : [];
      return http.Response(jsonEncode({'matches': matches}), 200);
    });

    await http.runWithClient(() async {
      await tester.pumpWidget(
        const MaterialApp(
          home: FingerprintCaptureScreen(
            source: DataSource.biocapture,
            registration: Registration(cpf: '87333953300', name: 'Ana'),
            livenessMinimum: 0.9,
          ),
        ),
      );
      expect(find.textContaining('Cadastro • Ana (873.339.533-00)'), findsOneWidget);
      await captureFourFingers(tester);

      expect(find.textContaining('Qualidade baixa: não será cadastrada'), findsOneWidget);
      expect(find.text('Buscar no BioCapture'), findsNothing);

      await tester.tap(find.text('Cadastrar 3 dedos'));
      await tester.pumpAndSettle();
      expect(find.text('Digital já cadastrada'), findsOneWidget);
      expect(find.textContaining('Médio direito: Bia (11122233344)'), findsOneWidget);
      expect(registered, isNull, reason: 'nada é gravado antes da confirmação');

      await tester.tap(find.text('Cadastrar mesmo assim'));
      await tester.pumpAndSettle();
    }, () => client);

    expect(registered!['identifier'], '87333953300');
    expect([for (final f in registered!['fingerprints']) f['position']], [2, 3, 4]);
    expect(find.text('Pessoa cadastrada'), findsOneWidget);
    expect(find.textContaining('Cadastrada'), findsNWidgets(3));
  });

  testWidgets('cancelar o aviso de duplicidade não grava nada', (tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    mockAirSnap(0.998, nfiq2: (_) => 70);
    var registerCalls = 0;
    final client = MockClient((request) async {
      if (request.url.path == '/register') {
        registerCalls++;
        return http.Response('{}', 201);
      }
      return http.Response(
        jsonEncode({
          'matches': [
            {'identifier': '11122233344', 'name': 'Bia', 'position': 1, 'score': 99.0},
          ],
        }),
        200,
      );
    });

    await http.runWithClient(() async {
      await tester.pumpWidget(
        const MaterialApp(
          home: FingerprintCaptureScreen(
            source: DataSource.biocapture,
            registration: Registration(cpf: '87333953300'),
            livenessMinimum: 0.9,
          ),
        ),
      );
      await captureFourFingers(tester);
      await tester.tap(find.text('Cadastrar 4 dedos'));
      await tester.pumpAndSettle();
      expect(find.textContaining('4 digitais correspondem'), findsOneWidget);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
    }, () => client);

    expect(registerCalls, 0);
    expect(find.text('Pessoa cadastrada'), findsNothing);
  });
}
