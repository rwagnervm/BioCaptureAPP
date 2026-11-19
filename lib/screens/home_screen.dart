import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/data_source.dart';
import '../services/datavalid.dart';
import '../services/registration.dart';
import '../theme.dart';
import 'facial_capture_screen.dart';
import 'fingerprint_capture_screen.dart';
import 'usb_capture_screen.dart';

/// O que a captura vai fazer: cadastrar a pessoa no BioCapture ou consultar numa fonte.
enum Operation { cadastro, consulta }

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  Operation _operation = Operation.consulta;
  String _biometricType = 'facial'; // 'facial' ou 'digitais'
  String _captureMethod = 'camera'; // 'camera' ou 'usb'
  DataSource _source = DataSource.biocapture;
  final _cpf = TextEditingController();
  final _name = TextEditingController();
  String? _cpfError;

  /// Dedo informado ao Datavalid ou ao cadastro na captura USB (o leitor não identifica o dedo).
  int _usbFingerIndex = 0;

  bool get _isRegistering => _operation == Operation.cadastro;
  bool get _isDatavalid => !_isRegistering && _source == DataSource.datavalid;
  bool get _needsCpf => _isRegistering || _isDatavalid;

  @override
  void dispose() {
    _cpf.dispose();
    _name.dispose();
    super.dispose();
  }

  void _startCapture() {
    String? cpf;
    if (_needsCpf) {
      if (!isValidCpf(_cpf.text)) {
        setState(
          () => _cpfError = _isRegistering
              ? 'Informe um CPF válido para o cadastro'
              : 'Informe um CPF válido para validar no Datavalid',
        );
        return;
      }
      cpf = cpfDigits(_cpf.text);
    }
    setState(() => _cpfError = null);

    // O cadastro é sempre no BioCapture; a fonte só vale para a consulta.
    final registration = _isRegistering
        ? Registration(cpf: cpf!, name: _name.text)
        : null;
    final source = _isRegistering ? DataSource.biocapture : _source;
    final queryCpf = _isRegistering ? null : cpf;

    final Widget screen;
    if (_biometricType == 'facial') {
      screen = FacialCaptureScreen(
        source: source,
        cpf: queryCpf,
        registration: registration,
      );
    } else if (_captureMethod == 'camera') {
      screen = FingerprintCaptureScreen(
        source: source,
        cpf: queryCpf,
        registration: registration,
      );
    } else {
      screen = UsbCaptureScreen(
        source: source,
        cpf: queryCpf,
        registration: registration,
        fingerIndex: _usbFingerIndex,
      );
    }
    Navigator.push(context, MaterialPageRoute(builder: (context) => screen));
  }

  Widget _cpfField({required String label}) => TextField(
    controller: _cpf,
    keyboardType: TextInputType.number,
    inputFormatters: [
      FilteringTextInputFormatter.allow(RegExp(r'[\d.\-]')),
      LengthLimitingTextInputFormatter(14),
    ],
    decoration: InputDecoration(
      labelText: label,
      hintText: '000.000.000-00',
      errorText: _cpfError,
      border: const OutlineInputBorder(),
      prefixIcon: const Icon(Icons.badge_outlined),
    ),
    onChanged: (_) {
      if (_cpfError != null) setState(() => _cpfError = null);
    },
  );

  static const _sectionTitle = TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.bold,
    color: Colors.black87,
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: Text(_isRegistering ? 'Novo Cadastro' : 'Nova Captura'),
      ),
      body: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Operação', style: _sectionTitle),
              const SizedBox(height: 12),
              SegmentedButton<Operation>(
                segments: const [
                  ButtonSegment<Operation>(
                    value: Operation.cadastro,
                    label: Text('Cadastro'),
                    icon: Icon(Icons.person_add_alt_1),
                  ),
                  ButtonSegment<Operation>(
                    value: Operation.consulta,
                    label: Text('Consulta'),
                    icon: Icon(Icons.search),
                  ),
                ],
                selected: {_operation},
                onSelectionChanged: (s) => setState(() {
                  _operation = s.first;
                  _cpfError = null;
                }),
                style: segmentedButtonStyle(),
              ),
              const SizedBox(height: 24),

              if (_isRegistering) ...[
                const Text('Pessoa', style: _sectionTitle),
                const SizedBox(height: 12),
                _cpfField(label: 'CPF da pessoa'),
                const SizedBox(height: 12),
                TextField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  inputFormatters: [LengthLimitingTextInputFormatter(200)],
                  decoration: const InputDecoration(
                    labelText: 'Nome (opcional)',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.person_outline),
                  ),
                ),
                const SizedBox(height: 24),
              ] else ...[
                const Text('Fonte de Dados', style: _sectionTitle),
                const SizedBox(height: 12),
                SegmentedButton<DataSource>(
                  segments: const [
                    ButtonSegment<DataSource>(
                      value: DataSource.biocapture,
                      label: Text('BioCapture'),
                      icon: Icon(Icons.storage),
                    ),
                    ButtonSegment<DataSource>(
                      value: DataSource.datavalid,
                      label: Text('Datavalid'),
                      icon: Icon(Icons.verified_user),
                    ),
                  ],
                  selected: {_source},
                  onSelectionChanged: (s) => setState(() {
                    _source = s.first;
                    _cpfError = null;
                  }),
                  style: segmentedButtonStyle(),
                ),
                if (_isDatavalid) ...[
                  const SizedBox(height: 12),
                  _cpfField(label: 'CPF do titular'),
                ],
                const SizedBox(height: 24),
              ],

              const Text('Tipo de Biometria', style: _sectionTitle),
              const SizedBox(height: 12),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment<String>(
                    value: 'facial',
                    label: Text('Facial'),
                    icon: Icon(Icons.face),
                  ),
                  ButtonSegment<String>(
                    value: 'digitais',
                    label: Text('Digitais'),
                    icon: Icon(Icons.fingerprint),
                  ),
                ],
                selected: {_biometricType},
                onSelectionChanged: (s) =>
                    setState(() => _biometricType = s.first),
                style: segmentedButtonStyle(),
              ),
              const SizedBox(height: 24),

              if (_biometricType == 'digitais') ...[
                const Text(
                  'Método de Captura',
                  style: _sectionTitle,
                  textAlign: TextAlign.left,
                ),
                const SizedBox(height: 16),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment<String>(
                      value: 'camera',
                      label: Text('Câmera'),
                      icon: Icon(Icons.camera_alt),
                    ),
                    ButtonSegment<String>(
                      value: 'usb',
                      label: Text('Leitor USB'),
                      icon: Icon(Icons.usb),
                    ),
                  ],
                  selected: {_captureMethod},
                  onSelectionChanged: (s) =>
                      setState(() => _captureMethod = s.first),
                  style: segmentedButtonStyle(),
                ),
                if (_captureMethod == 'usb' && _needsCpf) ...[
                  const SizedBox(height: 16),
                  DropdownButtonFormField<int>(
                    initialValue: _usbFingerIndex,
                    decoration: const InputDecoration(
                      labelText: 'Dedo a capturar',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (var i = 0; i < nomesDedos.length; i++)
                        DropdownMenuItem(value: i, child: Text(nomesDedos[i])),
                    ],
                    onChanged: (value) =>
                        setState(() => _usbFingerIndex = value ?? 0),
                  ),
                ],
                const SizedBox(height: 24),
              ],

              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: _startCapture,
                style: ElevatedButton.styleFrom(
                  backgroundColor: brandColor,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  elevation: 0,
                ),
                child: Text(
                  _isRegistering
                      ? 'Prosseguir para Cadastro'
                      : 'Prosseguir para Captura',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
