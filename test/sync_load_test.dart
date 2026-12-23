import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_finalized/sync.dart';

void main() {
  test(
    '18000 independent stores process simultaneous counter changes and replay',
    () async {
      final clients = List.generate(
        18000,
        (_) => SnapshotStore((_, _) async => {'_status': 0}),
      );
      Json event(int n) => {
        'counter_id': 'lunch',
        'hostel_id': 'H',
        'status': n == 1 ? 'open' : 'closed',
        'updated_at': '2026-12-23T12:00:0${n}Z',
      };
      var expected = 18000;
      for (final n in [1, 2, 1, 2]) {
        final e = event(n);
        int accepted = 0;
        for (final c in clients) {
          if (c.acceptEvent(e, 'H')) accepted++;
        }
        expect(accepted, expected);
        if (n == 2) expected = 0;
      }
      expect(
        clients.where((s) => s.counter.value?['status'] != 'closed'),
        isEmpty,
      );
    },
  );
  test('500ms delayed read, disconnect, then recovery', () async {
    int calls = 0;
    final s = SnapshotStore((_, _) async {
      calls++;
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (calls == 2) return {'_status': 0};
      return {
        '_status': 200,
        'counter_id': 'B',
        'status': calls == 1 ? 'open' : 'closed',
      };
    });
    final replies = await Future.wait(
      List.generate(100, (_) => s.read('meal_status')),
    );
    expect(calls, 1);
    expect(replies.every((x) => x['status'] == 'open'), true);
    expect((await s.read('meal_status'))['_status'], 0);
    expect((await s.read('meal_status'))['status'], 'closed');
  });
}
