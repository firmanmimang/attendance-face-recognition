import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:image/image.dart' as img;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'core/hive_boxes.dart';
import 'models/attendance.dart';
import 'models/person.dart';
import 'core/time_sync_service.dart';

class RecognitionScreen extends StatefulWidget {
  const RecognitionScreen({super.key});

  @override
  State<RecognitionScreen> createState() => _RecognitionScreenState();
}

class _RecognitionScreenState extends State<RecognitionScreen>
    with WidgetsBindingObserver {
  late final FaceDetector _faceDetector;

  CameraController? _cameraController;
  bool _isCameraInitialized = false;
  bool _isProcessingFrame = false;
  bool _captureInProgress = false;
  bool _livenessValidated = false;
  bool _cameraMirrored = false;
  late final FlutterTts _tts;
  bool _ttsReady = false;
  Uint8List? _lastFrameSignature;
  DateTime? _lastTamperMessageTime;
  DateTime? _lastDetectionTime;
  int _staticFrameCounter = 0;

  static const int _frameSignatureLength = 96;
  static const int _staticFrameThreshold = 45;
  static const Duration _minDetectionInterval = Duration(milliseconds: 160);
  Rect? _relativeFaceRect;
  Rect? _previousBoundingBox;
  double? _previousEyeOpenness;
  DateTime? _lastBlinkTime;
  DateTime? _lastMovementTime;
  DateTime? _lastRecognitionTime;

  String _statusMessage = 'Initializing camera...';
  String? _recognizedName;
  String? _recognizedUsername;
  Uint8List? _recognizedFaceBytes;

  late final Box<Person> _personsBox;
  late final Box<Uint8List> _facesBox;
  late final Box<Attendance> _attendanceBox;
  late final ValueListenable<Box<Person>> _personsListenable;
  late final ValueListenable<Box<Uint8List>> _facesListenable;

  Map<String, List<double>> _knownEmbeddings = {};
  final Map<String, DateTime> _recentAttendance = {};

  int _sensorOrientation = 0;

  Future<void> _initializeTts() async {
    try {
      await _tts.setLanguage('en-US');
      await _tts.setSpeechRate(0.45);
      await _tts.setPitch(1.0);
      await _tts.setVolume(1.0);
      if (!mounted) return;
      setState(() {
        _ttsReady = true;
      });
    } catch (_) {
      _ttsReady = false;
    }
  }

  Future<void> _speakAttendance(String name) async {
    if (!_ttsReady) return;
    try {
      await _tts.stop();
      await _tts.speak('Attendance recorded for $name');
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _faceDetector = FaceDetector(
      options: FaceDetectorOptions(
        enableClassification: true,
        enableLandmarks: false,
        enableTracking: true,
        performanceMode: FaceDetectorMode.accurate,
      ),
    );
    _personsBox = Hive.box<Person>(personsBoxName);
    _facesBox = Hive.box<Uint8List>(personFacesBoxName);
    _attendanceBox = Hive.box<Attendance>(attendanceBoxName);

    _personsListenable = _personsBox.listenable();
    _facesListenable = _facesBox.listenable();
    _personsListenable.addListener(_rebuildKnownEmbeddings);
    _facesListenable.addListener(_rebuildKnownEmbeddings);
    _rebuildKnownEmbeddings();

    _tts = FlutterTts();
    Future.microtask(_initializeTts);

    Future.microtask(_initializeCamera);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);

    _personsListenable.removeListener(_rebuildKnownEmbeddings);
    _facesListenable.removeListener(_rebuildKnownEmbeddings);

    _cameraController?.stopImageStream();
    _cameraController?.dispose();

    unawaited(_tts.stop());
    unawaited(WakelockPlus.disable());
    _faceDetector.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) {
      return;
    }

    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      controller.stopImageStream();
      controller.dispose();
      _cameraController = null;
      _isCameraInitialized = false;
      unawaited(WakelockPlus.disable());
    } else if (state == AppLifecycleState.resumed) {
      Future.microtask(_initializeCamera);
    }
  }

  Future<void> _initializeCamera() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        _updateStatus('No camera found on this device.');
        return;
      }

      final frontCamera = cameras.firstWhere(
        (camera) => camera.lensDirection == CameraLensDirection.front,
        orElse: () => cameras.first,
      );
      _sensorOrientation = frontCamera.sensorOrientation;
      _cameraMirrored = frontCamera.lensDirection == CameraLensDirection.front;

      final controller = CameraController(
        frontCamera,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );

      await controller.initialize();
      await controller.startImageStream(_processCameraImage);
      await WakelockPlus.enable();

      if (!mounted) return;

      setState(() {
        _cameraController = controller;
        _isCameraInitialized = true;
        _statusMessage = 'Align your face and blink to verify liveness.';
      });
    } on CameraException catch (e) {
      _updateStatus('Camera error: ${e.description ?? e.code}');
    } catch (e) {
      _updateStatus('Failed to initialize camera: $e');
    }
  }

  void _rebuildKnownEmbeddings() {
    final Map<String, List<double>> embeddings = {};
    for (final dynamic key in _facesBox.keys) {
      if (key is! String) continue;
      final faceBytes = _facesBox.get(key);
      if (faceBytes == null) continue;
      final faceImage = img.decodeImage(faceBytes);
      if (faceImage == null) continue;
      embeddings[key] = _extractEmbedding(faceImage);
    }

    if (!mounted) return;
    setState(() {
      _knownEmbeddings = embeddings;
      if (_knownEmbeddings.isEmpty) {
        _statusMessage =
            'No registered faces yet. Please register before recognizing.';
      }
    });
  }

  Future<void> _processCameraImage(CameraImage image) async {
    if (!_isCameraInitialized ||
        _cameraController == null ||
        !_cameraController!.value.isInitialized ||
        _isProcessingFrame ||
        _captureInProgress) {
      return;
    }

    if (_knownEmbeddings.isEmpty) {
      return;
    }

    final now = DateTime.now();
    if (_lastRecognitionTime != null &&
        now.difference(_lastRecognitionTime!) < const Duration(seconds: 2)) {
      return;
    }
    if (_lastDetectionTime != null &&
        now.difference(_lastDetectionTime!) < _minDetectionInterval) {
      return;
    }

    _isProcessingFrame = true;

    try {
      if (_detectTampering(image)) {
        _relativeFaceRect = null;
        _livenessValidated = false;
        return;
      }
      final rotation =
          InputImageRotationValue.fromRawValue(_sensorOrientation) ??
          InputImageRotation.rotation0deg;
      final bool isAndroid = Platform.isAndroid;
      final Uint8List bytes = isAndroid
          ? _convertYuv420ToNv21(image)
          : _concatenatePlanes(image.planes);
      final InputImageFormat format = isAndroid
          ? InputImageFormat.nv21
          : _resolveInputImageFormat(image);
      if (bytes.isEmpty) {
        _isProcessingFrame = false;
        return;
      }
      final inputImage = InputImage.fromBytes(
        bytes: bytes,
        metadata: InputImageMetadata(
          size: Size(image.width.toDouble(), image.height.toDouble()),
          rotation: rotation,
          format: format,
          bytesPerRow: isAndroid
              ? image.width
              : (image.planes.isNotEmpty ? image.planes.first.bytesPerRow : 0),
        ),
      );

      _lastDetectionTime = DateTime.now();
      final faces = await _faceDetector.processImage(inputImage);

      if (faces.isEmpty) {
        _relativeFaceRect = null;
        if (!_captureInProgress && !_livenessValidated) {
          _updateStatus('No face detected. Align your face with the frame.');
        }
        return;
      }

      final face = faces.first;
      final Size imageSize = Size(
        image.width.toDouble(),
        image.height.toDouble(),
      );

      final Rect rect = face.boundingBox;
      final bool rotates90 =
          rotation == InputImageRotation.rotation90deg ||
          rotation == InputImageRotation.rotation270deg;
      final double normalizedWidth = rotates90
          ? imageSize.height
          : imageSize.width;
      final double normalizedHeight = rotates90
          ? imageSize.width
          : imageSize.height;
      if (normalizedWidth == 0 || normalizedHeight == 0) {
        _relativeFaceRect = null;
      } else {
        final Rect normalized = Rect.fromLTRB(
          (rect.left / normalizedWidth).clamp(0.0, 1.0),
          (rect.top / normalizedHeight).clamp(0.0, 1.0),
          (rect.right / normalizedWidth).clamp(0.0, 1.0),
          (rect.bottom / normalizedHeight).clamp(0.0, 1.0),
        );
        _relativeFaceRect = normalized;
      }

      if (!mounted) {
        return;
      }

      setState(() {});

      final bool livenessOk = _evaluateLiveness(
        face,
        imageSize.width,
        imageSize.height,
      );

      if (livenessOk && !_captureInProgress) {
        _livenessValidated = true;
        await _captureAndRecognize();
      }
    } catch (e) {
      _updateStatus('Face detection failed: $e');
    } finally {
      _isProcessingFrame = false;
    }
  }

  bool _evaluateLiveness(Face face, double imageWidth, double imageHeight) {
    final now = DateTime.now();

    final double leftEye = face.leftEyeOpenProbability ?? 0;
    final double rightEye = face.rightEyeOpenProbability ?? 0;
    final double avgEye = (leftEye + rightEye) / 2;

    if (_previousEyeOpenness != null &&
        _previousEyeOpenness! > 0.6 &&
        avgEye < 0.3) {
      _lastBlinkTime = now;
    }

    final Rect currentRect = face.boundingBox;
    if (_previousBoundingBox != null) {
      final dx = (currentRect.center.dx - _previousBoundingBox!.center.dx)
          .abs();
      final dy = (currentRect.center.dy - _previousBoundingBox!.center.dy)
          .abs();
      final movement =
          math.sqrt(math.pow(dx, 2) + math.pow(dy, 2)) /
          math.sqrt(math.pow(imageWidth, 2) + math.pow(imageHeight, 2));
      final sizeChange =
          (currentRect.width - _previousBoundingBox!.width).abs() / imageWidth;
      if (movement > 0.015 || sizeChange > 0.015) {
        _lastMovementTime = now;
      }
    } else {
      _lastMovementTime = now;
    }
    _previousBoundingBox = currentRect;
    _previousEyeOpenness = avgEye;

    final bool blinkRecent =
        _lastBlinkTime != null &&
        now.difference(_lastBlinkTime!) < const Duration(seconds: 5);
    final bool movementRecent =
        _lastMovementTime != null &&
        now.difference(_lastMovementTime!) < const Duration(seconds: 3);
    final bool facingCamera =
        (face.headEulerAngleY?.abs() ?? 0) < 18 &&
        (face.headEulerAngleZ?.abs() ?? 0) < 18;

    if (blinkRecent && movementRecent && facingCamera) {
      _updateStatus('Liveness confirmed. Hold steady...');
      return true;
    }

    if (!blinkRecent) {
      _updateStatus('Blink deliberately to verify liveness.');
    } else if (!movementRecent) {
      _updateStatus('Move slightly closer or change angle for liveness check.');
    } else if (!facingCamera) {
      _updateStatus('Look straight at the camera.');
    }

    return false;
  }

  Future<void> _captureAndRecognize() async {
    if (_captureInProgress || !_livenessValidated) return;

    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) {
      _updateStatus('Camera not ready.');
      return;
    }
    final Rect? relativeRectSnapshot = _relativeFaceRect;

    _captureInProgress = true;
    _updateStatus('Capturing image...');

    try {
      await controller.stopImageStream();
    } catch (_) {}

    try {
      final picture = await controller.takePicture();
      final file = File(picture.path);
      await _processCapturedFile(file, relativeRectSnapshot);
    } catch (e) {
      _updateStatus('Failed to capture image: $e');
    } finally {
      _lastRecognitionTime = DateTime.now();
      _livenessValidated = false;
      _previousEyeOpenness = null;
      _previousBoundingBox = null;
      _relativeFaceRect = null;

      if (controller.value.isInitialized) {
        try {
          await controller.startImageStream(_processCameraImage);
        } catch (_) {}
      }
      _captureInProgress = false;
    }
  }

  Future<void> _processCapturedFile(File file, Rect? relativeFaceRect) async {
    if (_knownEmbeddings.isEmpty) {
      _updateStatus('No registered faces available for comparison.');
      return;
    }

    final correctedFile = await _removeRotation(file);
    final bytes = await correctedFile.readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      _updateStatus('Unable to read captured image.');
      return;
    }

    img.Image? cropped;
    if (relativeFaceRect != null) {
      cropped = _cropRelativeFace(decoded, relativeFaceRect);
    }

    if (cropped == null) {
      final faces = await _faceDetector.processImage(
        InputImage.fromFile(correctedFile),
      );
      if (faces.isEmpty) {
        _updateStatus('Face no longer detected. Try again.');
        return;
      }

      final face = faces.first;
      cropped = _cropFace(decoded, face.boundingBox);
    }

    if (cropped == null) {
      _updateStatus('Failed to extract face region.');
      return;
    }

    final embedding = _extractEmbedding(cropped);
    final match = _identifyFace(embedding);

    if (match == null) {
      _recognizedName = null;
      _recognizedUsername = null;
      _recognizedFaceBytes = Uint8List.fromList(img.encodeJpg(cropped));
      _updateStatus(
        'Face not recognized. Please register before attempting recognition.',
      );
      return;
    }

    final person = _personsBox.get(match);
    _recognizedName = person?.name ?? match;
    _recognizedUsername = match;
    _recognizedFaceBytes = Uint8List.fromList(img.encodeJpg(cropped));

    final DateTime timestamp = await TimeSyncService.instance.now();
    if (_shouldRecordAttendance(match, timestamp)) {
      await _attendanceBox.add(
        Attendance(
          username: match,
          timestamp: timestamp,
          isPresent: true,
          isSynced: false,
        ),
      );
    }

    _updateStatus('Welcome ${_recognizedName!}. Attendance recorded.');
    unawaited(_speakAttendance(_recognizedName!));
  }

  bool _shouldRecordAttendance(String username, DateTime referenceTime) {
    final lastMarked = _recentAttendance[username];
    if (lastMarked != null &&
        referenceTime.difference(lastMarked) < const Duration(minutes: 1)) {
      return false;
    }
    _recentAttendance[username] = referenceTime;
    return true;
  }

  List<double> _extractEmbedding(img.Image face) {
    final resized = img.copyResize(
      face,
      width: 32,
      height: 32,
      interpolation: img.Interpolation.cubic,
    );
    final List<double> pixels = [];

    for (int y = 0; y < resized.height; y++) {
      for (int x = 0; x < resized.width; x++) {
        final pixel = resized.getPixel(x, y);
        final r = img.uint32ToRed(pixel.x);
        final g = img.uint32ToGreen(pixel.x);
        final b = img.uint32ToBlue(pixel.x);
        final gray = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0;
        pixels.add(gray);
      }
    }

    final mean = pixels.reduce((a, b) => a + b) / pixels.length;
    final variance =
        pixels.fold<double>(
          0,
          (sum, value) => sum + math.pow(value - mean, 2),
        ) /
        pixels.length;
    final std = math.sqrt(variance);

    if (std == 0) {
      return pixels.map((value) => value - mean).toList();
    }

    return pixels.map((value) => (value - mean) / std).toList();
  }

  String? _identifyFace(List<double> embedding) {
    String? bestMatch;
    double bestDistance = double.infinity;

    for (final entry in _knownEmbeddings.entries) {
      final stored = entry.value;
      if (stored.length != embedding.length) continue;

      double sum = 0;
      for (int i = 0; i < embedding.length; i++) {
        final diff = embedding[i] - stored[i];
        sum += diff * diff;
      }
      final distance = math.sqrt(sum / embedding.length);
      if (distance < bestDistance) {
        bestDistance = distance;
        bestMatch = entry.key;
      }
    }

    const double threshold = 0.38;
    if (bestMatch != null && bestDistance < threshold) {
      return bestMatch;
    }
    return null;
  }

  Uint8List _concatenatePlanes(List<Plane> planes) {
    final WriteBuffer buffer = WriteBuffer();
    for (final Plane plane in planes) {
      buffer.putUint8List(plane.bytes);
    }
    return buffer.done().buffer.asUint8List();
  }

  Uint8List _convertYuv420ToNv21(CameraImage image) {
    if (image.planes.length < 3) {
      return Uint8List(0);
    }

    final Plane planeY = image.planes[0];
    final Plane planeU = image.planes[1];
    final Plane planeV = image.planes[2];

    final int width = image.width;
    final int height = image.height;
    final int uvWidth = width ~/ 2;
    final int uvHeight = height ~/ 2;

    final Uint8List result = Uint8List(width * height + uvWidth * uvHeight * 2);
    int offset = 0;

    for (int row = 0; row < height; row++) {
      final int rowStart = row * planeY.bytesPerRow;
      final int remaining = planeY.bytes.length - rowStart;
      final int available = remaining >= width
          ? width
          : remaining <= 0
          ? 0
          : remaining;
      if (available > 0) {
        result.setRange(offset, offset + available, planeY.bytes, rowStart);
      }
      if (available < width) {
        // Pad remaining bytes with zeros if stride is shorter than width.
        for (int i = available; i < width; i++) {
          result[offset + i] = 0;
        }
      }
      offset += width;
    }

    final int uvRowStride = planeU.bytesPerRow;
    final int uvPixelStride = planeU.bytesPerPixel ?? 1;
    final int vRowStride = planeV.bytesPerRow;
    final int vPixelStride = planeV.bytesPerPixel ?? 1;

    for (int row = 0; row < uvHeight; row++) {
      final int uRowStart = row * uvRowStride;
      final int vRowStart = row * vRowStride;
      for (int col = 0; col < uvWidth; col++) {
        final int uIndex = uRowStart + col * uvPixelStride;
        final int vIndex = vRowStart + col * vPixelStride;
        if (vIndex < planeV.bytes.length && uIndex < planeU.bytes.length) {
          result[offset++] = planeV.bytes[vIndex];
          result[offset++] = planeU.bytes[uIndex];
        }
      }
    }

    return result;
  }

  InputImageFormat _resolveInputImageFormat(CameraImage image) {
    final dynamic rawFormat = image.format.raw;
    if (rawFormat is int) {
      final InputImageFormat? format = InputImageFormatValue.fromRawValue(
        rawFormat,
      );
      if (format != null) {
        return format;
      }
    }

    switch (image.format.group) {
      case ImageFormatGroup.yuv420:
        return Platform.isIOS
            ? InputImageFormat.yuv420
            : InputImageFormat.yuv_420_888;
      case ImageFormatGroup.bgra8888:
        return InputImageFormat.bgra8888;
      default:
        return Platform.isIOS
            ? InputImageFormat.bgra8888
            : InputImageFormat.nv21;
    }
  }

  bool _detectTampering(CameraImage image) {
    if (image.planes.isEmpty) return false;

    final Uint8List signature = _buildFrameSignature(image.planes.first.bytes);
    if (signature.isEmpty) {
      return false;
    }

    double diff = double.infinity;
    if (_lastFrameSignature != null) {
      diff = _signatureDifference(signature, _lastFrameSignature!);
    }
    _lastFrameSignature = signature;

    if (diff < 0.7) {
      _staticFrameCounter++;
    } else {
      _staticFrameCounter = 0;
    }

    if (_staticFrameCounter >= _staticFrameThreshold) {
      final now = DateTime.now();
      if (_lastTamperMessageTime == null ||
          now.difference(_lastTamperMessageTime!) >
              const Duration(seconds: 2)) {
        _lastTamperMessageTime = now;
        _updateStatus(
          'Potential spoof detected. Ensure a live face is in front of the camera.',
        );
      }
      return true;
    }
    return false;
  }

  Uint8List _buildFrameSignature(Uint8List luminancePlane) {
    if (luminancePlane.isEmpty) return Uint8List(0);
    final int stride = math.max(
      1,
      luminancePlane.length ~/ _frameSignatureLength,
    );
    final Uint8List signature = Uint8List(_frameSignatureLength);
    int sigIndex = 0;
    for (
      int i = 0;
      i < luminancePlane.length && sigIndex < signature.length;
      i += stride
    ) {
      signature[sigIndex++] = luminancePlane[i];
    }
    if (sigIndex < signature.length) {
      return signature.sublist(0, sigIndex);
    }
    return signature;
  }

  double _signatureDifference(Uint8List current, Uint8List previous) {
    final int len = math.min(current.length, previous.length);
    if (len == 0) return double.infinity;
    double sum = 0;
    for (int i = 0; i < len; i++) {
      sum += (current[i] - previous[i]).abs();
    }
    return sum / len;
  }

  Future<File> _removeRotation(File inputImage) async {
    final capturedImage = img.decodeImage(await inputImage.readAsBytes());
    if (capturedImage == null) {
      return inputImage;
    }
    final orientedImage = img.bakeOrientation(capturedImage);
    final orientedBytes = img.encodeJpg(orientedImage);
    await inputImage.writeAsBytes(orientedBytes, flush: true);
    return inputImage;
  }

  img.Image? _cropRelativeFace(img.Image source, Rect relativeRect) {
    if (relativeRect.width <= 0 || relativeRect.height <= 0) {
      return null;
    }
    final Rect expanded = Rect.fromCenter(
      center: relativeRect.center,
      width: (relativeRect.width * 1.2).clamp(0.05, 1.0),
      height: (relativeRect.height * 1.2).clamp(0.05, 1.0),
    );
    final Rect absolute = Rect.fromLTRB(
      (expanded.left * source.width).clamp(0.0, source.width.toDouble()),
      (expanded.top * source.height).clamp(0.0, source.height.toDouble()),
      (expanded.right * source.width).clamp(0.0, source.width.toDouble()),
      (expanded.bottom * source.height).clamp(0.0, source.height.toDouble()),
    );
    return _cropFace(source, absolute);
  }

  img.Image? _cropFace(img.Image source, Rect boundingBox) {
    final int left = boundingBox.left.floor().clamp(
      0,
      math.max(0, source.width - 1),
    );
    final int top = boundingBox.top.floor().clamp(
      0,
      math.max(0, source.height - 1),
    );
    final int right = boundingBox.right.ceil().clamp(
      left,
      math.max(left, source.width),
    );
    final int bottom = boundingBox.bottom.ceil().clamp(
      top,
      math.max(top, source.height),
    );
    final int width = math.max(0, right - left);
    final int height = math.max(0, bottom - top);
    if (width == 0 || height == 0) {
      return null;
    }
    return img.copyCrop(source, x: left, y: top, width: width, height: height);
  }

  void _resetRecognition() {
    if (!mounted) return;
    setState(() {
      _recognizedName = null;
      _recognizedUsername = null;
      _recognizedFaceBytes = null;
      _statusMessage = 'Align your face and blink to verify liveness.';
      _livenessValidated = false;
      _previousEyeOpenness = null;
      _previousBoundingBox = null;
      _relativeFaceRect = null;
      _lastBlinkTime = null;
      _lastMovementTime = null;
      _lastRecognitionTime = null;
    });
  }

  void _updateStatus(String message) {
    if (!mounted) return;
    if (_statusMessage == message) return;
    setState(() {
      _statusMessage = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF1f4037), Color(0xFF99f2c8)],
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                const SizedBox(height: 16),
                const Text(
                  'Live Face Recognition',
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                    letterSpacing: 1.2,
                  ),
                ),
                const SizedBox(height: 16),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(24),
                    child: Container(
                      color: Colors.black,
                      child: _buildCameraPreview(),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                _buildStatusCard(),
                const SizedBox(height: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCameraPreview() {
    final controller = _cameraController;
    if (!_isCameraInitialized ||
        controller == null ||
        !controller.value.isInitialized) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.white),
      );
    }

    final Widget overlay = _relativeFaceRect != null
        ? SizedBox.expand(
            child: CustomPaint(
              painter: _FaceOverlayPainter(
                faceRect: _relativeFaceRect!,
                flipHorizontal: _cameraMirrored,
                label: _recognizedName ?? 'Detecting...',
              ),
            ),
          )
        : const SizedBox.shrink();

    final DeviceOrientation orientation =
        controller.value.previewPauseOrientation ??
        controller.value.lockedCaptureOrientation ??
        controller.value.deviceOrientation;
    final bool isLandscape =
        orientation == DeviceOrientation.landscapeLeft ||
        orientation == DeviceOrientation.landscapeRight;

    double previewAspectRatio = controller.value.aspectRatio;
    if (previewAspectRatio == 0) {
      previewAspectRatio = 1.0;
    } else if (!isLandscape) {
      previewAspectRatio = 1 / previewAspectRatio;
    }

    return Stack(
      children: [
        Center(
          child: AspectRatio(
            aspectRatio: previewAspectRatio,
            child: CameraPreview(controller, child: overlay),
          ),
        ),
        Align(
          alignment: Alignment.topCenter,
          child: Container(
            margin: const EdgeInsets.all(16),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.black54,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              _statusMessage,
              style: const TextStyle(color: Colors.white),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStatusCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.95),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.15),
            blurRadius: 18,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Status',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Text(
            _statusMessage,
            style: const TextStyle(fontSize: 16, color: Colors.black87),
          ),
          const SizedBox(height: 16),
          if (_recognizedName != null) ...[
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: _recognizedFaceBytes != null
                      ? Image.memory(
                          _recognizedFaceBytes!,
                          width: 72,
                          height: 72,
                          fit: BoxFit.cover,
                        )
                      : Container(
                          width: 72,
                          height: 72,
                          color: Colors.grey.shade300,
                          alignment: Alignment.center,
                          child: const Icon(Icons.person, size: 36),
                        ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _recognizedName!,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (_recognizedUsername != null)
                        Text(
                          '@$_recognizedUsername',
                          style: TextStyle(color: Colors.grey.shade700),
                        ),
                      const SizedBox(height: 6),
                      Text(
                        'Attendance marked • ${DateTime.now().toLocal().toString().substring(11, 16)}',
                        style: TextStyle(
                          color: Colors.teal.shade700,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
          ],
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.teal,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: _resetRecognition,
                  icon: const Icon(Icons.refresh),
                  label: const Text(
                    'Reset',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FaceOverlayPainter extends CustomPainter {
  _FaceOverlayPainter({
    required this.faceRect,
    required this.flipHorizontal,
    this.label,
  });

  final Rect faceRect;
  final bool flipHorizontal;
  final String? label;

  @override
  void paint(Canvas canvas, Size size) {
    Rect rect = Rect.fromLTRB(
      faceRect.left * size.width,
      faceRect.top * size.height,
      faceRect.right * size.width,
      faceRect.bottom * size.height,
    );

    rect = Rect.fromLTRB(
      rect.left.clamp(0.0, size.width),
      rect.top.clamp(0.0, size.height),
      rect.right.clamp(0.0, size.width),
      rect.bottom.clamp(0.0, size.height),
    );

    if (flipHorizontal) {
      rect = Rect.fromLTRB(
        size.width - rect.right,
        rect.top,
        size.width - rect.left,
        rect.bottom,
      );
    }

    final paint = Paint()
      ..color = Colors.lightGreenAccent.withOpacity(0.8)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;

    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(16)),
      paint,
    );

    if (label != null) {
      final textStyle = const TextStyle(
        color: Colors.white,
        fontSize: 16,
        fontWeight: FontWeight.bold,
      );
      final textSpan = TextSpan(text: label, style: textStyle);
      final textPainter = TextPainter(
        text: textSpan,
        textAlign: TextAlign.left,
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: size.width);

      final double padding = 8;
      final double labelHeight = textPainter.height + padding;
      final double labelWidth = textPainter.width + padding * 2;
      final double labelLeft = rect.left;
      final double labelTop = math.max(0, rect.top - labelHeight - 4);

      final Rect backgroundRect = Rect.fromLTWH(
        labelLeft,
        labelTop,
        labelWidth.clamp(0, size.width - labelLeft),
        labelHeight,
      );

      final Paint backgroundPaint = Paint()
        ..color = Colors.black.withOpacity(0.6);

      canvas.drawRRect(
        RRect.fromRectAndRadius(backgroundRect, const Radius.circular(12)),
        backgroundPaint,
      );

      textPainter.paint(
        canvas,
        Offset(backgroundRect.left + padding, backgroundRect.top + padding / 2),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _FaceOverlayPainter oldDelegate) {
    return oldDelegate.faceRect != faceRect ||
        oldDelegate.flipHorizontal != flipHorizontal ||
        oldDelegate.label != label;
  }
}
