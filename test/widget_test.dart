import 'dart:async';
import 'dart:io';

import 'package:excel/excel.dart' as xl;
import 'package:flutter_test/flutter_test.dart';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hostel_finalized/main.dart';
import 'package:hostel_finalized/sync.dart';

void main() {
  testWidgets(
    'cold open ignores stale closed, warm open paints verification immediately and newer close wins',
    (tester) async {
      final store = SnapshotStore((_, _) async => {'_status': 0});
      Json counter(int t, String status) => {
        'hostel_id': 'H',
        'counter_id': t == 1 ? 'old' : 'new',
        'status': status,
        'updated_at': '2026-12-22T00:00:0${t}Z',
      };
      final verified = <String, dynamic>{
        '_status': 200,
        'counter': counter(2, 'open'),
        'counter_open': true,
        'scanned': true,
        'meal_type': 'veg',
        'scanned_epoch': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      };
      store.acceptEvent(counter(1, 'closed'), 'H');
      var gate = Completer<Json>();
      Widget page() => MaterialApp(
        home: StudentTokenPage(
          netId: 'demo',
          hostelId: 'H',
          store: store,
          readToken: () => gate.future,
        ),
      );
      await tester.pumpWidget(page());
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Counter CLOSED'), findsNothing);
      expect(find.text('Counter Closed'), findsNothing);
      expect(find.text('Generate QR'), findsNothing);
      gate.complete(verified);
      await tester.pump();
      await tester.pump();
      expect(find.text('Already Verified'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      gate = Completer<Json>();
      await tester.pumpWidget(page());
      expect(find.byKey(const ValueKey('stamped_qr')), findsOneWidget);
      expect(store.openTokenLabel('demo', 'H', 'new'), 'Verified');
      expect(store.openTokenLabel('other', 'H', 'new'), 'Counter open');
      expect(store.openTokenLabel('demo', 'H', 'old'), 'Counter open');
      expect(find.text('Checking counter…'), findsNothing);
      store.acceptEvent(counter(3, 'closed'), 'H');
      await tester.pump();
      expect(find.text('Counter CLOSED'), findsOneWidget);
      expect(store.receipt, isNull);
      gate.complete(verified);
      await tester.pump();
      await tester.pump();
      expect(find.text('Counter CLOSED'), findsOneWidget);
      expect(find.text('Already Verified'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  test('menu acknowledgement wins over stale fetch, notice and report caches respect login', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = SnapshotStore(
      (_, _) async => {
        '_status': 200,
        'weekly': <String, dynamic>{},
        'updated_at': '2026-12-22T00:00:00Z',
        'overrides': {
          '2026-12-22': {
            'lunch': {
              'items': ['old'],
            },
          },
        },
      },
    );
    store.begin(prefs, 'a', 'H');
    await store.read('menu');
    store.savedMeal(
      {
        'hostel_id': 'H',
        'mode': 'permanent',
        'weekday': 'tuesday',
        'meal': 'lunch',
        'items': ['new'],
      },
      '2026-12-22T01:00:00Z',
      '2026-12-22',
      'tuesday',
    );
    final menu = await store.read('menu');
    expect(menu['weekly']['tuesday']['lunch']['items'], ['new']);
    expect(menu['overrides']['2026-12-22']['lunch'], isNull);
    store.markSeen('notice');
    store.reports['month'] = [
      {'key': 'test'},
    ];
    store.begin(prefs, 'b', 'H');
    expect(store.seenNotice, isNull);
    expect(store.reports, isEmpty);
    store.begin(prefs, 'a', 'H');
    expect(store.seenNotice, 'notice');
  });
  test('concurrent status reads share one request and ETag', () async {
    final gate = Completer<Json>();
    var requests = 0;
    final store = SnapshotStore((path, tag) async {
      if (++requests == 1) return gate.future;
      expect(tag, 'v1');
      return {'_status': 304};
    });
    final calls = List.generate(100, (_) => store.read('meal_status'));
    expect(requests, 1);
    gate.complete({'_status': 200, '_etag': 'v1', 'status': 'closed'});
    final first = (await Future.wait(calls)).first;
    expect(await store.read('meal_status'), same(first));
    expect(requests, 2);
  });
  test('a stale edge response cannot reopen a closed counter', () async {
    final responses = [
      {
        '_status': 200,
        'updated_at': '2026-12-22T10:30:00Z',
        'status': 'closed',
      },
      {'_status': 200, 'updated_at': '2026-12-22T10:29:00Z', 'status': 'open'},
      {'_status': 0},
      {'_status': 200, 'updated_at': '2026-12-22T10:31:00Z', 'status': 'open'},
    ];
    final store = SnapshotStore((_, _) async => responses.removeAt(0));
    for (final expected in ['closed', 'closed', null, 'open']) {
      expect((await store.read('meal_status'))['status'], expected);
    }
  });
  test('report round trip matches HOSTEL 360 5-column format', () {
    final rows = [
      ['Username', 'Net ID', 'Hostel', 'Status', 'Time'],
      ['Aarav', '001', 'Normal', 'VEG', '2026-12-22T07:45:00'],
      ['Priya', '002', 'Premium', 'NON-VEG', '2026-12-22T08:15:00'],
      ['Rohan', '003', 'Deluxe', 'NOT VERIFIED', ''],
    ];
    final bytes = encodeReport(rows)!;
    final table = decodeReport(bytes).values.first;
    expect(table, [
      ['Username', 'Net ID', 'Hostel', 'Status', 'Time'],
      ['Aarav', '001', 'Normal', 'VEG', '07:45 AM'],
      ['Priya', '002', 'Premium', 'NON-VEG', '08:15 AM'],
      ['Rohan', '003', 'Deluxe', 'NOT VERIFIED', '—'],
    ]);

    // Verify raw Excel rows 1-7 (branding banner, summary table, headers, data)
    final wb = xl.Excel.decodeBytes(bytes);
    final sheet = wb.tables.values.first;
    final rawRows = sheet.rows
        .map((r) => r.map((c) => c?.value?.toString() ?? '').toList())
        .toList();
    expect(rawRows[0][0].trim(), 'HOSTEL 360');
    expect(rawRows[0][4].trim(), contains('2026'));
    expect(rawRows[1][0].trim(), 'Meal Verification Report');
    expect(rawRows[1][3].trim(), startsWith('Time:'));
    expect(rawRows[1][4].trim(), 'Verified: 2/3');
    expect(rawRows[2], ['TOTAL', 'VERIFIED', 'NOT VERIFIED', 'VEG', 'NON-VEG']);
    expect(rawRows[3], ['3', '2', '1', '1', '1']);
    expect(rawRows[5], ['Username', 'Net ID', 'Hostel', 'Status', 'Time']);
    expect(rawRows[6], ['Aarav', '001', 'Normal', 'VEG', '07:45 AM']);
  });
  test('expired, empty, and active notices stay synced on Home and Notice Board', () async {
    SharedPreferences.setMockInitialValues({});
    final expired = {
      'id': 'n-exp',
      'title': 'Old Notice',
      'message': 'Should be hidden everywhere',
      'expires_at': DateTime.now()
          .subtract(const Duration(minutes: 10))
          .toUtc()
          .toIso8601String(),
    };
    final blank = {
      'id': 'n-blank',
      'title': 'Notice',
      'message': '   ',
    };
    final active = {
      'id': 'n-live',
      'title': 'Mess Timing',
      'message': 'Lunch closes at 2 PM',
      'expires_at': DateTime.now()
          .add(const Duration(hours: 2))
          .toUtc()
          .toIso8601String(),
    };
    expect(activeNoticeForTest([expired]), isNull);
    expect(activeNoticeForTest([blank]), isNull);
    expect(activeNoticeForTest([active])?['id'], 'n-live');
    expect(activeNoticeForTest([]), isNull);
  });
  test('older menu.json cannot overwrite a newer menu snapshot', () async {
    final newer = {
      '_status': 200,
      'updated_at': '2026-12-22T12:05:00Z',
      'weekly': {
        'Tuesday': {
          'lunch': {'items': 'Paneer Butter Masala'},
        },
      },
    };
    final older = {
      '_status': 200,
      'updated_at': '2026-12-22T12:00:00Z',
      'weekly': {
        'Tuesday': {
          'lunch': {'items': 'Old Dal'},
        },
      },
    };
    var calls = 0;
    final store = SnapshotStore((_, _) async {
      calls++;
      return calls == 1 ? newer : older;
    });
    final first = await store.read('menu');
    expect(first['weekly']['Tuesday']['lunch']['items'], 'Paneer Butter Masala');
    final second = await store.read('menu');
    expect(second['weekly']['Tuesday']['lunch']['items'], 'Paneer Butter Masala');
  });
  test('hybrid receipt persists across restarts, isolates users, and clears on close or new counter', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = SnapshotStore((_, _) async => {'_status': 0});
    store.begin(prefs, 'student1', 'H1');
    store.receipt = (
      user: 'student1',
      hostel: 'H1',
      counterId: 'c-lunch-1',
      scan: {'_status': 200, 'scanned': true, 'meal_type': 'veg'},
    );
    // Wait a tick for async SharedPreferences write
    await Future<void>.delayed(Duration.zero);

    // Same user & hostel restart restores display-only receipt immediately
    store.begin(prefs, 'student1', 'H1');
    expect(store.receipt?.counterId, 'c-lunch-1');
    expect(store.receipt?.scan['meal_type'], 'veg');
    expect(store.openTokenLabel('student1', 'H1', 'c-lunch-1'), 'Verified');
    expect(store.openTokenLabel('student1', 'H1', 'c-dinner-2'), 'Counter open');

    // Different user never sees student1's receipt
    store.begin(prefs, 'student2', 'H1');
    expect(store.receipt, isNull);

    // Closing the counter clears student1's receipt from memory and disk
    store.begin(prefs, 'student1', 'H1');
    expect(store.receipt?.counterId, 'c-lunch-1');
    store.acknowledgeCounter({'counter_id': 'c-lunch-1'}, 'H1', 'lunch', false);
    await Future<void>.delayed(Duration.zero);
    expect(store.receipt, isNull);
    store.begin(prefs, 'student1', 'H1');
    expect(store.receipt, isNull);
  });
  test('project sample has 50 student rows', () {
    final table = decodeReport(
      File('demo_meal_report_50_users.xlsx').readAsBytesSync(),
    ).values.first;
    expect(table.length, 51);
  });
  testWidgets('empty credentials stay on sign-in', (tester) async {
    await tester.pumpWidget(const HostelApp());
    await tester.tap(find.widgetWithText(ElevatedButton, 'Sign in'));
    await tester.pump();
    expect(find.text('Enter NetID and password'), findsOneWidget);
  });
  for (final (role, user, title) in [
    ('super_admin', 'admin', 'Super Admin · admin'),
    ('mess_admin', 'mess', 'Menu Service'),
    ('counter', 'veg', 'Veg Scanner'),
    ('counter', 'nonveg', 'Non-Veg Scanner'),
    ('student', 'student', 'Profile'),
  ]) {
    testWidgets('opens $role for $user without network', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(HostelApp(initialRole: role, initialNetId: user));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(title), findsWidgets);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'token recovers missed pushes, locks on close and resets on new service',
    (tester) async {
      var id = 'breakfast';
      var open = true;
      var scanned = false;
      await tester.pumpWidget(
        MaterialApp(
          home: StudentTokenPage(
            netId: 'demo',
            hostelId: 'test',
            readStatus: () async => {
              '_status': 200,
              'status': open ? 'open' : 'closed',
              'counter_id': id,
            },
            readScan: (counter) async => {
              '_status': 200,
              'scanned': scanned,
              'meal_type': 'nonveg',
            },
            signToken: (counter) async {
              final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
              final slot = nowSec ~/ 30;
              return {
                '_status': 200,
                'server_epoch': nowSec,
                'slots': [
                  {'slot': slot, 'sig': '0123456789abcdef'},
                  {'slot': slot + 1, 'sig': 'fedcba9876543210'},
                ],
              };
            },
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('live-qr')), findsNothing);
      await tester.pump(const Duration(seconds: 13));
      expect(find.text('Generate QR'), findsOneWidget);
      expect(find.byKey(const ValueKey('live-qr')), findsNothing);
      await tester.ensureVisible(find.text('Generate QR'));
      await tester.tap(find.text('Generate QR'));
      await tester.pump();
      expect(find.byKey(const ValueKey('live-qr')), findsOneWidget);
      expect(find.text('QR Active'), findsOneWidget);
      scanned = true;
      await tester.pump(const Duration(seconds: 12));
      await tester.pump();
      expect(find.text('Already Verified'), findsOneWidget);
      expect(find.byKey(const ValueKey('live-qr')), findsNothing);
      id = 'lunch';
      scanned = false;
      await tester.pump(const Duration(seconds: 7));
      await tester.pump();
      expect(find.byKey(const ValueKey('live-qr')), findsNothing);
      await tester.pump(const Duration(seconds: 13));
      expect(find.text('Generate QR'), findsOneWidget);
      expect(find.byKey(const ValueKey('live-qr')), findsNothing);
      await tester.ensureVisible(find.text('Generate QR'));
      await tester.tap(find.text('Generate QR'));
      await tester.pump();
      expect(find.byKey(const ValueKey('live-qr')), findsOneWidget);
      expect(find.text('QR Active'), findsOneWidget);
      open = false;
      await tester.pump(const Duration(seconds: 7));
      await tester.pump();
      expect(find.text('Counter CLOSED'), findsOneWidget);
      expect(find.text('QR Active'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('unknown and offline never show closed or issue a code', (
    tester,
  ) async {
    final response = Completer<Json>();
    await tester.pumpWidget(
      MaterialApp(
        home: StudentTokenPage(
          netId: 'student',
          hostelId: 'H',
          readStatus: () => response.future,
          readScan: (_) async => fail('cannot verify without an open counter'),
        ),
      ),
    );
    expect(find.text('Checking counter…'), findsOneWidget);
    expect(find.textContaining('Closed'), findsNothing);
    response.complete({'_status': 0});
    await tester.pump();
    expect(find.text('Counter unavailable'), findsOneWidget);
    expect(find.text('Generate QR'), findsNothing);
    expect(find.byKey(const ValueKey('live-qr')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('closing while a generate request is pending cancels it', (
    tester,
  ) async {
    var open = true;
    var calls = 0;
    final gate = Completer<Json>();
    await tester.pumpWidget(
      MaterialApp(
        home: StudentTokenPage(
          netId: 'student',
          hostelId: 'H',
          readStatus: () async => {
            '_status': 200,
            'counter_id': 'counter',
            'status': open ? 'open' : 'closed',
          },
          readScan: (_) async =>
              ++calls == 1 ? {'_status': 200, 'scanned': false} : gate.future,
        ),
      ),
    );
    await tester.pump();
    await tester.ensureVisible(find.text('Generate QR'));
    await tester.tap(find.text('Generate QR'));
    await tester.pump();
    expect(calls, 2);
    open = false;
    await tester.pump(const Duration(seconds: 7));
    gate.complete({'_status': 200, 'scanned': false});
    await tester.pump();
    expect(find.text('Counter CLOSED'), findsOneWidget);
    expect(find.byKey(const ValueKey('live-qr')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('new counter never inherits a live QR or permission', (
    tester,
  ) async {
    var id = 'old';
    await tester.pumpWidget(
      MaterialApp(
        home: StudentTokenPage(
          netId: 'student',
          hostelId: 'H',
          readStatus: () async => {
            '_status': 200,
            'counter_id': id,
            'status': 'open',
          },
          readScan: (_) async => {'_status': 200, 'scanned': false},
          signToken: (_) async {
            final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
            final slot = nowSec ~/ 30;
            return {
              '_status': 200,
              'server_epoch': nowSec,
              'slots': [
                {'slot': slot, 'sig': '0123456789abcdef'},
                {'slot': slot + 1, 'sig': 'fedcba9876543210'},
              ],
            };
          },
        ),
      ),
    );
    await tester.pump();
    await tester.ensureVisible(find.text('Generate QR'));
    await tester.tap(find.text('Generate QR'));
    await tester.pump();
    expect(find.byKey(const ValueKey('live-qr')), findsOneWidget);
    id = 'new';
    await tester.pump(const Duration(seconds: 7));
    await tester.pump();
    expect(find.text('Generate QR'), findsOneWidget);
    expect(find.byKey(const ValueKey('live-qr')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('admin never starts with a false closed indicator', (
    tester,
  ) async {
    await tester.pumpWidget(
      const HostelApp(initialRole: 'mess_admin', initialNetId: 'admin'),
    );
    expect(find.textContaining('CLOSED'), findsNothing);
    await tester.tap(find.text('Counter Service'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.text('No active session'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('only read-only content persists, scoped to the user', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = SnapshotStore(
      (_, _) async => {
        '_status': 200,
        'weekly': <String, dynamic>{},
        'notices': ['test'],
      },
    );
    store.begin(prefs, 'student', 'hostel');
    await store.read('menu');
    await store.read('notices');
    store.acknowledgeCounter({'counter_id': '1'}, 'hostel', 'lunch', true);
    expect(store.counter.value?['status'], 'open');
    store.begin(prefs, 'student', 'hostel');
    expect(store.counter.value, isNull);
    expect(store.cached('menu'), isNotNull);
    expect(store.notices.value?['notices'], ['test']);
    store.begin(prefs, 'other', 'hostel');
    expect(store.cached('menu'), isNull);
    expect(store.notices.value, isNull);
  });

  testWidgets(
    'verified student sees no generate button while the record loads',
    (tester) async {
      final gate = Completer<Json>();
      await tester.pumpWidget(
        MaterialApp(
          home: StudentTokenPage(
            netId: 'student',
            hostelId: 'H',
            readStatus: () async => {
              '_status': 200,
              'counter_id': 'test',
              'status': 'open',
            },
            readScan: (_) => gate.future,
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Generate QR'), findsNothing);
      expect(find.byKey(const ValueKey('live-qr')), findsNothing);
      gate.complete({'_status': 200, 'scanned': true, 'meal_type': 'veg'});
      await tester.pump();
      await tester.pump();
      expect(find.text('Already Verified'), findsOneWidget);
      expect(find.byKey(const ValueKey('live-qr')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  test('a pending counter read cannot undo a confirmed close', () async {
    final gate = Completer<Json>();
    final store = SnapshotStore((_, _) => gate.future);
    final pending = store.read('meal_status');
    store.acknowledgeCounter({'counter_id': '1'}, 'H', 'lunch', false);
    gate.complete({'_status': 200, 'counter_id': '1', 'status': 'open'});
    expect((await pending)['status'], 'closed');
    expect(store.counter.value?['status'], 'closed');
  });

  test(
    'counter events reject stale, malformed and unrelated snapshots',
    () async {
      final old = {
        'hostel_id': 'h',
        'counter_id': 'one',
        'status': 'open',
        'updated_at': '2026-12-22T10:00:00Z',
      };
      final closed = {
        ...old,
        'status': 'closed',
        'updated_at': '2026-12-22T10:02:00Z',
      };
      final store = SnapshotStore((_, _) async => {...old, '_status': 200});
      expect(store.acceptEvent(old, 'h'), isTrue);
      expect(store.acceptEvent(closed, 'h'), isTrue);
      expect(store.acceptEvent(old, 'h'), isFalse);
      expect(store.acceptEvent('malformed', 'h'), isFalse);
      expect(
        store.acceptEvent({...old, 'updated_at': '2026-12-22T10:03:00Z'}, 'h'),
        isFalse,
      );
      final dinner = {
        ...old,
        'counter_id': 'two',
        'updated_at': '2026-12-22T10:04:00Z',
      };
      expect(store.acceptEvent(dinner, 'other'), isFalse);
      expect((await store.read('meal_status'))['status'], 'closed');
      expect(store.acceptEvent(dinner, 'h'), isTrue);
      expect(store.acceptEvent(closed, 'h'), isFalse);
      expect(store.counter.value?['counter_id'], 'two');
    },
  );
  testWidgets(
    'a server closure cancels Generate QR even if the cache says open',
    (tester) async {
      var open = true;
      await tester.pumpWidget(
        MaterialApp(
          home: StudentTokenPage(
            netId: 'demo',
            hostelId: 'h',
            readStatus: () async => {
              '_status': 200,
              'status': 'open',
              'counter_id': 'one',
            },
            readScan: (_) async => {
              '_status': 200,
              'scanned': false,
              'counter_open': open,
              if (!open)
                'counter': {
                  'counter_id': 'one',
                  'status': 'closed',
                  'hostel_id': 'h',
                },
            },
          ),
        ),
      );
      await tester.pump();
      open = false;
      await tester.ensureVisible(find.text('Generate QR'));
      await tester.tap(find.text('Generate QR'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Counter CLOSED'), findsOneWidget);
      expect(find.byKey(const ValueKey('live-qr')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
