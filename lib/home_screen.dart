import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'attendance_history_screen.dart';
import 'core/hive_boxes.dart';
import 'models/attendance.dart';
import 'models/person.dart';
import 'recognition_screen.dart';
import 'registration_screen.dart';
import 'registered_faces_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final Box<Attendance> _attendanceBox;
  late final Box<Person> _personsBox;

  @override
  void initState() {
    super.initState();
    _attendanceBox = Hive.box<Attendance>(attendanceBoxName);
    _personsBox = Hive.box<Person>(personsBoxName);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xFF1f4037), Color(0xFF99f2c8)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                const SizedBox(height: 30),
                Text(
                  'Face ID App',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.2,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Secure • Fast • Accurate',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: Colors.white70,
                    letterSpacing: 1.1,
                  ),
                ),
                const SizedBox(height: 24),
                Expanded(
                  flex: 3,
                  child: ValueListenableBuilder<Box<Attendance>>(
                    valueListenable: _attendanceBox.listenable(),
                    builder: (context, box, _) => _buildAttendanceCard(box),
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.start,
                    children: [
                      _AppButton(
                        label: 'Register Face',
                        icon: Icons.person_add_alt_1,
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const RegistrationScreen(),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 16),
                      _AppButton(
                        label: 'Recognize Face',
                        icon: Icons.face_retouching_natural,
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const RecognitionScreen(),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 16),
                      _AppButton(
                        label: 'Registered Faces',
                        icon: Icons.list_alt,
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const RegisteredFacesScreen(),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 40),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAttendanceCard(Box<Attendance> box) {
    final now = DateTime.now();
    final DateTime dayStart = DateTime(now.year, now.month, now.day);
    final DateTime dayEnd = DateTime(now.year, now.month, now.day, 23, 59, 59);
    final entries = box.values.where((record) {
      final ts = record.timestamp;
      return ts.isAfter(dayStart.subtract(const Duration(milliseconds: 1))) &&
          ts.isBefore(dayEnd.add(const Duration(milliseconds: 1)));
    }).toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    final preview = entries.take(4).toList();

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .95),
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .15),
            blurRadius: 18,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: preview.isEmpty
          ? Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.history_edu, size: 56, color: Colors.grey.shade400),
                const SizedBox(height: 12),
                Text(
                  'No attendance recorded yet.\nRecognize a face to get started.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.grey.shade700,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const RecognitionScreen(),
                      ),
                    );
                  },
                  icon: const Icon(Icons.camera_alt),
                  label: const Text('Start Recognition'),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Latest Attendance',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    TextButton.icon(
                      onPressed: entries.isEmpty
                          ? null
                          : () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      const AttendanceHistoryScreen(),
                                ),
                              );
                            },
                      icon: const Icon(Icons.history),
                      label: const Text('View All'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ...preview.map(
                  (record) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: _AttendanceListTile(
                      name:
                          _personsBox.get(record.username)?.name ??
                          record.username,
                      username: record.username,
                      timestamp: record.timestamp,
                    ),
                  ),
                ),
                if (entries.length > preview.length)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      '+${entries.length - preview.length} more',
                      style: TextStyle(color: Colors.grey.shade600),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _AttendanceListTile extends StatelessWidget {
  const _AttendanceListTile({
    required this.name,
    required this.username,
    required this.timestamp,
  });

  final String name;
  final String username;
  final DateTime timestamp;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 44,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0xFF1f4037).withOpacity(0.1),
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Icon(Icons.verified, color: Color(0xFF1f4037)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                '@$username • ${_formatTimestamp(timestamp)}',
                style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _formatTimestamp(DateTime timestamp) {
    final local = timestamp.toLocal();
    final date =
        '${local.year.toString().padLeft(4, '0')}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
    final time =
        '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
    return '$date $time';
  }
}

/// Reusable elegant button with icon
class _AppButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  const _AppButton({
    required this.label,
    required this.icon,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 56,
      child: ElevatedButton.icon(
        style: ElevatedButton.styleFrom(
          elevation: 8,
          backgroundColor: Colors.white,
          foregroundColor: Colors.black87,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          shadowColor: Colors.black38,
        ),
        onPressed: onPressed,
        icon: Icon(icon, size: 22),
        label: Text(
          label,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.6,
          ),
        ),
      ),
    );
  }
}
