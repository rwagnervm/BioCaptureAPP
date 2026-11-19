import 'package:flutter/services.dart';

/// Ponte para a captura touchless de digitais do Tech5 T5AirSnap (Android).
/// Implementação nativa em android/.../AirSnapCapture.kt.
class AirSnap {
  static const _channel = MethodChannel('com.example.biocapture/airsnap');

  static Future<String?> sdkVersion() => _channel.invokeMethod<String>('sdkVersion');

  /// Abre a tela nativa de captura. Lança [PlatformException] em falha,
  /// cancelamento (`CANCELLED`) ou tempo esgotado (`TIMEOUT`).
  static Future<AirSnapResult> capture(AirSnapMode mode) async {
    final res = await _channel.invokeMapMethod<String, dynamic>('capture', {'mode': mode.code});
    return AirSnapResult.fromMap(res ?? const {});
  }
}

/// Resultado de uma captura: dedos segmentados e score de vivacidade de cada tomada.
class AirSnapResult {
  const AirSnapResult({required this.fingers, required this.livenessScores});

  factory AirSnapResult.fromMap(Map<String, dynamic> map) => AirSnapResult(
    fingers: (map['fingers'] as List? ?? [])
        .cast<Map>()
        .map(CapturedFinger.fromMap)
        .where((f) => f.wsqBase64.isNotEmpty)
        .toList(),
    livenessScores: (map['liveness'] as List? ?? [])
        .cast<Map>()
        .map((m) => (m['score'] as num?)?.toDouble() ?? 0)
        .toList(),
  );

  final List<CapturedFinger> fingers;

  /// Um score (0..1) por tomada (polegar ou slap de 4 dedos).
  final List<double> livenessScores;

  /// Menor score de vivacidade, ou `null` se o SDK não informou nenhum.
  double? get minLiveness =>
      livenessScores.isEmpty ? null : livenessScores.reduce((a, b) => a < b ? a : b);

  /// Aprovado quando todo score atinge [minimum]. Sem score, só passa se a exigência
  /// estiver desligada (`minimum <= 0`): ausência de vivacidade não é tratada como prova de vida.
  bool livenessPasses(double minimum) {
    if (minimum <= 0) return true;
    final lowest = minLiveness;
    return lowest != null && lowest >= minimum;
  }
}

enum Mao { direita, esquerda }

enum QuantidadeDedos { polegar, quatro }

enum AirSnapMode {
  rightThumb('RIGHT_THUMB'),
  leftThumb('LEFT_THUMB'),
  rightSlap('RIGHT_SLAP'),
  leftSlap('LEFT_SLAP');

  const AirSnapMode(this.code);

  final String code;

  static AirSnapMode of(QuantidadeDedos quantidade, Mao mao) => switch ((quantidade, mao)) {
    (QuantidadeDedos.polegar, Mao.direita) => rightThumb,
    (QuantidadeDedos.polegar, Mao.esquerda) => leftThumb,
    (QuantidadeDedos.quatro, Mao.direita) => rightSlap,
    (QuantidadeDedos.quatro, Mao.esquerda) => leftSlap,
  };
}

class CapturedFinger {
  CapturedFinger({required this.nistPos, required this.wsqBase64, this.pngBase64, this.nfiq2});

  factory CapturedFinger.fromMap(Map<dynamic, dynamic> m) => CapturedFinger(
    nistPos: m['pos'] as int,
    wsqBase64: (m['wsq'] as String?) ?? '',
    pngBase64: m['png'] as String?,
    nfiq2: (m['nfiq2'] as num?)?.toInt(),
  );

  /// Qualidade NFIQ2 do NIST (0..100, maior = melhor); `null` se o SDK não calculou.
  final int? nfiq2;

  /// Posição NIST (1 = polegar direito ... 10 = mínimo esquerdo).
  final int nistPos;
  final String wsqBase64;
  final String? pngBase64;

  /// Posição no padrão do BioCapture/Datavalid (0..9).
  int get index => nistPos - 1;
}

/// Faixa de qualidade NFIQ2 usada só para colorir a interface (não é uma classe oficial do NIST).
enum Nfiq2Band { high, medium, low, unknown }

Nfiq2Band nfiq2Band(int? nfiq2) => switch (nfiq2) {
  null => Nfiq2Band.unknown,
  >= 60 => Nfiq2Band.high,
  >= 35 => Nfiq2Band.medium,
  _ => Nfiq2Band.low,
};

String describeNfiq2(int? nfiq2) => nfiq2 == null ? 'NFIQ2 não calculado' : 'NFIQ2 $nfiq2 / 100';
