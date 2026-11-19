/// Configuração do app, definida em tempo de build com `--dart-define`.
///
/// Exemplo:
/// ```
/// flutter build apk --release \
///   --dart-define=BIOCAPTURE_BASE_URL=https://biocapture.exemplo.com \
///   --dart-define=BIOCAPTURE_API_KEY=<chave> \
///   --dart-define=AIRSNAP_LIVENESS_MIN=0.9
/// ```
/// Ou, sem expor a chave no histórico do shell: `--dart-define-from-file=dart_defines.local.json`.
class AppConfig {
  const AppConfig._();

  /// URL base da API BioCapture (sem barra no final).
  static const biocaptureBaseUrl = String.fromEnvironment(
    'BIOCAPTURE_BASE_URL',
    defaultValue: 'https://biocapture.rwagnervm.com',
  );

  /// Chave enviada no header `X-API-Key` à API BioCapture. Vazia = nenhum header (API sem autenticação).
  ///
  /// Atenção: uma chave embutida no APK pode ser extraída por quem tiver o arquivo. Ela barra acesso
  /// anônimo à API, mas não substitui login por operador.
  static const biocaptureApiKey = String.fromEnvironment('BIOCAPTURE_API_KEY');

  /// Score mínimo de vivacidade (0..1) do Tech5 AirSnap para aceitar uma captura.
  /// `0` desliga a exigência. Em capturas reais o SDK devolve ~0,97 a 0,99999.
  static double get airSnapLivenessMin =>
      double.tryParse(const String.fromEnvironment('AIRSNAP_LIVENESS_MIN', defaultValue: '0.9')) ??
      0.9;

  /// Tempo máximo de cada chamada HTTP.
  static const requestTimeout = Duration(seconds: 60);

  /// Resultados pedidos por dedo na busca 1:N do BioCapture.
  static const fingerprintSearchLimit = 5;
}
