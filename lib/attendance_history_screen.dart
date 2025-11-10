import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'core/hive_boxes.dart';
import 'models/attendance.dart';
import 'models/person.dart';

class AttendanceHistoryScreen extends StatefulWidget {
  const AttendanceHistoryScreen({super.key});

  @override
  State<AttendanceHistoryScreen> createState() =>
      _AttendanceHistoryScreenState();
}

class _AttendanceHistoryScreenState extends State<AttendanceHistoryScreen> {
  late final Box<Attendance> _attendanceBox;
  late final Box<Person> _personsBox;
  late DateTime _startDate;
  late DateTime _endDate;
  final Set<String> _selectedUsernames = {};

  @override
  void initState() {
    super.initState();
    _attendanceBox = Hive.box<Attendance>(attendanceBoxName);
    _personsBox = Hive.box<Person>(personsBoxName);
    final now = DateTime.now();
    _startDate = DateTime(now.year, now.month, now.day);
    _endDate = DateTime(now.year, now.month, now.day, 23, 59, 59);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Attendance History'),
        backgroundColor: const Color(0xFF1f4037),
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            tooltip: 'Reset Filters',
            onPressed: _resetFilters,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xFF1f4037), Color(0xFF99f2c8)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                _buildFilterControls(context),
                const SizedBox(height: 16),
                Expanded(
                  child: ValueListenableBuilder<Box<Attendance>>(
                    valueListenable: _attendanceBox.listenable(),
                    builder: (context, box, _) {
                      final entries = _filterEntries(box.values.toList());
                      if (entries.isEmpty) {
                        return _EmptyHistoryPlaceholder(
                          onRegisterTap: () => Navigator.pop(context),
                          message: 'No records match the active filters.',
                        );
                      }
                      return Card(
                        elevation: 12,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: ListView.separated(
                          padding: const EdgeInsets.all(20),
                          itemBuilder: (context, index) {
                            final record = entries[index];
                            final person = _personsBox.get(record.username);
                            final displayName = person?.name ?? record.username;
                            return ListTile(
                              leading: const CircleAvatar(
                                backgroundColor: Color(0xFF99f2c8),
                                child: Icon(
                                  Icons.verified,
                                  color: Color(0xFF1f4037),
                                ),
                              ),
                              title: Text(
                                displayName,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                '@${record.username}\n${_formatTimestamp(record.timestamp)}',
                              ),
                              isThreeLine: true,
                            );
                          },
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemCount: entries.length,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFilterControls(BuildContext context) {
    final persons = _personsBox.values.toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    final dateLabel =
        '${_formatDate(_startDate)} – ${_formatDate(_endDate, includeTime: false)}';

    return Card(
      color: Colors.white.withOpacity(0.95),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Filters',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.date_range),
                  label: Text(dateLabel),
                  onPressed: _pickDateRange,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: persons.isEmpty
                  ? [
                      Chip(
                        label: Text(
                          'No registered persons',
                          style: TextStyle(color: Colors.grey.shade600),
                        ),
                        backgroundColor: Colors.grey.shade200,
                      ),
                    ]
                  : persons
                        .map(
                          (person) => FilterChip(
                            label: Text(person.name),
                            selected: _selectedUsernames.contains(
                              person.username,
                            ),
                            onSelected: (selected) {
                              setState(() {
                                if (selected) {
                                  _selectedUsernames.add(person.username);
                                } else {
                                  _selectedUsernames.remove(person.username);
                                }
                              });
                            },
                          ),
                        )
                        .toList(),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickDateRange() async {
    final initialDateRange = DateTimeRange(start: _startDate, end: _endDate);
    final DateTimeRange? picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2023, 1, 1),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      initialDateRange: initialDateRange,
    );
    if (picked != null) {
      setState(() {
        _startDate = DateTime(
          picked.start.year,
          picked.start.month,
          picked.start.day,
        );
        _endDate = DateTime(
          picked.end.year,
          picked.end.month,
          picked.end.day,
          23,
          59,
          59,
        );
      });
    }
  }

  void _resetFilters() {
    final now = DateTime.now();
    setState(() {
      _startDate = DateTime(now.year, now.month, now.day);
      _endDate = DateTime(now.year, now.month, now.day, 23, 59, 59);
      _selectedUsernames.clear();
    });
  }

  List<Attendance> _filterEntries(List<Attendance> entries) {
    final filtered = entries.where((record) {
      final ts = record.timestamp;
      final withinDates =
          ts.isAfter(_startDate.subtract(const Duration(milliseconds: 1))) &&
          ts.isBefore(_endDate.add(const Duration(milliseconds: 1)));
      final matchesPerson =
          _selectedUsernames.isEmpty ||
          _selectedUsernames.contains(record.username);
      return withinDates && matchesPerson;
    }).toList();
    filtered.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return filtered;
  }

  static String _formatTimestamp(DateTime timestamp) {
    final local = timestamp.toLocal();
    final date =
        '${local.year.toString().padLeft(4, '0')}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
    final time =
        '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
    return '$date • $time';
  }

  static String _formatDate(DateTime date, {bool includeTime = false}) {
    final formatted =
        '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    if (!includeTime) return formatted;
    final time =
        '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
    return '$formatted $time';
  }
}

class _EmptyHistoryPlaceholder extends StatelessWidget {
  const _EmptyHistoryPlaceholder({
    required this.onRegisterTap,
    this.message =
        'No attendance history yet. Run recognition to start populating the log.',
  });

  final VoidCallback onRegisterTap;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.event_busy,
            size: 56,
            color: Colors.white.withOpacity(0.8),
          ),
          const SizedBox(height: 16),
          const Text(
            'No attendance records',
            style: TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            message,
            style: const TextStyle(color: Colors.white70),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              side: const BorderSide(color: Colors.white),
            ),
            onPressed: onRegisterTap,
            icon: const Icon(Icons.arrow_back),
            label: const Text('Back'),
          ),
        ],
      ),
    );
  }
}
