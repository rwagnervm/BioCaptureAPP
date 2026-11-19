import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:camera/camera.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_face_mesh_detection/google_mlkit_face_mesh_detection.dart';

import '../painters/face_painters.dart';
import '../services/api_error.dart';
import '../services/data_source.dart';
import '../services/registration.dart';
import '../services/verification.dart';
import '../theme.dart';
import '../widgets/capture_confirmation_sheet.dart';
import '../widgets/verification_result.dart';

class FacialCaptureScreen extends StatefulWidget {
  const FacialCaptureScreen({super.key, this.source = DataSource.biocapture, this.cpf, this.registration});

  final DataSource source;

  /// Obrigatório quando [source] é [DataSource.datavalid].
  final String? cpf;

  /// Quando presente, a face é cadastrada para esta pessoa em vez de consultada.
  final Registration? registration;

  @override
  State<FacialCaptureScreen> createState() => _FacialCaptureScreenState();
}

class _FacialCaptureScreenState extends State<FacialCaptureScreen>
    with SingleTickerProviderStateMixin {
  CameraController? _cameraController;
  CameraDescription? _frontCamera;
  FaceMeshDetector? _meshDetector;

  bool _isCameraInitialized = false;
  bool _isProcessingFrame = false;
  bool _isCapturing = false;

  // Feedback e Validações
  String _feedbackMessage = 'Posicione seu rosto na moldura';
  Color _feedbackColor = Colors.white70;
  bool _isValidFrame = false;
  double _captureProgress = 0.0; // 0.0 a 1.0
  int _consecutiveValidFrames = 0;
  static const int _requiredValidFrames = 12; // ~1.2s a 10-15 fps

  // Dados da Malha para Overlay
  FaceMesh? _detectedMesh;
  Size? _imageSize;

  @override
  void initState() {
    super.initState();
    _initDetector();
    _initCamera();
  }

  void _initDetector() {
    _meshDetector = FaceMeshDetector(option: FaceMeshDetectorOptions.faceMesh);
  }

  Future<void> _initCamera() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        _showError('Nenhuma câmera disponível no dispositivo.');
        return;
      }

      for (var c in cameras) {
        debugPrint(
          '📸 Câmera: ID ${c.name}, Lens: ${c.lensDirection}, Sensor: ${c.sensorOrientation}°',
        );
      }

      // Procura câmera frontal, senão usa a primeira disponível
      _frontCamera = cameras.firstWhere(
        (cam) => cam.lensDirection == CameraLensDirection.front,
        orElse: () => cameras.first,
      );

      final controller = CameraController(
        _frontCamera!,
        ResolutionPreset.veryHigh,
        enableAudio: false,
        imageFormatGroup: Platform.isAndroid
            ? ImageFormatGroup.nv21
            : ImageFormatGroup.bgra8888,
      );
      await controller.initialize();

      _cameraController = controller;

      // Configurar qualidade máxima de JPEG (100) na API nativa da câmera
      try {
        await CameraPlatform.instance.setJpegImageQuality(
          _cameraController!.cameraId,
          100,
        );
      } catch (e) {
        debugPrint('Aviso: setJpegImageQuality: $e');
      }

      // Ativar autofoco e autoexposição
      try {
        await _cameraController!.setFocusMode(FocusMode.auto);
      } catch (_) {}

      try {
        await _cameraController!.setExposureMode(ExposureMode.auto);
      } catch (_) {}

      if (!mounted) return;

      setState(() {
        _isCameraInitialized = true;
      });

      _startFrameProcessing();
    } catch (e) {
      _showError('Erro ao inicializar câmera: $e');
    }
  }

  void _startFrameProcessing() {
    if (_cameraController == null || !_cameraController!.value.isInitialized) {
      return;
    }

    _cameraController!.startImageStream((CameraImage image) {
      if (_isProcessingFrame || _isCapturing || !mounted) return;

      _isProcessingFrame = true;
      _processCameraFrame(image).whenComplete(() {
        _isProcessingFrame = false;
      });
    });
  }

  Future<void> _processCameraFrame(CameraImage image) async {
    if (_meshDetector == null || _frontCamera == null) return;

    try {
      final inputImage = _inputImageFromCameraImage(image, _frontCamera!);
      if (inputImage == null) return;

      final meshes = await _meshDetector!.processImage(inputImage);

      if (!mounted || _isCapturing) return;

      _evaluateFaceMesh(meshes, inputImage);
    } catch (e) {
      debugPrint('Erro ao processar malha facial: $e');
    }
  }

  InputImage? _inputImageFromCameraImage(
    CameraImage image,
    CameraDescription camera,
  ) {
    final sensorOrientation = camera.sensorOrientation;
    final rotation = InputImageRotationValue.fromRawValue(sensorOrientation);
    if (rotation == null) return null;

    final format =
        InputImageFormatValue.fromRawValue(image.format.raw) ??
        InputImageFormat.nv21;

    final WriteBuffer allBytes = WriteBuffer();
    for (final Plane plane in image.planes) {
      allBytes.putUint8List(plane.bytes);
    }
    final bytes = allBytes.done().buffer.asUint8List();

    return InputImage.fromBytes(
      bytes: bytes,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: format,
        bytesPerRow: image.planes[0].bytesPerRow,
      ),
    );
  }

  void _evaluateFaceMesh(List<FaceMesh> meshes, InputImage inputImage) {
    final isPortrait =
        inputImage.metadata!.rotation == InputImageRotation.rotation90deg ||
        inputImage.metadata!.rotation == InputImageRotation.rotation270deg;

    final imageW = isPortrait
        ? inputImage.metadata!.size.height
        : inputImage.metadata!.size.width;
    final imageH = isPortrait
        ? inputImage.metadata!.size.width
        : inputImage.metadata!.size.height;

    _imageSize = Size(imageW, imageH);

    if (meshes.isEmpty) {
      _resetValidation('Posicione seu rosto dentro da moldura', Colors.white70);
      setState(() {
        _detectedMesh = null;
      });
      return;
    }

    if (meshes.length > 1) {
      _resetValidation(
        'Apenas uma pessoa deve estar visível',
        Colors.redAccent,
      );
      setState(() {
        _detectedMesh = null;
      });
      return;
    }

    final mesh = meshes.first;
    final points = mesh.points;

    if (points.length < 400) {
      _resetValidation('Aguardando leitura facial...', Colors.orangeAccent);
      return;
    }

    // Identificação de pontos anatômicos chave pelo índice MediaPipe
    final noseTip = points.firstWhere(
      (p) => p.index == 1,
      orElse: () => points[0],
    );
    final forehead = points.firstWhere(
      (p) => p.index == 10,
      orElse: () => points[0],
    );
    final chin = points.firstWhere(
      (p) => p.index == 152,
      orElse: () => points[0],
    );
    final leftEyeOuter = points.firstWhere(
      (p) => p.index == 33,
      orElse: () => points[0],
    );
    final leftEyeInner = points.firstWhere(
      (p) => p.index == 133,
      orElse: () => points[0],
    );
    final rightEyeInner = points.firstWhere(
      (p) => p.index == 362,
      orElse: () => points[0],
    );
    final rightEyeOuter = points.firstWhere(
      (p) => p.index == 263,
      orElse: () => points[0],
    );
    final leftEyeUpper = points.firstWhere(
      (p) => p.index == 159,
      orElse: () => points[0],
    );
    final leftEyeLower = points.firstWhere(
      (p) => p.index == 145,
      orElse: () => points[0],
    );
    final rightEyeUpper = points.firstWhere(
      (p) => p.index == 386,
      orElse: () => points[0],
    );
    final rightEyeLower = points.firstWhere(
      (p) => p.index == 374,
      orElse: () => points[0],
    );
    final leftCheek = points.firstWhere(
      (p) => p.index == 234,
      orElse: () => points[0],
    );
    final rightCheek = points.firstWhere(
      (p) => p.index == 454,
      orElse: () => points[0],
    );

    // 1. Proporção e Proximidade do Rosto
    final faceHeight = (chin.y - forehead.y).abs();
    final faceHeightRatio = faceHeight / imageH;

    if (faceHeightRatio < 0.28) {
      _resetValidation('Aproxime-se da câmera', Colors.amber);
      setState(() => _detectedMesh = mesh);
      return;
    }

    if (faceHeightRatio > 0.72) {
      _resetValidation('Afaste-se um pouco da câmera', Colors.amber);
      setState(() => _detectedMesh = mesh);
      return;
    }

    // 2. Centralização na Tela
    final targetCenterX = imageW / 2;
    final targetCenterY = imageH * 0.46; // Ligeiramente acima do centro

    final faceCenterX = noseTip.x;
    final faceCenterY = (forehead.y + chin.y) / 2;

    final offsetX = (faceCenterX - targetCenterX).abs() / imageW;
    final offsetY = (faceCenterY - targetCenterY).abs() / imageH;

    if (offsetX > 0.14 || offsetY > 0.15) {
      _resetValidation('Centralize seu rosto no círculo', Colors.amber);
      setState(() => _detectedMesh = mesh);
      return;
    }

    // 3. Alinhamento / Pose (Roll - Inclinação da Cabeça)
    final eyeDeltaY = rightEyeOuter.y - leftEyeOuter.y;
    final eyeDeltaX = rightEyeOuter.x - leftEyeOuter.x;
    final rollAngle = (math.atan2(eyeDeltaY, eyeDeltaX) * 180 / math.pi).abs();

    if (rollAngle > 8.0) {
      _resetValidation('Mantenha a cabeça reta', Colors.amber);
      setState(() => _detectedMesh = mesh);
      return;
    }

    // 4. Alinhamento / Pose (Yaw - Rotação Esquerda/Direita)
    final distLeftEyeNose = (noseTip.x - leftEyeOuter.x).abs();
    final distRightEyeNose = (rightEyeOuter.x - noseTip.x).abs();
    final yawRatio = distLeftEyeNose / (distRightEyeNose + 0.001);

    if (yawRatio < 0.65 || yawRatio > 1.55) {
      _resetValidation('Olhe diretamente para a câmera', Colors.amber);
      setState(() => _detectedMesh = mesh);
      return;
    }

    // 5. Alinhamento / Pose (Pitch - Inclinação Vertical)
    final distForeheadNose = (noseTip.y - forehead.y).abs();
    final distNoseChin = (chin.y - noseTip.y).abs();
    final pitchRatio = distForeheadNose / (distNoseChin + 0.001);

    if (pitchRatio < 0.6 || pitchRatio > 1.7) {
      _resetValidation('Nivele o queixo com a câmera', Colors.amber);
      setState(() => _detectedMesh = mesh);
      return;
    }

    // 6. Liveness - Abertura dos Olhos (Eye Aspect Ratio)
    final leftEyeH = (leftEyeUpper.y - leftEyeLower.y).abs();
    final leftEyeW = (leftEyeOuter.x - leftEyeInner.x).abs();
    final leftEAR = leftEyeH / (leftEyeW + 0.001);

    final rightEyeH = (rightEyeUpper.y - rightEyeLower.y).abs();
    final rightEyeW = (rightEyeOuter.x - rightEyeInner.x).abs();
    final rightEAR = rightEyeH / (rightEyeW + 0.001);

    if (leftEAR < 0.12 || rightEAR < 0.12) {
      _resetValidation('Mantenha os olhos bem abertos', Colors.amber);
      setState(() => _detectedMesh = mesh);
      return;
    }

    // 7. Liveness - Relevo 3D (Anti-Spoofing de Foto Plana)
    final cheeksZ = (leftCheek.z + rightCheek.z) / 2;
    final depthRelief = (cheeksZ - noseTip.z).abs();

    if (depthRelief < 10.0) {
      _resetValidation('Rosto 3D não confirmado', Colors.amber);
      setState(() => _detectedMesh = mesh);
      return;
    }

    // TODOS OS CRITÉRIOS ATENDIDOS COM SUCESSO!
    _consecutiveValidFrames++;
    final progress = (_consecutiveValidFrames / _requiredValidFrames).clamp(
      0.0,
      1.0,
    );

    setState(() {
      _detectedMesh = mesh;
      _isValidFrame = true;
      _captureProgress = progress;
      _feedbackMessage = progress >= 1.0
          ? 'Capturando...'
          : 'Perfeito! Mantenha a posição...';
      _feedbackColor = brandColor;
    });

    if (_consecutiveValidFrames >= _requiredValidFrames && !_isCapturing) {
      _triggerCapture();
    }
  }

  void _resetValidation(String message, Color color) {
    setState(() {
      _consecutiveValidFrames = 0;
      _captureProgress = 0.0;
      _isValidFrame = false;
      _feedbackMessage = message;
      _feedbackColor = color;
    });
  }

  Future<void> _triggerCapture() async {
    if (_isCapturing || _cameraController == null) return;
    _isCapturing = true;

    try {
      HapticFeedback.mediumImpact();

      // Para o stream de frames para liberar a câmera para foto full resolution
      await _cameraController!.stopImageStream();

      // Garante foco e exposição no ponto central do rosto
      try {
        await _cameraController!.setFocusMode(FocusMode.auto);
        await _cameraController!.setFocusPoint(const Offset(0.5, 0.5));
      } catch (_) {}

      try {
        await _cameraController!.setExposureMode(ExposureMode.auto);
        await _cameraController!.setExposurePoint(const Offset(0.5, 0.5));
      } catch (_) {}

      // Assegura qualidade máxima de JPEG
      try {
        await CameraPlatform.instance.setJpegImageQuality(
          _cameraController!.cameraId,
          100,
        );
      } catch (_) {}

      // Pausa rápida de 150ms para o sensor e auto-foco estabilizarem
      await Future.delayed(const Duration(milliseconds: 150));

      final XFile photo = await _cameraController!.takePicture();

      await _showCaptureConfirmation(photo.path);
    } catch (e) {
      debugPrint('Erro ao capturar foto: $e');
      _isCapturing = false;
      _startFrameProcessing();
    }
  }

  Future<void> _showCaptureConfirmation(String path) async {
    final bytes = await File(path).readAsBytes();
    final decoded = await decodeImageFromList(bytes);
    if (!mounted) return;

    final decision = await showCaptureConfirmationSheet(
      context,
      imagePath: path,
      width: decoded.width,
      height: decoded.height,
      sizeBytes: bytes.length,
    );
    if (!mounted) return;
    if (decision == CaptureDecision.confirm) {
      await _validateFaceCapture(base64Encode(bytes));
    } else {
      _retake();
    }
  }

  void _retake() {
    setState(() {
      _isCapturing = false;
      _consecutiveValidFrames = 0;
      _captureProgress = 0.0;
      _isValidFrame = false;
      _feedbackMessage = 'Posicione seu rosto dentro da moldura';
      _feedbackColor = Colors.white70;
    });
    _startFrameProcessing();
  }

  /// Envia a selfie (JPEG do takePicture) para a fonte escolhida, ou cadastra-a, e mostra o resultado.
  /// Em caso de sucesso, fecha a tela devolvendo a imagem; senão, volta à captura.
  Future<void> _validateFaceCapture(String base64Image) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => const Center(child: CircularProgressIndicator(color: brandColor)),
    );

    VerificationOutcome? outcome;
    String? error;
    try {
      final registration = widget.registration;
      outcome = registration != null
          ? await registerFace(registration: registration, base64Jpeg: base64Image)
          : await verifyFace(source: widget.source, cpf: widget.cpf, base64Jpeg: base64Image);
    } catch (e) {
      error = describeError(e);
    }
    if (!mounted) return;
    Navigator.pop(context); // fecha o carregamento

    if (outcome == null) {
      _showError(error ?? (widget.registration != null ? 'Falha no cadastro' : 'Falha na verificação'));
      _retake();
      return;
    }
    await showVerificationResultDialog(context, outcome);
    if (!mounted) return;
    if (outcome.success) {
      Navigator.pop(context, base64Image);
    } else {
      _retake();
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: Colors.redAccent, duration: const Duration(seconds: 6)),
    );
  }

  @override
  void dispose() {
    _cameraController?.dispose();
    _meshDetector?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_isCameraInitialized || _cameraController == null) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: CircularProgressIndicator(color: brandColor),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 1. Preview da Câmera
          Center(child: CameraPreview(_cameraController!)),

          // 2. Desenho da Malha Facial 3D em Tempo Real
          if (_detectedMesh != null && _imageSize != null)
            CustomPaint(
              painter: FaceMeshOverlayPainter(
                mesh: _detectedMesh!,
                imageSize: _imageSize!,
                isValid: _isValidFrame,
                isFrontCamera:
                    _frontCamera?.lensDirection == CameraLensDirection.front,
              ),
            ),

          // 3. Guia Oval Central e Máscara Escura
          CustomPaint(
            painter: BiometricFaceGuidePainter(
              progress: _captureProgress,
              isValid: _isValidFrame,
              borderColor: _feedbackColor,
            ),
          ),

          // 4. Top Bar (Voltar e Título)
          Positioned(
            top: MediaQuery.of(context).padding.top + 8,
            left: 16,
            right: 16,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  icon: const Icon(
                    Icons.arrow_back_ios_new,
                    color: Colors.white,
                  ),
                  onPressed: () => Navigator.pop(context),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: Colors.white24),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.face_retouching_natural,
                        color: brandColor,
                        size: 20,
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Face Mesh 3D',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 48), // espaçador simétrico
              ],
            ),
          ),

          // 5. Painel Inferior de Instruções e Feedback
          Positioned(
            bottom: 40,
            left: 24,
            right: 24,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Indicador de Instrução Dinâmico
                AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.75),
                    borderRadius: BorderRadius.circular(30),
                    border: Border.all(
                      color: _feedbackColor.withValues(alpha: 0.8),
                      width: 1.5,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: _feedbackColor.withValues(alpha: 0.25),
                        blurRadius: 12,
                        spreadRadius: 2,
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _isValidFrame
                            ? Icons.check_circle_rounded
                            : Icons.info_outline_rounded,
                        color: _feedbackColor,
                        size: 22,
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          _feedbackMessage,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.2,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),

                // Barra de progresso discreta se estiver validando
                if (_captureProgress > 0.0)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: SizedBox(
                      width: 180,
                      height: 6,
                      child: LinearProgressIndicator(
                        value: _captureProgress,
                        backgroundColor: Colors.white24,
                        valueColor: const AlwaysStoppedAnimation<Color>(
                          brandColor,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
