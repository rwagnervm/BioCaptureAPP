import 'dart:io';

import 'package:flutter/material.dart';

import '../theme.dart';

/// O que o operador decidiu na folha de confirmação.
enum CaptureDecision { confirm, retake }

/// Mostra a foto capturada e pergunta se deve ser enviada ou repetida.
Future<CaptureDecision> showCaptureConfirmationSheet(
  BuildContext context, {
  required String imagePath,
  required int width,
  required int height,
  required int sizeBytes,
}) async {
  final decision = await showModalBottomSheet<CaptureDecision>(
    context: context,
    isScrollControlled: true,
    isDismissible: false,
    enableDrag: false,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (sheetContext) => _CaptureConfirmationSheet(
      imagePath: imagePath,
      width: width,
      height: height,
      sizeBytes: sizeBytes,
    ),
  );
  return decision ?? CaptureDecision.retake;
}

class _CaptureConfirmationSheet extends StatelessWidget {
  const _CaptureConfirmationSheet({
    required this.imagePath,
    required this.width,
    required this.height,
    required this.sizeBytes,
  });

  final String imagePath;
  final int width;
  final int height;
  final int sizeBytes;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Padding(
        padding: EdgeInsets.fromLTRB(24, 24, 24, MediaQuery.of(context).viewInsets.bottom + 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 48,
              height: 5,
              decoration: BoxDecoration(
                color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(2.5),
              ),
            ),
            const SizedBox(height: 20),
            const Icon(Icons.verified_user_rounded, color: brandColor, size: 48),
            const SizedBox(height: 12),
            const Text(
              'Confirme a captura facial',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.black87),
            ),
            const SizedBox(height: 20),
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: SizedBox(width: 140, height: 180, child: Image.file(File(imagePath), fit: BoxFit.cover)),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.grey.shade300),
              ),
              child: Text(
                '${width}x$height • ${(sizeBytes / 1024).toStringAsFixed(0)} KB',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.grey.shade700),
              ),
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(context, CaptureDecision.retake),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      side: BorderSide(color: Colors.grey.shade400),
                    ),
                    child: Text(
                      'Repetir',
                      style: TextStyle(color: Colors.grey.shade700, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: ElevatedButton(
                    onPressed: () => Navigator.pop(context, CaptureDecision.confirm),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: brandColor,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      elevation: 0,
                    ),
                    child: const Text('Confirmar', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }
}
