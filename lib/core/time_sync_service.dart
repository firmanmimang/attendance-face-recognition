import 'package:ntp/ntp.dart';

/// Provides a simple singleton wrapper around the `ntp` package so the offset
/// between device time and network time can be reused across the app.
class TimeSyncService {
  TimeSyncService._();

  static final TimeSyncService instance = TimeSyncService._();

  Duration _offset = Duration.zero;
  DateTime? _lastSync;

  /// Returns the current time adjusted by the most recent NTP offset. If the
  /// offset is stale, a new sync attempt is performed.
  Future<DateTime> now() async {
    final DateTime deviceNow = DateTime.now();
    if (_shouldRefresh(deviceNow)) {
      await _sync(deviceNow);
    }
    return deviceNow.add(_offset);
  }

  Future<void> _sync(DateTime reference) async {
    try {
      final DateTime networkNow =
          await NTP.now(timeout: const Duration(seconds: 3));
      _offset = networkNow.difference(reference);
      _lastSync = reference;
    } catch (_) {
      _lastSync ??= reference;
    }
  }

  bool _shouldRefresh(DateTime reference) {
    if (_lastSync == null) return true;
    return reference.difference(_lastSync!) > const Duration(minutes: 2);
  }
}
