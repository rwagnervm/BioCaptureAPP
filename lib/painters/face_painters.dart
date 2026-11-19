import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_mlkit_face_mesh_detection/google_mlkit_face_mesh_detection.dart';

import '../theme.dart';

/// Desenha a máscara externa e a elipse guia com efeito de progresso
class BiometricFaceGuidePainter extends CustomPainter {
  final double progress;
  final bool isValid;
  final Color borderColor;

  BiometricFaceGuidePainter({
    required this.progress,
    required this.isValid,
    required this.borderColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 0.44);
    final ovalWidth = size.width * 0.68;
    final ovalHeight = ovalWidth * 1.38;

    final ovalRect = Rect.fromCenter(
      center: center,
      width: ovalWidth,
      height: ovalHeight,
    );

    // 1. Escurecimento do fundo fora do oval
    final backgroundPath = Path()
      ..addRect(Rect.fromLTWH(0, 0, size.width, size.height));
    final ovalPath = Path()..addOval(ovalRect);
    final clipPath = Path.combine(
      PathOperation.difference,
      backgroundPath,
      ovalPath,
    );

    final bgPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.55)
      ..style = PaintingStyle.fill;

    canvas.drawPath(clipPath, bgPaint);

    // 2. Borda base da moldura
    final borderPaint = Paint()
      ..color = borderColor.withValues(alpha: 0.6)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0;

    canvas.drawOval(ovalRect, borderPaint);

    // 3. Anel de progresso preenchendo conforme validação
    if (progress > 0.0) {
      final progressPaint = Paint()
        ..color = brandColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6.0
        ..strokeCap = StrokeCap.round;

      final sweepAngle = 2 * math.pi * progress;
      canvas.drawArc(
        ovalRect.inflate(3),
        -math.pi / 2,
        sweepAngle,
        false,
        progressPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant BiometricFaceGuidePainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.isValid != isValid ||
        oldDelegate.borderColor != borderColor;
  }
}

/// Desenha a malha 3D e contornos faciais mapeados sobre o rosto
class FaceMeshOverlayPainter extends CustomPainter {
  final FaceMesh mesh;
  final Size imageSize;
  final bool isValid;
  final bool isFrontCamera;

  FaceMeshOverlayPainter({
    required this.mesh,
    required this.imageSize,
    required this.isValid,
    required this.isFrontCamera,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final double scaleX = size.width / imageSize.width;
    final double scaleY = size.height / imageSize.height;

    final color = isValid ? brandColor : Colors.cyanAccent;

    final pointPaint = Paint()
      ..color = color.withValues(alpha: 0.55)
      ..style = PaintingStyle.fill;

    final linePaint = Paint()
      ..color = color.withValues(alpha: 0.4)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    Offset transformPoint(FaceMeshPoint p) {
      double x = p.x * scaleX;
      double y = p.y * scaleY;

      if (isFrontCamera) {
        x = size.width - x; // Espelhamento frontal
      }
      return Offset(x, y);
    }

    // Desenha contornos principais (Face oval, sobrancelhas, olhos, nariz, lábios)
    for (final entry in mesh.contours.entries) {
      final points = entry.value;
      if (points == null || points.isEmpty) continue;

      final path = Path();
      for (int i = 0; i < points.length; i++) {
        final pt = transformPoint(points[i]);
        if (i == 0) {
          path.moveTo(pt.dx, pt.dy);
        } else {
          path.lineTo(pt.dx, pt.dy);
        }
      }

      // Fecha contorno de olhos e lábios
      if (entry.key == FaceMeshContourType.leftEye ||
          entry.key == FaceMeshContourType.rightEye ||
          entry.key == FaceMeshContourType.faceOval ||
          entry.key == FaceMeshContourType.upperLipTop ||
          entry.key == FaceMeshContourType.lowerLipBottom) {
        path.close();
      }

      canvas.drawPath(path, linePaint);
    }

    // Desenha pontos discretos da malha (amostragem para visual biométrico elegante)
    for (int i = 0; i < mesh.points.length; i += 4) {
      final pt = transformPoint(mesh.points[i]);
      canvas.drawCircle(pt, 1.4, pointPaint);
    }
  }

  @override
  bool shouldRepaint(covariant FaceMeshOverlayPainter oldDelegate) {
    return oldDelegate.mesh != mesh || oldDelegate.isValid != isValid;
  }
}
