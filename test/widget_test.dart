import 'package:biocapture/main.dart';
import 'package:biocapture/screens/home_screen.dart';
import 'package:biocapture/services/data_source.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('MyApp renderiza a tela inicial corretamente', (WidgetTester tester) async {
    await tester.pumpWidget(const MyApp());

    expect(find.byType(MyApp), findsOneWidget);
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('fonte de dados fica acima do tipo de biometria, alinhada à esquerda como ele', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));

    final fonte = tester.getTopLeft(find.text('Fonte de Dados'));
    final tipo = tester.getTopLeft(find.text('Tipo de Biometria'));
    expect(fonte.dy, lessThan(tipo.dy));
    expect(fonte.dx, tipo.dx); // mesmo alinhamento à esquerda

    // Mesmo componente dos demais seletores, sem Switch.
    expect(find.byType(Switch), findsNothing);
    expect(find.byType(SegmentedButton<DataSource>), findsOneWidget);
    expect(find.byType(SegmentedButton<String>), findsOneWidget);
  });

  testWidgets('Datavalid pede CPF válido e, em USB, o dedo', (WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));

    expect(find.text('CPF do titular'), findsNothing);
    await tester.tap(find.text('Datavalid'));
    await tester.pump();
    expect(find.text('CPF do titular'), findsOneWidget);

    // O CPF fica logo abaixo da fonte, antes do tipo de biometria.
    expect(
      tester.getTopLeft(find.text('CPF do titular')).dy,
      lessThan(tester.getTopLeft(find.text('Tipo de Biometria')).dy),
    );

    await tester.enterText(find.byType(TextField), '123');
    await tester.tap(find.text('Prosseguir para Captura'));
    await tester.pump();
    expect(find.text('Informe um CPF válido para validar no Datavalid'), findsOneWidget);

    await tester.tap(find.text('Digitais'));
    await tester.pump();
    await tester.tap(find.text('Leitor USB'));
    await tester.pump();
    expect(find.text('Dedo a capturar'), findsOneWidget);

    // Voltar para BioCapture esconde CPF e dedo.
    await tester.tap(find.text('BioCapture'));
    await tester.pump();
    expect(find.text('CPF do titular'), findsNothing);
    expect(find.text('Dedo a capturar'), findsNothing);
  });

  testWidgets('operação fica no topo; Cadastro esconde a fonte e exige CPF válido', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));

    // Consulta é o padrão, com a fonte de dados visível.
    expect(
      tester.getTopLeft(find.text('Operação')).dy,
      lessThan(tester.getTopLeft(find.text('Fonte de Dados')).dy),
    );
    expect(find.text('Prosseguir para Captura'), findsOneWidget);

    await tester.tap(find.text('Cadastro'));
    await tester.pump();
    expect(find.text('Fonte de Dados'), findsNothing);
    expect(find.byType(SegmentedButton<DataSource>), findsNothing);
    expect(find.text('CPF da pessoa'), findsOneWidget);
    expect(find.text('Nome (opcional)'), findsOneWidget);
    expect(find.text('Novo Cadastro'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'CPF da pessoa'), '111.111.111-11');
    await tester.tap(find.text('Prosseguir para Cadastro'));
    await tester.pump();
    expect(find.text('Informe um CPF válido para o cadastro'), findsOneWidget);

    // No leitor USB o cadastro precisa saber qual dedo foi lido.
    await tester.tap(find.text('Digitais'));
    await tester.pump();
    await tester.tap(find.text('Leitor USB'));
    await tester.pump();
    expect(find.text('Dedo a capturar'), findsOneWidget);

    // Voltar para Consulta (BioCapture) esconde CPF, nome e dedo.
    await tester.tap(find.text('Consulta'));
    await tester.pump();
    expect(find.text('Fonte de Dados'), findsOneWidget);
    expect(find.text('CPF da pessoa'), findsNothing);
    expect(find.text('Nome (opcional)'), findsNothing);
    expect(find.text('Dedo a capturar'), findsNothing);
  });
}
