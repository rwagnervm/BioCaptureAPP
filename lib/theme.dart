import 'package:flutter/material.dart';

/// Cor principal do BioCapture.
const brandColor = Color(0xFF4ECDC4);

/// Cor usada para identificar o Datavalid (fonte externa).
const datavalidColor = Colors.indigo;

ThemeData buildAppTheme() => ThemeData(
  colorScheme: ColorScheme.fromSeed(seedColor: brandColor, brightness: Brightness.light),
  useMaterial3: true,
  appBarTheme: const AppBarTheme(
    backgroundColor: brandColor,
    foregroundColor: Colors.white,
    elevation: 0,
  ),
);

/// Estilo dos seletores (SegmentedButton) da tela inicial e das telas de captura.
ButtonStyle segmentedButtonStyle() => ButtonStyle(
  backgroundColor: WidgetStateProperty.resolveWith<Color>(
    (states) => states.contains(WidgetState.selected) ? brandColor.withValues(alpha: 0.2) : Colors.white,
  ),
  iconColor: WidgetStateProperty.resolveWith<Color>(
    (states) => states.contains(WidgetState.selected) ? brandColor : Colors.grey.shade600,
  ),
);
