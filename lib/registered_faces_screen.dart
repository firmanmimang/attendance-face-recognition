import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import 'core/hive_boxes.dart';
import 'models/attendance.dart';
import 'models/person.dart';

class RegisteredFacesScreen extends StatefulWidget {
  const RegisteredFacesScreen({super.key});

  @override
  State<RegisteredFacesScreen> createState() => _RegisteredFacesScreenState();
}

class _RegisteredFacesScreenState extends State<RegisteredFacesScreen> {
  late final ImagePicker _imagePicker;
  late final FaceDetector _faceDetector;

  @override
  void initState() {
    super.initState();
    _imagePicker = ImagePicker();
    _faceDetector = FaceDetector(
      options: FaceDetectorOptions(enableClassification: true),
    );
  }

  @override
  void dispose() {
    _faceDetector.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final personsBox = Hive.box<Person>(personsBoxName);
    final facesBox = Hive.box<Uint8List>(personFacesBoxName);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Registered Faces'),
        backgroundColor: Colors.teal.shade400,
      ),
      body: ValueListenableBuilder<Box<Person>>(
        valueListenable: personsBox.listenable(),
        builder: (context, box, _) {
          if (box.isEmpty) {
            return const _EmptyState();
          }

          final entries = box.values.toList(growable: false);

          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: entries.length,
            separatorBuilder: (_, __) => const SizedBox(height: 12),
            itemBuilder: (context, index) {
              final person = entries[index];
              final faceBytes = facesBox.get(person.username);

              return _RegisteredPersonTile(
                person: person,
                faceBytes: faceBytes,
                onEdit: () => _editPerson(person),
                onDelete: () => _deletePerson(person),
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _editPerson(Person person) async {
    final personsBox = Hive.box<Person>(personsBoxName);
    final facesBox = Hive.box<Uint8List>(personFacesBoxName);

    final nameController = TextEditingController(text: person.name);
    final usernameController = TextEditingController(text: person.username);
    Uint8List? pendingFaceBytes = facesBox.get(person.username);

    Map<String, dynamic>? result;

    try {
      result = await showDialog<Map<String, dynamic>>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) {
          String? errorMessage;
          bool isProcessing = false;

          return StatefulBuilder(
            builder: (context, setStateDialog) {
              Future<void> handleUpdate(ImageSource source) async {
                setStateDialog(() {
                  isProcessing = true;
                  errorMessage = null;
                });
                try {
                  final bytes = await _captureFaceBytes(source);
                  if (bytes == null) {
                    setStateDialog(() {
                      errorMessage = 'No face detected. Try again.';
                    });
                  } else {
                    setStateDialog(() {
                      pendingFaceBytes = bytes;
                    });
                  }
                } catch (e) {
                  setStateDialog(() {
                    errorMessage = _friendlyError(e);
                  });
                } finally {
                  setStateDialog(() {
                    isProcessing = false;
                  });
                }
              }

              return AlertDialog(
                title: const Text('Edit Registered Face'),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: pendingFaceBytes != null
                            ? Image.memory(
                                pendingFaceBytes!,
                                width: 120,
                                height: 120,
                                fit: BoxFit.cover,
                              )
                            : Container(
                                width: 120,
                                height: 120,
                                color: Colors.grey.shade300,
                                alignment: Alignment.center,
                                child: const Icon(
                                  Icons.person_off,
                                  color: Colors.white70,
                                  size: 48,
                                ),
                              ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        children: [
                          OutlinedButton.icon(
                            icon: const Icon(Icons.image),
                            label: const Text('Gallery'),
                            onPressed: isProcessing
                                ? null
                                : () => handleUpdate(ImageSource.gallery),
                          ),
                          OutlinedButton.icon(
                            icon: const Icon(Icons.camera_alt),
                            label: const Text('Camera'),
                            onPressed: isProcessing
                                ? null
                                : () => handleUpdate(ImageSource.camera),
                          ),
                        ],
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
                        decoration: const InputDecoration(
                          labelText: 'Username',
                        ),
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
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  ElevatedButton(
                    onPressed: isProcessing
                        ? null
                        : () {
                            final name = nameController.text.trim();
                            final username = usernameController.text.trim();

                            if (name.isEmpty || username.isEmpty) {
                              setStateDialog(() {
                                errorMessage =
                                    'Name and username are required.';
                              });
                              return;
                            }

                            if (username != person.username &&
                                personsBox.containsKey(username)) {
                              setStateDialog(() {
                                errorMessage =
                                    'Username already exists. Choose another.';
                              });
                              return;
                            }

                            Navigator.of(context).pop({
                              'name': name,
                              'username': username,
                              'faceBytes': pendingFaceBytes,
                            });
                          },
                    child: const Text('Save'),
                  ),
                ],
              );
            },
          );
        },
      );
    } finally {
      nameController.dispose();
      usernameController.dispose();
    }

    if (result == null) {
      return;
    }

    final newName = result['name'] as String;
    final newUsername = result['username'] as String;
    final Uint8List? newFaceBytes = result['faceBytes'] as Uint8List?;
    final attendanceBox = Hive.box<Attendance>(attendanceBoxName);

    if (newUsername != person.username) {
      await personsBox.delete(person.username);
      await personsBox.put(
        newUsername,
        Person(name: newName, username: newUsername),
      );

      final existingFace = facesBox.get(person.username);
      await facesBox.delete(person.username);
      if (newFaceBytes != null) {
        await facesBox.put(newUsername, newFaceBytes);
      } else if (existingFace != null) {
        await facesBox.put(newUsername, existingFace);
      }

      await _updateAttendanceUsernames(
        attendanceBox,
        oldUsername: person.username,
        newUsername: newUsername,
      );
    } else {
      await personsBox.put(
        newUsername,
        Person(name: newName, username: newUsername),
      );
      if (newFaceBytes != null) {
        await facesBox.put(newUsername, newFaceBytes);
      }
    }

    if (!mounted) return;
    _showSnack('Updated $newName');
  }

  Future<void> _deletePerson(Person person) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Registration'),
        content: Text(
          'Are you sure you want to delete ${person.name}? '
          'This will remove their face data and attendance records.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true) {
      return;
    }

    final personsBox = Hive.box<Person>(personsBoxName);
    final facesBox = Hive.box<Uint8List>(personFacesBoxName);
    final attendanceBox = Hive.box<Attendance>(attendanceBoxName);

    await personsBox.delete(person.username);
    await facesBox.delete(person.username);

    final keysToDelete = attendanceBox.keys.where((key) {
      final record = attendanceBox.get(key);
      return record?.username == person.username;
    }).toList();
    await attendanceBox.deleteAll(keysToDelete);

    if (!mounted) return;
    _showSnack('Deleted ${person.name}');
  }

  Future<Uint8List?> _captureFaceBytes(ImageSource source) async {
    final picked = await _imagePicker.pickImage(source: source);
    if (picked == null) return null;

    File file = File(picked.path);
    file = await _removeRotation(file);

    final faces = await _faceDetector.processImage(InputImage.fromFile(file));
    if (faces.isEmpty) {
      return null;
    }

    final bytes = await file.readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      throw StateError('Unable to decode the selected image.');
    }

    final cropped = _cropFace(decoded, faces.first.boundingBox);
    if (cropped == null) {
      throw StateError('Could not isolate the detected face.');
    }

    return Uint8List.fromList(img.encodeJpg(cropped));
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

  Future<void> _updateAttendanceUsernames(
    Box<Attendance> box, {
    required String oldUsername,
    required String newUsername,
  }) async {
    final updates = <dynamic, Attendance>{};
    for (final key in box.keys) {
      final record = box.get(key);
      if (record == null) continue;
      if (record.username == oldUsername) {
        updates[key] = Attendance(
          username: newUsername,
          timestamp: record.timestamp,
          isPresent: record.isPresent,
          isSynced: record.isSynced,
        );
      }
    }

    for (final entry in updates.entries) {
      await box.put(entry.key, entry.value);
    }
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  String _friendlyError(Object error) {
    if (error is StateError) {
      return error.message;
    }
    return error.toString();
  }
}

class _RegisteredPersonTile extends StatelessWidget {
  const _RegisteredPersonTile({
    required this.person,
    required this.faceBytes,
    required this.onEdit,
    required this.onDelete,
  });

  final Person person;
  final Uint8List? faceBytes;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: const LinearGradient(
          colors: [Color(0xFFe0f7f3), Color(0xFFccf1e6)],
        ),
        boxShadow: const [
          BoxShadow(color: Colors.black12, blurRadius: 6, offset: Offset(0, 3)),
        ],
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.all(16),
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: _buildFacePreview(),
        ),
        title: Text(
          person.name,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
        ),
        subtitle: Text(
          person.username,
          style: TextStyle(color: Colors.grey.shade700),
        ),
        trailing: PopupMenuButton<_PersonAction>(
          onSelected: (action) {
            switch (action) {
              case _PersonAction.edit:
                onEdit();
                break;
              case _PersonAction.delete:
                onDelete();
                break;
            }
          },
          itemBuilder: (context) => const [
            PopupMenuItem(value: _PersonAction.edit, child: Text('Edit')),
            PopupMenuItem(value: _PersonAction.delete, child: Text('Delete')),
          ],
        ),
      ),
    );
  }

  Widget _buildFacePreview() {
    if (faceBytes == null || faceBytes!.isEmpty) {
      return Container(
        width: 64,
        height: 64,
        color: Colors.grey.shade300,
        alignment: Alignment.center,
        child: const Icon(Icons.person_off, color: Colors.white70),
      );
    }

    return Image.memory(faceBytes!, width: 64, height: 64, fit: BoxFit.cover);
  }
}

enum _PersonAction { edit, delete }

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.person_search, size: 80, color: Colors.grey.shade400),
          const SizedBox(height: 16),
          const Text(
            'No faces registered yet.',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Text(
            'Register a face to see it appear here.',
            style: TextStyle(color: Colors.grey.shade600),
          ),
        ],
      ),
    );
  }
}
