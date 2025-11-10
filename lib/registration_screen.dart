import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:hive/hive.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import 'core/hive_boxes.dart';
import 'models/person.dart';

class RegistrationScreen extends StatefulWidget {
  const RegistrationScreen({super.key});

  @override
  State<RegistrationScreen> createState() => _HomePageState();
}

class _HomePageState extends State<RegistrationScreen> {
  late final ImagePicker _imagePicker;
  File? _imageFile;
  late final FaceDetector _faceDetector;
  final List<Face> _faces = [];
  ui.Image? _previewImage;
  img.Image? _croppedFace;
  bool _isProcessing = false;

  @override
  void initState() {
    super.initState();
    _imagePicker = ImagePicker();
    final options = FaceDetectorOptions(
      enableClassification: true,
      enableLandmarks: false,
      enableTracking: false,
      performanceMode: FaceDetectorMode.fast,
    );
    _faceDetector = FaceDetector(options: options);
  }

  @override
  void dispose() {
    _faceDetector.close();
    super.dispose();
  }

  Future<void> _captureFace() async {
    if (_isProcessing) return;
    final pickedFile = await _imagePicker.pickImage(
      source: ImageSource.camera,
      preferredCameraDevice: CameraDevice.front,
      imageQuality: 70,
      maxWidth: 1280,
    );
    if (pickedFile == null) return;

    setState(() {
      _imageFile = File(pickedFile.path);
      _previewImage = null;
      _croppedFace = null;
      _faces.clear();
    });

    await _doFaceDetection();
  }

  Future<void> _doFaceDetection() async {
    if (_imageFile == null || !mounted) return;

    setState(() => _isProcessing = true);

    try {
      _imageFile = await _removeRotation(_imageFile!);

      final inputImage = InputImage.fromFile(_imageFile!);
      final detectedFaces = await _faceDetector.processImage(inputImage);

      if (detectedFaces.isEmpty) {
        _resetCapture();
        _showSnack('No faces detected. Please try again.', isError: true);
        return;
      }

      final bytes = await _imageFile!.readAsBytes();
      final fullImage = img.decodeImage(bytes);
      if (fullImage == null) {
        _resetCapture();
        _showSnack('Unable to process the captured image.', isError: true);
        return;
      }

      final firstFace = detectedFaces.first;
      final cropped = _cropFace(fullImage, firstFace.boundingBox);
      if (cropped == null) {
        _resetCapture();
        _showSnack('Could not isolate the detected face.', isError: true);
        return;
      }

      _croppedFace = cropped;
      _faces
        ..clear()
        ..addAll(detectedFaces);

      await _populatePreview();
      if (!mounted) return;
      await _promptRegistration();
    } catch (e) {
      _showSnack('Failed to process image: $e', isError: true);
    } finally {
      if (mounted) {
        setState(() => _isProcessing = false);
      }
    }
  }

  Future<void> _populatePreview() async {
    if (_imageFile == null) return;
    final bytes = await _imageFile!.readAsBytes();
    final decoded = await _decodeToUiImage(bytes);
    if (!mounted) return;
    setState(() {
      _previewImage = decoded;
    });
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
      0,
      math.max(left, source.width),
    );
    final int bottom = boundingBox.bottom.ceil().clamp(
      0,
      math.max(top, source.height),
    );
    final int width = math.max(0, right - left);
    final int height = math.max(0, bottom - top);
    if (width == 0 || height == 0) {
      return null;
    }
    return img.copyCrop(source, x: left, y: top, width: width, height: height);
  }

  Future<void> _promptRegistration() async {
    final face = _croppedFace;
    if (face == null || !mounted) return;

    final faceBytes = Uint8List.fromList(img.encodeJpg(face));
    final details = await _collectPersonDetails(faceBytes);
    if (details == null) {
      return;
    }

    try {
      await _saveRegistration(
        name: details['name']!,
        username: details['username']!,
        faceBytes: faceBytes,
      );
      _showSnack('Registered ${details['name']} successfully.');
      _resetCapture();
    } catch (error) {
      final message = error is StateError ? error.message : '$error';
      _showSnack('Failed to save registration: $message', isError: true);
    }
  }

  Future<Map<String, String>?> _collectPersonDetails(
    Uint8List faceBytes,
  ) async {
    final nameController = TextEditingController();
    final usernameController = TextEditingController();
    String? errorMessage;

    final result = await showDialog<Map<String, String>>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setStateDialog) {
            return AlertDialog(
              title: const Text('Register Face'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.memory(
                        faceBytes,
                        width: 120,
                        height: 120,
                        fit: BoxFit.cover,
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: nameController,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(labelText: 'Name'),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: usernameController,
                      decoration: const InputDecoration(labelText: 'Username'),
                    ),
                    if (errorMessage != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        errorMessage!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    Navigator.of(dialogContext).pop();
                  },
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: () {
                    final name = nameController.text.trim();
                    final username = usernameController.text.trim();

                    if (name.isEmpty || username.isEmpty) {
                      setStateDialog(() {
                        errorMessage = 'Name and username are required.';
                      });
                      return;
                    }

                    final personsBox = Hive.box<Person>(personsBoxName);
                    if (personsBox.containsKey(username)) {
                      setStateDialog(() {
                        errorMessage =
                            'Username already exists. Choose another.';
                      });
                      return;
                    }

                    Navigator.of(
                      dialogContext,
                    ).pop({'name': name, 'username': username});
                  },
                  child: const Text('Save'),
                ),
              ],
            );
          },
        );
      },
    );

    return result;
  }

  Future<void> _saveRegistration({
    required String name,
    required String username,
    required Uint8List faceBytes,
  }) async {
    final personsBox = Hive.box<Person>(personsBoxName);
    final facesBox = Hive.box<Uint8List>(personFacesBoxName);

    if (personsBox.containsKey(username)) {
      throw StateError('Username already registered.');
    }

    await personsBox.put(username, Person(name: name, username: username));
    await facesBox.put(username, faceBytes);
  }

  void _resetCapture() {
    setState(() {
      _imageFile = null;
      _previewImage = null;
      _croppedFace = null;
      _faces.clear();
    });
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Colors.redAccent : null,
      ),
    );
  }

  Future<ui.Image> _decodeToUiImage(Uint8List bytes) {
    final completer = Completer<ui.Image>();
    ui.decodeImageFromList(
      bytes,
      completer.complete,
      // (Object error, StackTrace? stackTrace) {
      //   completer.completeError(error, stackTrace);
      // },
    );
    return completer.future;
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;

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
          child: SizedBox.expand(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                const Text(
                  "Face Registration",
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                    letterSpacing: 1.2,
                  ),
                ),
                const SizedBox(height: 30),

                // Face Preview
                Container(
                  width: MediaQuery.of(context).size.width / 1.15,
                  height: MediaQuery.of(context).size.width / 1.15,
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    gradient: const LinearGradient(
                      colors: [Color(0xFFffffff), Color(0xFFd4f7e6)],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withAlpha(75),
                        blurRadius: 15,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: _previewImage != null
                            ? FittedBox(
                                child: SizedBox(
                                  width: _previewImage!.width.toDouble(),
                                  height: _previewImage!.height.toDouble(),
                                  child: CustomPaint(
                                    painter: FacePainter(
                                      facesList: _faces,
                                      imageFile: _previewImage,
                                    ),
                                  ),
                                ),
                              )
                            : Image.asset(
                                "assets/images/logo.png",
                                fit: BoxFit.fill,
                              ),
                      ),
                      if (_isProcessing)
                        const CircularProgressIndicator(
                          valueColor: AlwaysStoppedAnimation<Color>(
                            Colors.teal,
                          ),
                        ),
                    ],
                  ),
                ),

                const SizedBox(height: 40),

                // Buttons
                _gradientButton(
                  icon: Icons.camera_alt,
                  label: "Capture Face",
                  onTap: _captureFace,
                  width: screenWidth * 0.75,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // Reusable beautiful button
  Widget _gradientButton({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    double width = 150,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: width,
        height: 50,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(30),
          gradient: const LinearGradient(
            colors: [Color(0xFFffffff), Color(0xFFc4f1e0)],
          ),
          boxShadow: const [
            BoxShadow(
              color: Colors.black26,
              blurRadius: 6,
              offset: Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: Colors.black87),
            const SizedBox(width: 8),
            Text(
              label,
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 16,
                color: Colors.black87,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class FacePainter extends CustomPainter {
  FacePainter({required this.facesList, required this.imageFile});

  final List<Face> facesList;
  final ui.Image? imageFile;

  @override
  void paint(Canvas canvas, Size size) {
    if (imageFile != null) {
      canvas.drawImage(imageFile!, Offset.zero, Paint());
    }

    final paint = Paint()
      ..color = Colors.red
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;

    for (Face face in facesList) {
      canvas.drawRect(face.boundingBox, paint);
    }
  }

  @override
  bool shouldRepaint(covariant FacePainter oldDelegate) => true;
}
