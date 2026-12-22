import 'dart:async';
import 'dart:convert';

import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:shared_preferences/shared_preferences.dart';

typedef Json = Map<String, dynamic>;
typedef Receipt = ({String user, String hostel, String counterId, Json scan});

bool validCounter(Json? row, String hostel) =>
    row != null &&
    row['_status'] == 200 &&
    (row['hostel_id'] == null || row['hostel_id'] == hostel) &&
    (row['status'] == 'closed' ||
        (row['status'] == 'open' &&
            row['counter_id'] is String &&
            (row['counter_id'] as String).isNotEmpty));

/// Only share reads while in flight. A push that races a read schedules
/// another check after the edge cache has had time to update.
class SnapshotStore {
  SnapshotStore(this.fetch);
  final Future<Json> Function(String path, String? etag) fetch;
  final _pending = <String, Future<Json>>{};
  final _last = <String, Json>{};

  final counter = ValueNotifier<Json?>(null);
  final notices = ValueNotifier<Json?>(null);
  SharedPreferences? _prefs;
  String? _scope;
  String? _hostel;
  int _generation = 0;
  final reports = <String, List<Json>>{};
  String? get seenNotice => _prefs?.getString('$_scope.seen');
  void markSeen(String id) {
    unawaited(_prefs?.setString('$_scope.seen', id));
  }

  // Receipts are display-only. Never persist a QR, signature or generation permission.
  final _receipt = ValueNotifier<Receipt?>(null);
  ValueListenable<Receipt?> get receipts => _receipt;
  Receipt? get receipt => _receipt.value;
  set receipt(Receipt? value) {
    _receipt.value = value;
    final prefs = _prefs;
    final scope = _scope;
    if (prefs == null || scope == null) return;
    if (value == null) {
      unawaited(prefs.remove('$scope.receipt'));
      return;
    }
    if (value.scan['scanned'] != true) return;
    final safeScan = <String, dynamic>{
      '_status': 200,
      'scanned': true,
      if (value.scan['meal_type'] != null) 'meal_type': value.scan['meal_type'],
      if (value.scan['scanned_at'] != null) 'scanned_at': value.scan['scanned_at'],
      if (value.scan['counter_open'] != null)
        'counter_open': value.scan['counter_open'],
    };
    unawaited(
      prefs.setString(
        '$scope.receipt',
        jsonEncode({
          'user': value.user,
          'hostel': value.hostel,
          'counterId': value.counterId,
          'scan': safeScan,
        }),
      ),
    );
  }

  String openTokenLabel(String user, String hostel, String counterId) {
    final saved = receipt;
    return saved != null &&
            saved.user == user &&
            saved.hostel == hostel &&
            saved.counterId == counterId
        ? 'Verified'
        : 'Counter open';
  }

  void _publish(Json row) {
    if (row['status'] != 'open' || receipt?.counterId != row['counter_id']) {
      receipt = null;
    }
    counter.value = row;
  }

  Json? cached(String path) => _last[path];

  // Persist only read-only content plus a display-only verified receipt.
  // A disk snapshot never unlocks a scanner or QR generation permission.
  // User identity and hostel are both part of the cache key.
  void begin(SharedPreferences prefs, String user, String hostel) {
    reset();
    _prefs = prefs;
    _hostel = hostel;
    _scope = 'mess.v1.${jsonEncode([hostel, user])}';
    for (final path in ['menu', 'notices']) {
      final raw = prefs.getString('$_scope.$path');
      if (raw == null) continue;
      try {
        final data = jsonDecode(raw);
        if (data is Json &&
            data['_status'] == 200 &&
            (path == 'menu'
                ? data['weekly'] is Map
                : data['notices'] is List)) {
          _last[path] = data;
        }
      } on FormatException {
        // A damaged cache is replaced by the next successful fetch.
      }
    }
    final rawReceipt = prefs.getString('$_scope.receipt');
    if (rawReceipt != null) {
      try {
        final data = jsonDecode(rawReceipt);
        if (data is Json &&
            data['user'] == user &&
            data['hostel'] == hostel &&
            data['counterId'] is String &&
            (data['counterId'] as String).isNotEmpty &&
            data['scan'] is Json &&
            (data['scan'] as Json)['scanned'] == true) {
          _receipt.value = (
            user: user,
            hostel: hostel,
            counterId: data['counterId'] as String,
            scan: data['scan'] as Json,
          );
        }
      } on FormatException {
        // Ignore damaged receipt cache.
      }
    }
    notices.value = _last['notices'];
  }

  void reset() {
    _generation++;
    _pending.clear();
    _last.clear();
    _receipt.value = null;
    reports.clear();
    counter.value = null;
    notices.value = null;
    _scope = null;
    _hostel = null;
    _prefs = null;
  }

  // A delivery may be duplicated or arrive after a more recent session.
  // Only accept strictly newer, fully identified server events.
  bool acceptEvent(dynamic payload, String hostel) {
    if (_hostel != null && _hostel != hostel) return false;
    try {
      final data = payload is String ? jsonDecode(payload) : payload;
      if (data is! Json ||
          data['hostel_id'] != hostel ||
          data['counter_id'] is! String ||
          (data['counter_id'] as String).isEmpty) {
        return false;
      }
      final row = <String, dynamic>{...data, '_status': 200};
      final updated = DateTime.tryParse('${row['updated_at']}');
      if (updated == null || !validCounter(row, hostel)) return false;
      final previous = _last['meal_status'];
      final last = DateTime.tryParse('${previous?['updated_at']}');
      if (last != null && !updated.isAfter(last)) return false;
      if (previous?['counter_id'] == row['counter_id'] &&
          previous?['status'] == 'closed' &&
          row['status'] == 'open') {
        return false;
      }
      _last['meal_status'] = row;
      _publish(row);
      return true;
    } on FormatException {
      return false;
    }
  }

  void acknowledgeCounter(Json result, String hostel, String meal, bool open) {
    final row = <String, dynamic>{
      '_status': 200,
      'counter_id': result['counter_id'],
      'hostel_id': hostel,
      'status': open ? 'open' : 'closed',
      'meal': open ? meal : '',
      'updated_at': result[open ? 'started_at' : 'closed_at'],
    };
    if (!validCounter(row, hostel)) return;
    if (row['updated_at'] != null) {
      acceptEvent(row, hostel);
      return;
    }
    _last['meal_status'] = row;
    _publish(row);
  }

  // Reflect a confirmed edit locally while the edge cache catches up.
  void savedMeal(Json body, String timestamp, String today, String weekday) {
    final menu = cached('menu');
    if (menu == null || body['hostel_id'] != _hostel) return;
    final previous = DateTime.tryParse('${menu['updated_at']}');
    final updated = DateTime.tryParse(timestamp);
    if (updated == null || (previous != null && previous.isAfter(updated))) {
      return;
    }
    final next = jsonDecode(jsonEncode(menu)) as Json;
    next.remove('_etag');
    next['updated_at'] = timestamp;
    final permanent = body['mode'] == 'permanent';
    final key = permanent ? body['weekday'] : body['date'];
    final Json group = next[permanent ? 'weekly' : 'overrides'] ??=
        <String, dynamic>{};
    final Json meals = group[key] ??= <String, dynamic>{};
    meals[body['meal']] = {...body, 'updated_at': timestamp};
    if (permanent && weekday == key) {
      next['overrides']?[today]?.remove(body['meal']);
    }
    _last['menu'] = next;
    unawaited(_prefs?.setString('$_scope.menu', jsonEncode(next)));
  }

  Future<Json> read(String path) => _pending.putIfAbsent(path, () {
    final generation = _generation;
    return _get(path, generation).whenComplete(() {
      if (generation == _generation) _pending.remove(path);
    });
  });

  Future<Json> _get(String path, int generation) async {
    final start = _last[path];
    final next = await fetch(path, start?['_etag'] as String?);
    if (generation != _generation) return {'_status': 0};
    final previous = _last[path];
    if (path == 'meal_status' &&
        !identical(start, previous) &&
        previous != null) {
      // An admin action finished while this read was still in flight.
      return previous;
    }
    if (next['_status'] == 304 && previous != null) {
      if (path == 'meal_status') counter.value = previous;
      return previous;
    }
    if (next['_status'] != 200 ||
        (path == 'menu' && next['weekly'] is! Map) ||
        (path == 'notices' && next['notices'] is! List) ||
        (path == 'meal_status' &&
            _hostel != null &&
            !validCounter(next, _hostel!))) {
      final failure = <String, dynamic>{'_status': 0};
      if (path == 'meal_status') counter.value = failure;
      if (path == 'notices' && _last[path] == null) notices.value = failure;
      return failure;
    }
    final before = DateTime.tryParse('${previous?['updated_at']}');
    final after = DateTime.tryParse('${next['updated_at']}');
    if ((before != null && (after == null || after.isBefore(before))) ||
        (path == 'meal_status' &&
            previous?['status'] == 'closed' &&
            next['counter_id'] != null &&
            previous?['counter_id'] == next['counter_id'] &&
            next['status'] == 'open')) {
      if (path == 'meal_status') counter.value = previous;
      return previous!;
    }
    _last[path] = next;
    if (path == 'meal_status') _publish(next);
    if (path == 'notices') notices.value = next;
    if (_prefs != null && (path == 'menu' || path == 'notices')) {
      unawaited(_prefs!.setString('$_scope.$path', jsonEncode(next)));
    }
    return next;
  }
}

mixin ForegroundSync<T extends StatefulWidget> on State<T> {
  final _unsubscribe = <VoidCallback>[];
  void watch(
    ValueNotifier<Json?> source,
    void Function(Json?) apply, {
    bool initial = true,
  }) {
    void update() {
      if (mounted) apply(source.value);
    }

    source.addListener(update);
    _unsubscribe.add(() => source.removeListener(update));
    if (initial && source.value != null) update();
  }

  final _tasks = <void Function(), int>{};
  final _timers = <Timer>[];
  final _rechecks = <void Function(), Timer>{};
  AppLifecycleListener? _listener;
  AppLifecycleListener _listen() => AppLifecycleListener(
    onStateChange: (state) {
      _stopChecks();
      if (state == AppLifecycleState.resumed) {
        for (final task in _tasks.entries) {
          task.key();
          _schedule(task.key, task.value);
        }
      }
    },
  );

  void repeat(int seconds, void Function() task) {
    _listener ??= _listen();
    _tasks[task] = seconds;
    _schedule(task, seconds);
  }

  void _schedule(void Function() task, int seconds) {
    final period = Duration(
      milliseconds: seconds * 1000 + Random().nextInt(1250),
    );
    _timers.add(Timer.periodic(period, (_) => task()));
  }

  void pushed(void Function() task) {
    if (_rechecks.containsKey(task)) return;
    task();
    _rechecks[task] = Timer(Duration(milliseconds: 3000 + Random().nextInt(1500)), () {
      _rechecks.remove(task);
      if (mounted) task();
    });
  }

  void _stopChecks() {
    for (final t in [..._timers, ..._rechecks.values]) {
      t.cancel();
    }
    _timers.clear();
    _rechecks.clear();
  }

  @override
  void dispose() {
    _stopChecks();
    for (final cancel in _unsubscribe) {
      cancel();
    }
    _listener?.dispose();
    super.dispose();
  }
}
