import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config.dart';
import '../services/airsnap.dart';
import '../services/api_error.dart';
import '../services/data_source.dart';
import '../services/datavalid.dart';
import '../services/registration.dart';
import '../services/verification.dart';
import '../theme.dart';
import '../widgets/duplicate_dialog.dart';
import '../widgets/source_banner.dart';
import '../widgets/verification_result.dart';

/// Captura touchless de digitais pela câmera com o Tech5 T5AirSnap,
/// enviando o WSQ para a fonte escolhida ou cadastrando-o no BioCapture.
class FingerprintCaptureScreen extends StatefulWidget {
  const FingerprintCaptureScreen({
    super.key,
    required this.source,
    this.cpf,
    this.registration,
    this.livenessMinimum,
  });

  final DataSource source;

  /// Obrigatório quando [source] é [DataSource.datavalid].
  final String? cpf;

  /// Quando presente, as digitais são cadastradas para esta pessoa em vez de consultadas.
  final Registration? registration;

  /// Score mínimo de vivacidade; padrão [AppConfig.airSnapLivenessMin].
  final double? livenessMinimum;

  @override
  State<FingerprintCaptureScreen> createState() => _FingerprintCaptureScreenState();
}

class _FingerprintCaptureScreenState extends State<FingerprintCaptureScreen> {
  Mao _mao = Mao.direita;
  QuantidadeDedos _quantidade = QuantidadeDedos.polegar;
  bool _busy = false;
  String? _sdkVersion;
  String? _error;
  AirSnapResult? _capture;
  VerificationOutcome? _outcome;

  /// Índices (em [_fingers]) das digitais enviadas no último cadastro, na ordem do envio.
  List<int> _registeredFingers = const [];

  bool get _isRegistering => widget.registration != null;
  bool get _isDatavalid => widget.source == DataSource.datavalid;
  double get _livenessMinimum => widget.livenessMinimum ?? AppConfig.airSnapLivenessMin;
  List<CapturedFinger> get _fingers => _capture?.fingers ?? const [];
  bool get _livenessOk => _capture?.livenessPasses(_livenessMinimum) ?? false;

  @override
  void initState() {
    super.initState();
    AirSnap.sdkVersion().then((v) {
      if (mounted) setState(() => _sdkVersion = v);
    }).catchError((Object _) {
      // Versão é só informativa; sem SDK a captura mostrará o erro.
    });
  }

  Future<void> _capturar() async {
    setState(() {
      _busy = true;
      _error = null;
      _capture = null;
      _outcome = null;
      _registeredFingers = const [];
    });
    try {
      final capture = await AirSnap.capture(AirSnapMode.of(_quantidade, _mao));
      if (!mounted) return;
      setState(() {
        _capture = capture;
        if (capture.fingers.isEmpty) _error = 'Nenhuma digital foi segmentada. Tente novamente.';
      });
    } on PlatformException catch (e) {
      // Cancelar a tela nativa não é erro.
      if (e.code != 'CANCELLED' && mounted) setState(() => _error = describeError(e));
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _enviar() async {
    setState(() {
      _busy = true;
      _error = null;
      _outcome = null;
    });
    try {
      final outcome = await verifyFingerprints(
        source: widget.source,
        cpf: widget.cpf,
        samples: [
          for (final f in _fingers) FingerprintSample(index: f.index, formato: 'WSQ', base64: f.wsqBase64),
        ],
      );
      if (mounted) setState(() => _outcome = outcome);
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Índices (em [_fingers]) das digitais com qualidade para o cadastro.
  List<int> get _eligibleFingers => [
    for (final (i, f) in _fingers.indexed)
      if (passesRegistrationQuality(f.nfiq2)) i,
  ];

  /// Cadastra as digitais com qualidade suficiente, avisando antes se alguma já pertence a outra pessoa.
  Future<void> _cadastrar() async {
    final registration = widget.registration!;
    final eligible = _eligibleFingers;
    final samples = [
      for (final i in eligible) FingerprintSample(index: _fingers[i].index, formato: 'WSQ', base64: _fingers[i].wsqBase64),
    ];
    setState(() {
      _busy = true;
      _error = null;
      _outcome = null;
      _registeredFingers = const [];
    });
    try {
      final duplicates = await findFingerprintDuplicates(cpf: registration.cpf, samples: samples);
      if (duplicates.isNotEmpty) {
        if (!mounted) return;
        setState(() => _busy = false); // sem indicador girando atrás do diálogo
        final proceed = await confirmFingerprintDuplicates(context, duplicates);
        if (!proceed || !mounted) return;
        setState(() => _busy = true);
      }
      final outcome = await registerFingerprints(registration: registration, samples: samples);
      if (mounted) {
        setState(() {
          _outcome = outcome;
          _registeredFingers = eligible;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Texto exibido sob cada dedo: resultado da consulta, do cadastro ou o motivo de não cadastrar.
  (String?, bool) _fingerResult(int i) {
    if (!_isRegistering) return (_outcome?.perSample[i], false);
    if (!passesRegistrationQuality(_fingers[i].nfiq2)) return ('Qualidade baixa: não será cadastrada. Recapture.', true);
    final sent = _registeredFingers.indexOf(i);
    return (sent < 0 ? null : _outcome?.perSample[sent], false);
  }

  Widget _actionButton() {
    if (!_isRegistering) {
      return FilledButton.tonalIcon(
        onPressed: _enviar,
        icon: Icon(_isDatavalid ? Icons.verified_user : Icons.search),
        label: Text(_isDatavalid ? 'Validar no Datavalid' : 'Buscar no BioCapture'),
      );
    }
    final n = _eligibleFingers.length;
    return FilledButton.tonalIcon(
      onPressed: n == 0 ? null : _cadastrar,
      icon: const Icon(Icons.person_add_alt_1),
      label: Text(switch (n) {
        0 => 'Nenhuma digital com qualidade para cadastrar',
        1 => 'Cadastrar 1 dedo',
        _ => 'Cadastrar $n dedos',
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final capture = _capture;
    return Scaffold(
      appBar: AppBar(title: Text(_isRegistering ? 'Cadastro de Digitais' : 'Digitais por Câmera')),
      body: AbsorbPointer(
        absorbing: _busy,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            SourceBanner(source: widget.source, cpf: widget.cpf, registration: widget.registration),
            if (_sdkVersion != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('Tech5 T5AirSnap SDK $_sdkVersion', style: Theme.of(context).textTheme.bodySmall),
              ),
            const SizedBox(height: 16),
            SegmentedButton<QuantidadeDedos>(
              segments: const [
                ButtonSegment(value: QuantidadeDedos.polegar, label: Text('Polegar')),
                ButtonSegment(value: QuantidadeDedos.quatro, label: Text('4 dedos')),
              ],
              selected: {_quantidade},
              onSelectionChanged: (s) => setState(() => _quantidade = s.first),
              style: segmentedButtonStyle(),
            ),
            const SizedBox(height: 8),
            SegmentedButton<Mao>(
              segments: const [
                ButtonSegment(value: Mao.direita, label: Text('Mão direita')),
                ButtonSegment(value: Mao.esquerda, label: Text('Mão esquerda')),
              ],
              selected: {_mao},
              onSelectionChanged: (s) => setState(() => _mao = s.first),
              style: segmentedButtonStyle(),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _capturar,
              style: FilledButton.styleFrom(
                backgroundColor: brandColor,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              icon: const Icon(Icons.fingerprint),
              label: Text(_fingers.isEmpty ? 'Capturar' : 'Capturar novamente'),
            ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator(color: brandColor)),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(_error!, style: const TextStyle(color: Colors.red)),
              ),
            if (capture != null && capture.fingers.isNotEmpty)
              _LivenessBanner(capture: capture, minimum: _livenessMinimum),
            const SizedBox(height: 8),
            for (final (i, f) in _fingers.indexed)
              _FingerTile(finger: f, result: _fingerResult(i).$1, resultIsWarning: _fingerResult(i).$2),
            if (_fingers.isNotEmpty && _livenessOk) ...[
              const SizedBox(height: 8),
              _actionButton(),
            ],
            if (_outcome != null) VerificationResultCard(outcome: _outcome!),
          ],
        ),
      ),
    );
  }
}

/// Mostra a vivacidade informada pelo AirSnap e explica quando a captura foi recusada.
class _LivenessBanner extends StatelessWidget {
  const _LivenessBanner({required this.capture, required this.minimum});

  final AirSnapResult capture;
  final double minimum;

  @override
  Widget build(BuildContext context) {
    final ok = capture.livenessPasses(minimum);
    final lowest = capture.minLiveness;
    final scoreText = lowest == null ? 'não informada pelo SDK' : '${(lowest * 100).toStringAsFixed(1)}%';
    final String message;
    if (minimum <= 0) {
      message = 'Vivacidade: $scoreText (exigência desligada)';
    } else if (ok) {
      message = 'Vivacidade aprovada: $scoreText';
    } else {
      message =
          'Vivacidade insuficiente ($scoreText; mínimo ${(minimum * 100).toStringAsFixed(0)}%). '
          'Capture novamente com o dedo real, bem iluminado.';
    }
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: ok ? Colors.green.shade50 : Colors.red.shade50,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(ok ? Icons.verified : Icons.gpp_bad, color: ok ? Colors.green : Colors.red),
          const SizedBox(width: 8),
          Expanded(child: Text(message)),
        ],
      ),
    );
  }
}

class _FingerTile extends StatelessWidget {
  const _FingerTile({required this.finger, this.result, this.resultIsWarning = false});

  final CapturedFinger finger;
  final String? result;
  final bool resultIsWarning;

  Color _nfiq2Color(int? nfiq2) => switch (nfiq2Band(nfiq2)) {
    Nfiq2Band.high => Colors.green.shade700,
    Nfiq2Band.medium => Colors.orange.shade800,
    Nfiq2Band.low => Colors.red.shade700,
    Nfiq2Band.unknown => Colors.grey.shade600,
  };

  @override
  Widget build(BuildContext context) {
    final png = finger.pngBase64;
    return Card(
      child: ListTile(
        leading: png == null
            ? const Icon(Icons.fingerprint, size: 48)
            : Image.memory(base64Decode(png), width: 56, height: 56, fit: BoxFit.contain),
        title: Text(nomesDedos.elementAtOrNull(finger.index) ?? 'Posição NIST ${finger.nistPos}'),
        subtitle: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: describeNfiq2(finger.nfiq2),
                style: TextStyle(color: _nfiq2Color(finger.nfiq2), fontWeight: FontWeight.w600),
              ),
              if (result != null)
                TextSpan(
                  text: '\n$result',
                  style: resultIsWarning ? TextStyle(color: Colors.red.shade700) : null,
                ),
            ],
          ),
        ),
        isThreeLine: result != null,
      ),
    );
  }
}
