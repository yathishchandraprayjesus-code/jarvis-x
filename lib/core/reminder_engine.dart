import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'native_bridge.dart';

class ReminderItem {
  const ReminderItem({
    required this.id,
    required this.title,
    required this.command,
    required this.dueAtIso,
    this.repeatIntervalMinutes,
    this.requiresUnlockedScreen = false,
    this.status = 'PENDING', // PENDING | RUNNING | COMPLETED | MISSED_RECOVERED | DEFERRED_LOCKED | FAILED | CANCELLED
    this.lastResult = '',
    this.lastRunAtIso = '',
  });

  final String id;
  final String title;
  final String command;
  final String dueAtIso;
  final int? repeatIntervalMinutes;
  final bool requiresUnlockedScreen;
  final String status;
  final String lastResult;
  final String lastRunAtIso;

  bool get isPending => status == 'PENDING' || status == 'DEFERRED_LOCKED';

  ReminderItem copyWith({
    String? dueAtIso,
    String? status,
    String? lastResult,
    String? lastRunAtIso,
  }) =>
      ReminderItem(
        id: id,
        title: title,
        command: command,
        dueAtIso: dueAtIso ?? this.dueAtIso,
        repeatIntervalMinutes: repeatIntervalMinutes,
        requiresUnlockedScreen: requiresUnlockedScreen,
        status: status ?? this.status,
        lastResult: lastResult ?? this.lastResult,
        lastRunAtIso: lastRunAtIso ?? this.lastRunAtIso,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'command': command,
        'due_at': dueAtIso,
        if (repeatIntervalMinutes != null)
          'repeat_interval_minutes': repeatIntervalMinutes,
        'requires_unlocked_screen': requiresUnlockedScreen,
        'status': status,
        if (lastResult.isNotEmpty) 'last_result': lastResult,
        if (lastRunAtIso.isNotEmpty) 'last_run_at': lastRunAtIso,
      };

  factory ReminderItem.fromJson(Map<String, dynamic> json) => ReminderItem(
        id: json['id']?.toString() ?? '',
        title: json['title']?.toString() ?? 'Reminder',
        command: json['command']?.toString() ?? '',
        dueAtIso: json['due_at']?.toString() ?? '',
        repeatIntervalMinutes: (json['repeat_interval_minutes'] as num?)?.toInt(),
        requiresUnlockedScreen: json['requires_unlocked_screen'] == true,
        status: json['status']?.toString() ?? 'PENDING',
        lastResult: json['last_result']?.toString() ?? '',
        lastRunAtIso: json['last_run_at']?.toString() ?? '',
      );
}

class ParsedReminderPhrase {
  const ParsedReminderPhrase({
    required this.command,
    required this.delay,
    this.repeatIntervalMinutes,
  });

  final String command;
  final Duration delay;
  final int? repeatIntervalMinutes;
}

/// Persistent reminder & scheduled-task engine stored in SQLite `memories`.
///
/// Key guarantees:
/// - Executes due tasks via callback while active and recovers missed tasks
///   on startup/resume honestly reporting `MISSED_RECOVERED`.
/// - Checks `bridge.isDeviceLocked()` before screen-interactive reminders;
///   defers safely as `DEFERRED_LOCKED` without bypassing device security.
/// - Never claims a background task ran if Android killed the process before
///   it executed.
class ReminderEngine extends ChangeNotifier {
  ReminderEngine(this._bridge);

  final JarvisBridge _bridge;

  static const String _keyReminders = 'reminders_v1';
  final List<ReminderItem> _items = [];
  final Map<String, Timer> _timers = {};
  int _seq = 0;
  bool _disposed = false;

  /// Invoked when a reminder executes or is deferred because the phone is locked.
  Future<String> Function(ReminderItem item)? onExecuteReminder;
  void Function(ReminderItem item, String message)? onReminderReport;

  List<ReminderItem> get items => List.unmodifiable(_items);
  List<ReminderItem> get pendingItems =>
      List.unmodifiable(_items.where((r) => r.isPending));

  String _nextId() =>
      'rem_${DateTime.now().millisecondsSinceEpoch}_${++_seq}';

  /// Parses natural phrases like "Remind me in 10 minutes to check orders" or
  /// "Remind me to call Mom in 2 hours".
  static ParsedReminderPhrase? parseReminderPhrase(String text) {
    final clean = text.trim();
    final p1 = RegExp(
      r'^remind me in\s+(\d+)\s*(min|mins|minute|minutes|hr|hrs|hour|hours|sec|secs|second|seconds)\s+(?:to\s+)?(.+)$',
      caseSensitive: false,
    ).firstMatch(clean);
    if (p1 != null) {
      final amount = int.tryParse(p1.group(1)!) ?? 0;
      final unit = p1.group(2)!.toLowerCase();
      final cmd = p1.group(3)!.trim();
      if (amount > 0 && cmd.isNotEmpty) {
        return ParsedReminderPhrase(
          command: cmd,
          delay: _toDuration(amount, unit),
        );
      }
    }
    final p2 = RegExp(
      r'^remind me to\s+(.+?)\s+in\s+(\d+)\s*(min|mins|minute|minutes|hr|hrs|hour|hours|sec|secs|second|seconds)$',
      caseSensitive: false,
    ).firstMatch(clean);
    if (p2 != null) {
      final cmd = p2.group(1)!.trim();
      final amount = int.tryParse(p2.group(2)!) ?? 0;
      final unit = p2.group(3)!.toLowerCase();
      if (amount > 0 && cmd.isNotEmpty) {
        return ParsedReminderPhrase(
          command: cmd,
          delay: _toDuration(amount, unit),
        );
      }
    }
    return null;
  }

  static Duration _toDuration(int amount, String unit) {
    if (unit.startsWith('hr') || unit.startsWith('hour')) {
      return Duration(hours: amount);
    }
    if (unit.startsWith('sec')) {
      return Duration(seconds: amount);
    }
    return Duration(minutes: amount);
  }

  static bool commandNeedsUnlockedScreen(String command) {
    final low = command.toLowerCase();
    return low.contains('canva') ||
        low.contains('capcut') ||
        low.contains('adobe') ||
        low.contains('flow') ||
        low.contains('muse') ||
        low.contains('chatgpt') ||
        low.contains('whatsapp') ||
        low.contains('tell mom') ||
        low.contains('call ') ||
        low.contains('create picture') ||
        low.contains('create video') ||
        low.contains('open ');
  }

  Future<void> load() async {
    final rows = await _bridge.searchMemories('reminders_', limit: 5);
    for (final row in rows) {
      if (row['key_name']?.toString() != _keyReminders) continue;
      try {
        final decoded = jsonDecode(row['content']?.toString() ?? '[]');
        if (decoded is List) {
          _items
            ..clear()
            ..addAll(decoded
                .whereType<Map<String, dynamic>>()
                .map(ReminderItem.fromJson));
        }
      } catch (_) {}
    }
    _safeNotify();
  }

  Future<ReminderItem> scheduleReminder({
    required String title,
    required String command,
    required DateTime dueAtUtc,
    int? repeatIntervalMinutes,
    bool? requiresUnlockedScreen,
  }) async {
    final item = ReminderItem(
      id: _nextId(),
      title: title.trim().isNotEmpty ? title.trim() : command.trim(),
      command: command.trim(),
      dueAtIso: dueAtUtc.toUtc().toIso8601String(),
      repeatIntervalMinutes: repeatIntervalMinutes,
      requiresUnlockedScreen:
          requiresUnlockedScreen ?? commandNeedsUnlockedScreen(command),
    );
    _items.insert(0, item);
    if (_items.length > 40) _items.removeRange(40, _items.length);
    _armTimer(item);
    await _persist();
    await _bridge.insertAuditLog(
      'reminder.scheduled',
      'reminder_engine',
      '${item.title} due ${item.dueAtIso}',
    );
    _safeNotify();
    return item;
  }

  Future<bool> cancelReminder(String id) async {
    _timers.remove(id)?.cancel();
    final idx = _items.indexWhere((r) => r.id == id);
    if (idx < 0) return false;
    _items[idx] = _items[idx].copyWith(
      status: 'CANCELLED',
      lastResult: 'Cancelled by user.',
    );
    await _persist();
    _safeNotify();
    return true;
  }

  /// Checks all pending/deferred reminders, executing due or missed items and
  /// respecting Android lock-screen state honestly.
  Future<int> processDueReminders({DateTime? now}) async {
    final ts = now ?? DateTime.now().toUtc();
    var handled = 0;
    for (final item in List<ReminderItem>.from(_items)) {
      if (!item.isPending) continue;
      final due = DateTime.tryParse(item.dueAtIso);
      if (due == null) continue;
      if (ts.isBefore(due)) {
        _armTimer(item);
        continue;
      }
      final wasMissed = ts.difference(due).inSeconds >= 60;
      await _runItem(item, wasMissed: wasMissed);
      handled++;
    }
    return handled;
  }

  void _armTimer(ReminderItem item) {
    _timers.remove(item.id)?.cancel();
    final due = DateTime.tryParse(item.dueAtIso);
    if (due == null || !item.isPending) return;
    final delay = due.difference(DateTime.now().toUtc());
    if (delay <= Duration.zero) return;
    // Cap individual timer delay to 24h to avoid overflow on long schedules.
    final safeDelay =
        delay > const Duration(hours: 24) ? const Duration(hours: 24) : delay;
    _timers[item.id] = Timer(safeDelay, () {
      unawaited(processDueReminders());
    });
  }

  Future<void> _runItem(ReminderItem item, {required bool wasMissed}) async {
    _timers.remove(item.id)?.cancel();
    final idx = _items.indexWhere((r) => r.id == item.id);
    if (idx < 0 || !_items[idx].isPending) return;

    if (item.requiresUnlockedScreen) {
      final locked = await _bridge.isDeviceLocked();
      if (locked) {
        final deferred = item.copyWith(
          status: 'DEFERRED_LOCKED',
          lastResult:
              'Phone is locked — unlock screen so "${item.title}" can open apps safely.',
          lastRunAtIso: DateTime.now().toUtc().toIso8601String(),
        );
        _items[idx] = deferred;
        await _persist();
        onReminderReport?.call(deferred, deferred.lastResult);
        _safeNotify();
        return;
      }
    }

    _items[idx] = item.copyWith(status: 'RUNNING');
    _safeNotify();

    String status;
    String outcome;
    try {
      final executor = onExecuteReminder;
      if (executor != null) {
        outcome = await executor(item);
      } else {
        outcome = 'Reminder due: ${item.title}';
      }
      status = wasMissed ? 'MISSED_RECOVERED' : 'COMPLETED';
    } catch (e) {
      status = 'FAILED';
      outcome = 'Reminder failed: $e';
    }

    final nowIso = DateTime.now().toUtc().toIso8601String();
    if (item.repeatIntervalMinutes != null &&
        item.repeatIntervalMinutes! >= 15 &&
        status != 'FAILED') {
      final nextDue = DateTime.now()
          .toUtc()
          .add(Duration(minutes: item.repeatIntervalMinutes!));
      final updated = item.copyWith(
        dueAtIso: nextDue.toIso8601String(),
        status: 'PENDING',
        lastResult: outcome,
        lastRunAtIso: nowIso,
      );
      _items[idx] = updated;
      _armTimer(updated);
    } else {
      _items[idx] = item.copyWith(
        status: status,
        lastResult: outcome,
        lastRunAtIso: nowIso,
      );
    }
    await _persist();
    await _bridge.insertAuditLog(
      'reminder.${status.toLowerCase()}',
      'reminder_engine',
      '${item.title}: $outcome',
    );
    onReminderReport?.call(
      _items[idx],
      '${wasMissed ? 'Recovered missed reminder' : 'Reminder'} "${item.title}": $outcome',
    );
    _safeNotify();
  }

  Future<void> _persist() async {
    await _bridge.saveMemory(
      _keyReminders,
      jsonEncode(_items.map((r) => r.toJson()).toList()),
      memoryType: 'reminder',
    );
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final t in _timers.values) {
      t.cancel();
    }
    _timers.clear();
    super.dispose();
  }
}
