import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:futronic_fingerprint_scanner/fingerprint_widget.dart';
import 'package:futronic_fingerprint_scanner/futronic_fingerprint_scanner.dart';
import 'package:path_provider/path_provider.dart';

import '../services/api_error.dart';
import '../services/data_source.dart';
import '../services/datavalid.dart';
import '../services/registration.dart';
import '../services/verification.dart';
import '../theme.dart';
import '../widgets/duplicate_dialog.dart';
import '../widgets/source_banner.dart';
import '../widgets/verification_result.dart';

class UsbCaptureScreen extends StatefulWidget {
  const UsbCaptureScreen({
    super.key,
    this.source = DataSource.biocapture,
    this.cpf,
    this.registration,
    this.fingerIndex = 0,
  });

  final DataSource source;

  /// Obrigatório quando [source] é [DataSource.datavalid].
  final String? cpf;

  /// Quando presente, a digital é cadastrada para esta pessoa em vez de consultada.
  final Registration? registration;

  /// Dedo informado ao Datavalid ou ao cadastro (0..9); o leitor USB não identifica qual dedo foi lido.
  final int fingerIndex;

  @override
  State<UsbCaptureScreen> createState() => _UsbCaptureScreenState();
}

class _UsbCaptureScreenState extends State<UsbCaptureScreen> {
  String message = 'Detectando leitor USB...';
  bool invertChecked = true;
  bool nfiqChecked = true;
  bool lfdChecked = false;
  bool isScanning = false;
  Size scannerSize = const Size(9, 13);
  final _futronicFingerprintScannerPlugin = FutronicFingerprintScanner();

  bool _isValidating = false;
  bool _hasValidated = false;
  String _validationStatus = 'Aguardando digital...';
  VerificationOutcome? _outcome;

  // Scanner detection
  static const _scannerChannel = MethodChannel(
    'com.example.biocapture/scanner',
  );
  static const _dpChannel = MethodChannel(
    'com.example.biocapture/digitalpersona',
  );
  String _detectedScanner =
      'detecting'; // detecting | futronic | digital_persona | unknown

  // Digital Persona state
  Uint8List? _dpCapturedImage;
  bool _dpCapturing = false;

  @override
  void initState() {
    super.initState();
    // Listen for status updates from Digital Persona native side
    _dpChannel.setMethodCallHandler(_handleDpMethodCall);
    _detectScannerAndInit();
  }

  @override
  void dispose() {
    if (_detectedScanner == 'futronic') {
      _futronicFingerprintScannerPlugin.methods.stop();
    } else if (_detectedScanner == 'digital_persona') {
      _dpChannel.invokeMethod('stopCapture');
    }
    super.dispose();
  }

  /// Handle status updates from native Digital Persona SDK
  Future<dynamic> _handleDpMethodCall(MethodCall call) async {
    if (call.method == 'dpStatus' && mounted) {
      setState(() {
        message = call.arguments as String;
      });
    }
  }

  /// Detect which USB scanner is connected and initialize it
  Future<void> _detectScannerAndInit() async {
    try {
      final scannerType = await _scannerChannel.invokeMethod<String>(
        'getConnectedScannerType',
      );
      if (mounted) {
        setState(() {
          _detectedScanner = scannerType ?? 'unknown';
        });
      }

      if (_detectedScanner == 'digital_persona') {
        _startDigitalPersonaCapture();
      } else if (_detectedScanner == 'futronic') {
        initFingerprint();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _startCaptureAuto();
        });
      } else {
        // Unknown device — try futronic as fallback
        if (mounted) {
          setState(() {
            _detectedScanner = 'futronic';
            message = 'Nenhum leitor identificado, tentando Futronic...';
          });
        }
        initFingerprint();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _startCaptureAuto();
        });
      }
    } catch (e) {
      debugPrint('Erro ao detectar scanner: $e');
      if (mounted) {
        setState(() {
          _detectedScanner = 'futronic';
          message = 'Erro na detecção, tentando Futronic...';
        });
      }
      initFingerprint();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _startCaptureAuto();
      });
    }
  }

  // ============================================================
  // Digital Persona capture flow
  // ============================================================

  Future<void> _startDigitalPersonaCapture() async {
    if (_dpCapturing) return;
    _dpCapturing = true;

    if (mounted) {
      setState(() {
        message = 'Leitor Digital Persona detectado. Iniciando...';
        _validationStatus = 'Coloque o dedo no leitor USB...';
        _dpCapturedImage = null;
        _hasValidated = false;
        _outcome = null;
      });
    }

    try {
      final result = await _dpChannel.invokeMapMethod<String, dynamic>(
        'startCapture',
      );

      _dpCapturing = false;

      if (result != null && result['success'] == true) {
        final imageBytes = result['imageBytes'];
        Uint8List pngBytes;
        if (imageBytes is Uint8List) {
          pngBytes = imageBytes;
        } else if (imageBytes is List) {
          pngBytes = Uint8List.fromList(imageBytes.cast<int>());
        } else {
          if (mounted) {
            setState(() {
              message = 'Erro: formato de imagem inesperado';
            });
          }
          return;
        }

        final width = result['width'] as int? ?? 0;
        final height = result['height'] as int? ?? 0;

        if (mounted) {
          setState(() {
            _dpCapturedImage = pngBytes;
            message =
                'Digital capturada! (${width}x$height) Enviando para Validação...';
          });
        }

        // Salvar a imagem capturada em disco
        await _saveCapturedPhoto(pngBytes);

        // Enviar para a API de conversão e validação
        await _validateDigitalPersonaCapture(pngBytes);
      } else {
        if (mounted) {
          setState(() {
            message = 'Captura retornou resultado vazio';
          });
        }
      }
    } on PlatformException catch (e) {
      _dpCapturing = false;
      if (mounted) {
        setState(() {
          message = 'Erro DP: ${e.message}';
          _validationStatus = 'Falha na captura: ${e.code}';
        });
      }
    } catch (e) {
      _dpCapturing = false;
      if (mounted) {
        setState(() {
          message = 'Erro: $e';
        });
      }
    }
  }

  Future<void> _validateDigitalPersonaCapture(Uint8List pngBytes) async {
    await _validateCapture(base64Encode(pngBytes), formato: 'PNG');
  }

  /// Envia a captura para a fonte escolhida, ou cadastra-a ([formato]: `PNG` ou `WSQ`).
  Future<void> _validateCapture(String base64Image, {required String formato}) async {
    if (widget.registration != null) {
      await _registerCapture(widget.registration!, base64Image, formato: formato);
      return;
    }
    _isValidating = true;
    if (mounted) {
      setState(() => _validationStatus = 'Enviando para ${widget.source.label}...');
    }
    try {
      final outcome = await verifyFingerprints(
        source: widget.source,
        cpf: widget.cpf,
        samples: [
          FingerprintSample(
            // O leitor não identifica o dedo: só o Datavalid recebe a posição escolhida na home.
            index: widget.source == DataSource.datavalid ? widget.fingerIndex : null,
            formato: formato,
            base64: base64Image,
          ),
        ],
      );
      if (mounted) {
        setState(() {
          _outcome = outcome;
          _validationStatus = 'Verificação concluída no ${widget.source.label}';
        });
      }
    } catch (e) {
      if (mounted) setState(() => _validationStatus = describeError(e));
    } finally {
      _isValidating = false;
      if (mounted) setState(() => _hasValidated = true);
    }
  }

  /// Cadastra a digital no dedo escolhido na home, avisando antes se ela já pertence a outra pessoa.
  Future<void> _registerCapture(Registration registration, String base64Image, {required String formato}) async {
    _isValidating = true;
    final samples = [FingerprintSample(index: widget.fingerIndex, formato: formato, base64: base64Image)];
    if (mounted) setState(() => _validationStatus = 'Verificando duplicidade...');
    try {
      final duplicates = await findFingerprintDuplicates(cpf: registration.cpf, samples: samples);
      if (duplicates.isNotEmpty) {
        if (!mounted) return;
        final proceed = await confirmFingerprintDuplicates(context, duplicates);
        if (!proceed) {
          if (mounted) setState(() => _validationStatus = 'Cadastro cancelado: digital já pertence a outra pessoa');
          return;
        }
      }
      if (mounted) setState(() => _validationStatus = 'Cadastrando no BioCapture...');
      final outcome = await registerFingerprints(registration: registration, samples: samples);
      if (mounted) {
        setState(() {
          _outcome = outcome;
          _validationStatus = outcome.title;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _validationStatus = describeError(e));
    } finally {
      _isValidating = false;
      if (mounted) setState(() => _hasValidated = true);
    }
  }

  /// Save captured photo to disk
  Future<File?> _saveCapturedPhoto(Uint8List imageBytes) async {
    try {
      Directory? baseDir;
      try {
        if (Platform.isAndroid) {
          baseDir = await getExternalStorageDirectory();
        }
      } catch (e) {
        debugPrint('Erro ao obter external storage: $e');
      }
      baseDir ??= await getApplicationDocumentsDirectory();

      final Directory capturesDir = Directory('${baseDir.path}/capturas');
      if (!await capturesDir.exists()) {
        await capturesDir.create(recursive: true);
      }

      final now = DateTime.now();
      final y = now.year.toString().padLeft(4, '0');
      final m = now.month.toString().padLeft(2, '0');
      final d = now.day.toString().padLeft(2, '0');
      final h = now.hour.toString().padLeft(2, '0');
      final min = now.minute.toString().padLeft(2, '0');
      final sec = now.second.toString().padLeft(2, '0');

      final fileName = 'capture_$y$m${d}_$h$min$sec.png';
      final File file = File('${capturesDir.path}/$fileName');
      await file.writeAsBytes(imageBytes);
      debugPrint('Foto capturada salva em: ${file.path}');
      return file;
    } catch (e) {
      debugPrint('Erro ao salvar foto capturada: $e');
      return null;
    }
  }

  // ============================================================
  // Futronic capture flow (existing logic)
  // ============================================================

  Future<void> initFingerprint() async {
    _futronicFingerprintScannerPlugin.onMessage = (msg) {
      if (!mounted) return;
      setState(() {
        message = msg;
      });

      // Verifica se a mensagem contém o cálculo de NFIQ=1
      final match = RegExp(r'NFIQ=(\d+)').firstMatch(msg);
      if (match != null && match.group(1) == '1') {
        if (!_isValidating && !_hasValidated) {
          _onNFIQ1Detected();
        }
      }
    };
  }

  Future<void> _startCaptureAuto() async {
    await _futronicFingerprintScannerPlugin.methods.setCheckInvert(true);
    await _futronicFingerprintScannerPlugin.methods.setCheckNFIQ(true);
    invertChecked = true;
    nfiqChecked = true;

    final started =
        await _futronicFingerprintScannerPlugin.methods.scan() ?? false;
    isScanning = started;

    if (isScanning) {
      await Future.delayed(const Duration(seconds: 1));
      scannerSize =
          await _futronicFingerprintScannerPlugin.methods.getScannerSize() ??
          const Size(9, 13);
      if (scannerSize == Size.zero) {
        scannerSize = const Size(9, 13);
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _onNFIQ1Detected() async {
    _isValidating = true;
    if (mounted) {
      setState(() {
        _validationStatus = 'NFIQ = 1 detectado! Obtendo imagem WSQ...';
      });
    }

    try {
      // 1. Obter os bytes do WSQ
      Uint8List? wsqBytes = await _futronicFingerprintScannerPlugin.methods
          .getWSQBytes();

      if (wsqBytes == null || wsqBytes.isEmpty) {
        final tempDir = await getTemporaryDirectory();
        const fileName = '/auto_nfiq1_fingerprint.wsq';
        await _futronicFingerprintScannerPlugin.methods.saveImage(
          FileFormat.wsq,
          tempDir.path,
          fileName,
        );
        final file = File('${tempDir.path}$fileName');
        if (await file.exists()) {
          wsqBytes = await file.readAsBytes();
        }
      }

      if (wsqBytes == null || wsqBytes.isEmpty) {
        if (mounted) {
          setState(() {
            _validationStatus = 'Erro: Não foi possível obter os dados WSQ.';
            _isValidating = false;
          });
        }
        return;
      }

      final wsqBase64 = base64Encode(wsqBytes);

      // Parar o scan para congelar o frame validado
      await _futronicFingerprintScannerPlugin.methods.stop();
      isScanning = false;

      if (mounted) {
        setState(() {
          _validationStatus =
              'WSQ gerado (${wsqBytes!.length} bytes). Enviando para validação...';
        });
      }

      await _validateCapture(wsqBase64, formato: 'WSQ');
    } catch (e) {
      _isValidating = false;
      if (mounted) {
        setState(() {
          _validationStatus = 'Erro na captura: $e';
        });
      }
    }
  }

  // ============================================================
  // UI
  // ============================================================

  @override
  Widget build(BuildContext context) {
    final isDP = _detectedScanner == 'digital_persona';
    final scannerLabel = isDP ? 'Digital Persona U.are.U' : 'Futronic';

    return Scaffold(
      appBar: AppBar(
        title: Text('Captura USB — $scannerLabel'),
        backgroundColor: brandColor,
        foregroundColor: Colors.white,
      ),
      body: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 8.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Scanner type badge
            Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: isDP ? Colors.purple.shade50 : Colors.teal.shade50,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: isDP ? Colors.purple.shade200 : Colors.teal.shade200,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.usb,
                      size: 16,
                      color: isDP ? Colors.purple : Colors.teal,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      scannerLabel,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: isDP ? Colors.purple : Colors.teal,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            SourceBanner(
              source: widget.source,
              cpf: widget.cpf,
              registration: widget.registration,
              detail: widget.registration != null || widget.source == DataSource.datavalid
                  ? nomesDedos[widget.fingerIndex]
                  : null,
            ),
            const SizedBox(height: 12),

            // Validation status card
            Card(
              color: _hasValidated
                  ? (_outcome?.success == true
                        ? Colors.green.shade50
                        : Colors.orange.shade50)
                  : (_isValidating
                        ? Colors.blue.shade50
                        : Colors.grey.shade100),
              child: Padding(
                padding: const EdgeInsets.all(12.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (_isValidating || (_dpCapturing && isDP))
                          const Padding(
                            padding: EdgeInsets.only(right: 8.0),
                            child: SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        else if (_hasValidated)
                          Icon(
                            _outcome?.success == true
                                ? Icons.check_circle
                                : Icons.warning,
                            color: _outcome?.success == true
                                ? Colors.green
                                : Colors.orange,
                            size: 20,
                          ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            _validationStatus,
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            if (_outcome != null) VerificationResultCard(outcome: _outcome!),
            const SizedBox(height: 8),

            // Status message
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: Colors.grey.shade700,
                fontStyle: FontStyle.italic,
              ),
            ),

            const SizedBox(height: 8),

            // Scanner view area
            Expanded(
              child: Center(
                child: isDP ? _buildDigitalPersonaView() : _buildFutronicView(),
              ),
            ),
            const SizedBox(height: 16),

            // Action buttons
            if (isDP && _hasValidated)
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () {
                        setState(() {
                          _hasValidated = false;
                          _outcome = null;
                          _dpCapturedImage = null;
                          _validationStatus = 'Coloque o dedo no leitor USB...';
                        });
                        _startDigitalPersonaCapture();
                      },
                      icon: const Icon(Icons.refresh),
                      label: const Text('Nova Captura'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.purple.shade400,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () => Navigator.pop(context),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: brandColor,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      child: const Text('Voltar'),
                    ),
                  ),
                ],
              )
            else if (!isDP && _hasValidated)
              ElevatedButton(
                onPressed: () => Navigator.pop(context),
                style: ElevatedButton.styleFrom(
                  backgroundColor: brandColor,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                ),
                child: const Text('Voltar'),
              ),
          ],
        ),
      ),
    );
  }

  /// Build the Digital Persona fingerprint view — shows captured image or a placeholder
  Widget _buildDigitalPersonaView() {
    return Container(
      width: 320,
      height: 360,
      decoration: BoxDecoration(
        border: Border.all(color: Colors.grey.shade400),
        borderRadius: BorderRadius.circular(8),
        color: Colors.grey.shade100,
      ),
      clipBehavior: Clip.antiAlias,
      child: _dpCapturedImage != null
          ? Image.memory(_dpCapturedImage!, fit: BoxFit.contain)
          : Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.fingerprint,
                  size: 80,
                  color: _dpCapturing
                      ? Colors.purple.shade300
                      : Colors.grey.shade400,
                ),
                const SizedBox(height: 16),
                Text(
                  _dpCapturing
                      ? 'Aguardando digital...\nColoque o dedo no leitor'
                      : 'Leitor Digital Persona',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14, color: Colors.grey.shade600),
                ),
                if (_dpCapturing) ...[
                  const SizedBox(height: 16),
                  const CircularProgressIndicator(),
                ],
              ],
            ),
    );
  }

  /// Build the Futronic fingerprint widget view
  Widget _buildFutronicView() {
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: Colors.grey.shade400),
        borderRadius: BorderRadius.circular(8),
        color: Colors.white,
      ),
      clipBehavior: Clip.antiAlias,
      child: RepaintBoundary(
        child: AspectRatio(
          aspectRatio: scannerSize.aspectRatio,
          child: const FingerPrintWidget(),
        ),
      ),
    );
  }
}
