import 'package:flutter/material.dart';
import 'package:camera/camera.dart';

import '../data/detection_service.dart';
import '../domain/detection_result.dart';

import '../../../services/speech_service.dart';
import '../../../services/vibration_service.dart';

class DetectorScreen extends StatefulWidget {
  const DetectorScreen({super.key});

  @override
  State<DetectorScreen> createState() => _DetectorScreenState();
}

class _DetectorScreenState extends State<DetectorScreen> {
  CameraController? _cameraController;

  final DetectionService _detector = DetectionService();
  final SpeechService _speech = SpeechService();
  final VibrationService _vibration = VibrationService();

  List<DetectionResult> _detections = [];

  bool _loading = true;
  bool _running = false;
  bool _processing = false;

  bool _modelReady = false;
  bool _cameraReady = false;

  int _total = 0;

  DateTime _lastInference = DateTime(2000);
  DateTime _lastAnnouncement = DateTime(2000);

  String _lastMessage = '';
  String _initializationError = '';

  // =====================================================
  // INICIALIZACIÓN
  // =====================================================

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  Future<void> _initialize() async {
    if (!mounted) return;

    setState(() {
      _loading = true;
      _running = false;
      _modelReady = false;
      _cameraReady = false;
      _initializationError = '';
    });

    try {
      // 1. Inicializar voz.
      try {
        await _speech.initialize();
      } catch (e) {
        debugPrint('ADVERTENCIA DE VOZ: $e');
      }

      // 2. Cargar modelo.
      if (!_detector.isReady) {
        await _detector.initialize();
      }

      if (!_detector.isReady) {
        throw Exception('El modelo no está disponible');
      }

      _modelReady = true;

      debugPrint('MODELO: LISTO');

      // 3. Obtener cámaras.
      final cameras = await availableCameras();

      if (cameras.isEmpty) {
        throw Exception('No se encontró ninguna cámara');
      }

      // 4. Seleccionar cámara trasera.
      final camera = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      // 5. Crear controlador.
      final controller = CameraController(
        camera,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );

      _cameraController = controller;

      // 6. Inicializar cámara.
      await controller.initialize();

      if (!mounted) return;

      _cameraReady = true;

      debugPrint('CÁMARA: LISTA');

      // 7. Iniciar flujo.
      await controller.startImageStream(_onCameraFrame);

      if (!mounted) return;

      setState(() {
        _loading = false;
        _running = true;
      });

      debugPrint('RECONOCIMIENTO INICIADO');

      try {
        await _speech.speak(
          'Asistente financiero iniciado. '
          'Apunta la cámara hacia los billetes o monedas.',
        );
      } catch (e) {
        debugPrint('ERROR DE VOZ: $e');
      }
    } catch (e, stackTrace) {
      debugPrint('ERROR DE INICIALIZACIÓN: $e');
      debugPrint('$stackTrace');

      _initializationError = e.toString();

      final controller = _cameraController;
      _cameraController = null;

      _cameraReady = false;
      _running = false;

      if (controller != null) {
        try {
          if (controller.value.isStreamingImages) {
            await controller.stopImageStream();
          }
        } catch (_) {}

        try {
          await controller.dispose();
        } catch (_) {}
      }

      if (!mounted) return;

      setState(() {
        _loading = false;
        _running = false;
      });
    }
  }

  // =====================================================
  // PROCESAMIENTO DE CÁMARA
  // =====================================================

  Future<void> _onCameraFrame(CameraImage image) async {
    if (!_running || !_modelReady || !_cameraReady || _processing) {
      return;
    }

    final now = DateTime.now();

    // Limitar procesamiento.
    if (now.difference(_lastInference).inMilliseconds < 700) {
      return;
    }

    _lastInference = now;
    _processing = true;

    try {
      final results = await _detector.detect(image);

      if (!mounted || !_running) return;

      // Actualizar resultados.
      setState(() {
        _detections = results;

        _total = results.fold(
          0,
          (sum, item) => sum + item.value,
        );
      });

      await _announceResults(results);
    } catch (e, stackTrace) {
      debugPrint('ERROR PROCESANDO CÁMARA: $e');
      debugPrint('$stackTrace');
    } finally {
      _processing = false;
    }
  }

  // =====================================================
  // VOZ Y VIBRACIÓN
  // =====================================================

  Future<void> _announceResults(
    List<DetectionResult> results,
  ) async {
    if (results.isEmpty) return;

    final now = DateTime.now();

    if (now.difference(_lastAnnouncement).inSeconds < 3) {
      return;
    }

    final counts = <String, int>{};

    for (final item in results) {
      counts[item.label] = (counts[item.label] ?? 0) + 1;
    }

    final message = counts.entries.map((entry) {
      final item = results.firstWhere(
        (element) => element.label == entry.key,
      );

      final name = item.readableName;

      return '${entry.value} $name'
          '${entry.value > 1 ? 's' : ''}';
    }).join('. ');

    final announcement = '$message. Total identificado: $_total pesos.';

    if (announcement == _lastMessage) return;

    _lastAnnouncement = now;
    _lastMessage = announcement;

    try {
      await _vibration.success();
    } catch (e) {
      debugPrint('ERROR DE VIBRACIÓN: $e');
    }

    try {
      await _speech.speak(announcement);
    } catch (e) {
      debugPrint('ERROR DE VOZ: $e');
    }
  }

  // =====================================================
  // DETENER Y REANUDAR
  // =====================================================

  Future<void> _toggleDetection() async {
    final controller = _cameraController;

    if (controller == null || !controller.value.isInitialized || !_modelReady) {
      return;
    }

    try {
      if (_running) {
        // Detener cámara.
        if (controller.value.isStreamingImages) {
          await controller.stopImageStream();
        }

        _running = false;

        if (!mounted) return;

        setState(() {
          _detections = [];
          _total = 0;
        });

        await _speech.stop();

        debugPrint('RECONOCIMIENTO DETENIDO');

        await _speech.speak('Reconocimiento detenido');
      } else {
        // Reiniciar cámara.
        _lastMessage = '';
        _lastAnnouncement = DateTime(2000);
        _lastInference = DateTime(2000);

        await controller.startImageStream(_onCameraFrame);

        _running = true;

        if (!mounted) return;

        setState(() {});

        debugPrint('RECONOCIMIENTO REANUDADO');

        await _speech.speak('Reconocimiento reanudado');
      }
    } catch (e, stackTrace) {
      debugPrint('ERROR AL CAMBIAR ESTADO: $e');
      debugPrint('$stackTrace');

      _running = false;

      if (!mounted) return;

      setState(() {
        _initializationError = e.toString();
      });
    }
  }

  // =====================================================
  // LEER TOTAL
  // =====================================================

  Future<void> _readTotal() async {
    if (_detections.isEmpty) {
      await _speech.speak('No hay dinero identificado');
      return;
    }

    await _speech.speak(
      'Total identificado: $_total pesos',
    );
  }

  // =====================================================
  // LIBERAR RECURSOS
  // =====================================================

  @override
  void dispose() {
    _running = false;

    _cameraController?.dispose();

    _detector.dispose();

    _speech.stop();

    super.dispose();
  }

  // =====================================================
  // INTERFAZ
  // =====================================================

  @override
  Widget build(BuildContext context) {
    // Cargando.
    if (_loading) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 20),
              Text(
                'Preparando asistente financiero',
              ),
            ],
          ),
        ),
      );
    }

    // Error.
    if (_initializationError.isNotEmpty ||
        _cameraController == null ||
        !_cameraController!.value.isInitialized) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('Asistente Financiero'),
          centerTitle: true,
        ),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.error_outline,
                  size: 65,
                  color: Colors.red,
                ),
                const SizedBox(height: 16),
                const Text(
                  'No se pudo iniciar el reconocimiento',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                SelectableText(
                  _initializationError.isEmpty
                      ? 'La cámara no está disponible'
                      : _initializationError,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                ElevatedButton.icon(
                  onPressed: _initialize,
                  icon: const Icon(Icons.refresh),
                  label: const Text('REINTENTAR'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    // Pantalla principal.
    return Scaffold(
      appBar: AppBar(
        title: const Text('Asistente Financiero'),
        centerTitle: true,
      ),
      body: SafeArea(
        child: Column(
          children: [
            // =========================================
            // CÁMARA
            // =========================================

            Expanded(
              flex: 5,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CameraPreview(_cameraController!),
                  Positioned(
                    top: 15,
                    left: 15,
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.black87,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _running
                                ? 'RECONOCIMIENTO ACTIVO'
                                : 'RECONOCIMIENTO DETENIDO',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            'Modelo: ${_modelReady ? "Cargado" : "No disponible"}',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 11,
                            ),
                          ),
                          Text(
                            'Cámara: ${_cameraReady ? "Conectada" : "Desconectada"}',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // =========================================
            // RESULTADOS
            // =========================================

            Expanded(
              flex: 5,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Dinero identificado',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),

                    const SizedBox(height: 12),

                    // Total.
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: const Color(0xFF183A50),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        children: [
                          const Text(
                            'MONTO IDENTIFICADO',
                            style: TextStyle(
                              fontSize: 14,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '\$$_total MXN',
                            style: const TextStyle(
                              fontSize: 36,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 18),

                    const Text(
                      'Objetos detectados',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),

                    const SizedBox(height: 10),

                    if (_detections.isEmpty)
                      const Text(
                        'Acerca los billetes o monedas a la cámara.',
                      ),

                    ..._detections.map(
                      (item) => Card(
                        child: ListTile(
                          leading: Icon(
                            item.isBill
                                ? Icons.receipt_long
                                : Icons.monetization_on,
                          ),
                          title: Text(item.readableName),
                          subtitle: Text(
                            'Confianza: '
                            '${(item.confidence * 100).toStringAsFixed(1)}%',
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 20),

                    // Leer total.
                    SizedBox(
                      height: 65,
                      child: ElevatedButton.icon(
                        onPressed: _readTotal,
                        icon: const Icon(
                          Icons.volume_up,
                          size: 30,
                        ),
                        label: const Text(
                          'ESCUCHAR TOTAL',
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 12),

                    // Detener / reanudar.
                    SizedBox(
                      height: 65,
                      child: ElevatedButton.icon(
                        onPressed: _toggleDetection,
                        icon: Icon(
                          _running ? Icons.pause : Icons.play_arrow,
                          size: 30,
                        ),
                        label: Text(
                          _running
                              ? 'DETENER RECONOCIMIENTO'
                              : 'REANUDAR RECONOCIMIENTO',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
