import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:camera/camera.dart';
import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';

import '../domain/detection_result.dart';
import '../../../core/constants/denominations.dart';

class DetectionService {
  Interpreter? _interpreter;

  static const int inputSize = 640;

  // Umbral temporal para pruebas.
  static const double confidenceThreshold = 0.20;

  static const double nmsThreshold = 0.45;

  static const int maxDetections = 50;

  bool get isReady => _interpreter != null;

  // =====================================================
  // INICIALIZAR MODELO
  // =====================================================

  Future<void> initialize() async {
    try {
      debugPrint('========== INICIANDO TFLITE ==========');

      _interpreter = await Interpreter.fromAsset(
        'assets/models/best.tflite',
        options: InterpreterOptions()..threads = 4,
      );

      final inputTensor = _interpreter!.getInputTensor(0);
      final outputTensor = _interpreter!.getOutputTensor(0);

      final inputShape = inputTensor.shape;
      final outputShape = outputTensor.shape;

      debugPrint('MODELO CARGADO');
      debugPrint('ENTRADA SHAPE: $inputShape');
      debugPrint('ENTRADA TYPE: ${inputTensor.type}');
      debugPrint('ENTRADA PARAMS: ${inputTensor.params}');

      debugPrint('SALIDA SHAPE: $outputShape');
      debugPrint('SALIDA TYPE: ${outputTensor.type}');
      debugPrint('SALIDA PARAMS: ${outputTensor.params}');

      // Esta versión procesa entrada NCHW.
      if (inputShape.toString() != '[1, 3, 640, 640]') {
        throw Exception(
          'Entrada incompatible: $inputShape. '
          'Esta implementación espera [1, 3, 640, 640].',
        );
      }

      // Esta versión procesa salida YOLOv8:
      // 4 coordenadas + 10 clases.
      if (outputShape.toString() != '[1, 14, 8400]') {
        throw Exception(
          'Salida incompatible: $outputShape. '
          'Se esperaba [1, 14, 8400].',
        );
      }

      // Esta implementación utiliza tensores float32.
      if (!inputTensor.type.toString().toLowerCase().contains('float32')) {
        throw Exception(
          'El tipo de entrada no es float32: ${inputTensor.type}. '
          'Se necesita adaptar la cuantización.',
        );
      }

      if (!outputTensor.type.toString().toLowerCase().contains('float32')) {
        throw Exception(
          'El tipo de salida no es float32: ${outputTensor.type}. '
          'Se necesita adaptar la cuantización.',
        );
      }

      debugPrint('MODELO COMPATIBLE CON ESTA IMPLEMENTACIÓN');
      debugPrint('========================================');
    } catch (e, stackTrace) {
      debugPrint('ERROR AL CARGAR MODELO: $e');
      debugPrint('$stackTrace');

      _interpreter?.close();
      _interpreter = null;

      rethrow;
    }
  }

  // =====================================================
  // CREAR BUFFER DE SALIDA
  // =====================================================

  dynamic _createBuffer(List<int> shape) {
    if (shape.isEmpty) return 0.0;

    return List.generate(
      shape.first,
      (_) => _createBuffer(shape.sublist(1)),
    );
  }

  // =====================================================
  // CONVERTIR CÁMARA A RGB
  // =====================================================

  img.Image _convertCameraImage(CameraImage cameraImage) {
    final width = cameraImage.width;
    final height = cameraImage.height;

    final result = img.Image(
      width: width,
      height: height,
    );

    if (cameraImage.format.group == ImageFormatGroup.yuv420) {
      if (cameraImage.planes.length < 3) {
        throw Exception('La cámara no proporciona los tres planos YUV420');
      }

      final yPlane = cameraImage.planes[0];
      final uPlane = cameraImage.planes[1];
      final vPlane = cameraImage.planes[2];

      final yPixelStride = yPlane.bytesPerPixel ?? 1;
      final uPixelStride = uPlane.bytesPerPixel ?? 1;
      final vPixelStride = vPlane.bytesPerPixel ?? 1;

      for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) {
          final yIndex = y * yPlane.bytesPerRow + x * yPixelStride;

          final uIndex =
              (y ~/ 2) * uPlane.bytesPerRow + (x ~/ 2) * uPixelStride;

          final vIndex =
              (y ~/ 2) * vPlane.bytesPerRow + (x ~/ 2) * vPixelStride;

          if (yIndex >= yPlane.bytes.length ||
              uIndex >= uPlane.bytes.length ||
              vIndex >= vPlane.bytes.length) {
            continue;
          }

          final yp = yPlane.bytes[yIndex].toDouble();
          final up = uPlane.bytes[uIndex].toDouble() - 128;
          final vp = vPlane.bytes[vIndex].toDouble() - 128;

          final r = (yp + 1.402 * vp).round().clamp(0, 255);
          final g = (yp - 0.344136 * up - 0.714136 * vp).round().clamp(0, 255);
          final b = (yp + 1.772 * up).round().clamp(0, 255);

          result.setPixelRgb(x, y, r, g, b);
        }
      }
    } else if (cameraImage.format.group == ImageFormatGroup.bgra8888) {
      final plane = cameraImage.planes[0];
      final bytes = plane.bytes;

      for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) {
          final index = y * plane.bytesPerRow + x * 4;

          if (index + 3 >= bytes.length) continue;

          result.setPixelRgb(
            x,
            y,
            bytes[index + 2],
            bytes[index + 1],
            bytes[index],
          );
        }
      }
    } else {
      throw UnsupportedError(
        'Formato de cámara no compatible: ${cameraImage.format.group}',
      );
    }

    return result;
  }

  // =====================================================
  // AJUSTAR IMAGEN A 640 X 640
  // =====================================================

  img.Image _letterbox(
    img.Image original,
    double scale,
    int padX,
    int padY,
  ) {
    final resizedWidth = (original.width * scale).round();
    final resizedHeight = (original.height * scale).round();

    final resized = img.copyResize(
      original,
      width: resizedWidth,
      height: resizedHeight,
    );

    final canvas = img.Image(
      width: inputSize,
      height: inputSize,
    );

    img.fill(
      canvas,
      color: img.ColorRgb8(114, 114, 114),
    );

    img.compositeImage(
      canvas,
      resized,
      dstX: padX,
      dstY: padY,
    );

    return canvas;
  }

  // =====================================================
  // PREPARAR ENTRADA NCHW
  // =====================================================

  List<List<List<List<double>>>> _prepareInput(
    img.Image image,
  ) {
    return [
      List.generate(3, (channel) {
        return List.generate(inputSize, (y) {
          return List.generate(inputSize, (x) {
            final pixel = image.getPixel(x, y);

            if (channel == 0) {
              return pixel.r.toDouble() / 255.0;
            }

            if (channel == 1) {
              return pixel.g.toDouble() / 255.0;
            }

            return pixel.b.toDouble() / 255.0;
          });
        });
      }),
    ];
  }

  // =====================================================
  // CALCULAR INTERSECCIÓN SOBRE UNIÓN
  // =====================================================

  double _calculateIoU(
    DetectionResult a,
    DetectionResult b,
  ) {
    final left = math.max(a.left, b.left);
    final top = math.max(a.top, b.top);
    final right = math.min(a.right, b.right);
    final bottom = math.min(a.bottom, b.bottom);

    final intersectionWidth = math.max(0.0, right - left);
    final intersectionHeight = math.max(0.0, bottom - top);

    final intersection = intersectionWidth * intersectionHeight;

    final areaA = (a.right - a.left) * (a.bottom - a.top);

    final areaB = (b.right - b.left) * (b.bottom - b.top);

    final union = areaA + areaB - intersection;

    if (union <= 0) return 0;

    return intersection / union;
  }

  // =====================================================
  // ELIMINAR DETECCIONES DUPLICADAS
  // =====================================================

  List<DetectionResult> _applyNms(
    List<DetectionResult> detections,
  ) {
    detections.sort(
      (a, b) => b.confidence.compareTo(a.confidence),
    );

    final selected = <DetectionResult>[];

    for (final detection in detections) {
      bool shouldKeep = true;

      for (final previous in selected) {
        if (detection.label == previous.label &&
            _calculateIoU(detection, previous) > nmsThreshold) {
          shouldKeep = false;
          break;
        }
      }

      if (shouldKeep) {
        selected.add(detection);
      }

      if (selected.length >= maxDetections) {
        break;
      }
    }

    return selected;
  }

  // =====================================================
  // DETECTAR BILLETES Y MONEDAS
  // =====================================================

  Future<List<DetectionResult>> detect(
    CameraImage cameraImage,
  ) async {
    if (_interpreter == null) {
      debugPrint('ERROR: EL MODELO NO ESTÁ CARGADO');
      return [];
    }

    try {
      // 1. Convertir imagen de cámara.
      final original = _convertCameraImage(cameraImage);

      // 2. Calcular escala.
      final scale = math.min(
        inputSize / original.width,
        inputSize / original.height,
      );

      final resizedWidth = (original.width * scale).round();
      final resizedHeight = (original.height * scale).round();

      final padX = (inputSize - resizedWidth) ~/ 2;
      final padY = (inputSize - resizedHeight) ~/ 2;

      // 3. Aplicar letterbox.
      final preparedImage = _letterbox(
        original,
        scale,
        padX,
        padY,
      );

      // 4. Preparar tensor de entrada.
      final input = _prepareInput(preparedImage);

      // 5. Ejecutar modelo.
      final outputShape = _interpreter!.getOutputTensor(0).shape;

      final output = _createBuffer(outputShape);

      _interpreter!.run(input, output);

      // 6. Leer predicciones.
      //
      // [1, 14, 8400]
      // 0: centro X
      // 1: centro Y
      // 2: ancho
      // 3: alto
      // 4-13: puntuaciones de clases.

      final predictions = output[0];

      final numberOfPredictions = outputShape[2];
      final numberOfClasses = Denominations.labels.length;

      final results = <DetectionResult>[];

      int passedThreshold = 0;
      int invalidBoxes = 0;

      double globalBestConfidence = 0;
      int globalBestClass = -1;
      int globalBestIndex = -1;

      // 7. Recorrer todas las predicciones.
      for (int i = 0; i < numberOfPredictions; i++) {
        double bestConfidence = 0;
        int bestClass = -1;

        // Buscar la clase con mayor puntuación.
        for (int c = 0; c < numberOfClasses; c++) {
          final confidence = (predictions[4 + c][i] as num).toDouble();

          if (!confidence.isFinite) continue;

          if (confidence > bestConfidence) {
            bestConfidence = confidence;
            bestClass = c;
          }
        }

        // Mejor predicción global.
        if (bestConfidence > globalBestConfidence) {
          globalBestConfidence = bestConfidence;
          globalBestClass = bestClass;
          globalBestIndex = i;
        }

        // Filtrar por confianza.
        if (bestConfidence < confidenceThreshold || bestClass < 0) {
          continue;
        }

        passedThreshold++;

        // 8. Leer coordenadas.
        double centerX = (predictions[0][i] as num).toDouble();

        double centerY = (predictions[1][i] as num).toDouble();

        double boxWidth = (predictions[2][i] as num).toDouble();

        double boxHeight = (predictions[3][i] as num).toDouble();

        if (!centerX.isFinite ||
            !centerY.isFinite ||
            !boxWidth.isFinite ||
            !boxHeight.isFinite ||
            boxWidth <= 0 ||
            boxHeight <= 0) {
          invalidBoxes++;
          continue;
        }

        // 9. Diagnosticar las primeras cajas.
        if (passedThreshold <= 5) {
          debugPrint('========== CAJA YOLO ==========');
          debugPrint('ÍNDICE: $i');
          debugPrint('CLASE: $bestClass');
          debugPrint(
            'ETIQUETA: ${Denominations.labels[bestClass]}',
          );
          debugPrint('CONFIANZA: $bestConfidence');
          debugPrint('X: $centerX');
          debugPrint('Y: $centerY');
          debugPrint('ANCHO: $boxWidth');
          debugPrint('ALTO: $boxHeight');
          debugPrint('================================');
        }

        // 10. Detectar coordenadas normalizadas.
        //
        // Si las cuatro coordenadas están en un rango
        // pequeño, se interpreta que están entre 0 y 1.
        //
        // De lo contrario, se consideran píxeles de 640.

        final normalizedCoordinates = centerX.abs() <= 1.5 &&
            centerY.abs() <= 1.5 &&
            boxWidth <= 1.5 &&
            boxHeight <= 1.5;

        if (normalizedCoordinates) {
          centerX *= inputSize;
          centerY *= inputSize;
          boxWidth *= inputSize;
          boxHeight *= inputSize;
        }

        // 11. Convertir centro a esquinas.
        final left = centerX - boxWidth / 2;
        final top = centerY - boxHeight / 2;
        final right = centerX + boxWidth / 2;
        final bottom = centerY + boxHeight / 2;

        // 12. Deshacer letterbox.
        final originalLeft = ((left - padX) / scale)
            .clamp(0.0, original.width.toDouble())
            .toDouble();

        final originalTop = ((top - padY) / scale)
            .clamp(0.0, original.height.toDouble())
            .toDouble();

        final originalRight = ((right - padX) / scale)
            .clamp(0.0, original.width.toDouble())
            .toDouble();

        final originalBottom = ((bottom - padY) / scale)
            .clamp(0.0, original.height.toDouble())
            .toDouble();

        // 13. Validar dimensiones.
        if (originalRight <= originalLeft || originalBottom <= originalTop) {
          invalidBoxes++;
          continue;
        }

        // 14. Crear detección normalizada.
        results.add(
          DetectionResult(
            label: Denominations.labels[bestClass],
            confidence: bestConfidence,
            left: originalLeft / original.width,
            top: originalTop / original.height,
            right: originalRight / original.width,
            bottom: originalBottom / original.height,
          ),
        );
      }

      // 15. Diagnóstico de predicciones.
      debugPrint('========== DIAGNÓSTICO YOLO ==========');
      debugPrint('MEJOR CONFIANZA: $globalBestConfidence');
      debugPrint('MEJOR CLASE: $globalBestClass');
      debugPrint('ÍNDICE: $globalBestIndex');
      debugPrint('PREDICCIONES: $numberOfPredictions');
      debugPrint('SUPERAN UMBRAL: $passedThreshold');
      debugPrint('CAJAS INVÁLIDAS: $invalidBoxes');
      debugPrint('CAJAS ANTES DE NMS: ${results.length}');
      debugPrint('======================================');

      // 16. Eliminar duplicados.
      final finalResults = _applyNms(results);

      debugPrint(
        'DETECCIONES FINALES: ${finalResults.length}',
      );

      return finalResults;
    } catch (e, stackTrace) {
      debugPrint('ERROR DE INFERENCIA: $e');
      debugPrint('$stackTrace');

      return [];
    }
  }

  // =====================================================
  // LIBERAR MODELO
  // =====================================================

  void dispose() {
    _interpreter?.close();
    _interpreter = null;
  }
}
