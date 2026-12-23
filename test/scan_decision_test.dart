import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_finalized/main.dart';

void main() {
  for (final color in ['GREEN', 'ORANGE']) {
    final fresh = <String, dynamic>{
      '_status': 200,
      'status': 'VERIFIED',
      'color': color,
      'scanned_at': '2026-12-23T06:00:00Z',
    };
    test('new $color scan is accepted', () {
      expect(scannerDecision(fresh).accepted, isTrue);
    });
    test('legacy $color retry never authorizes another meal', () {
      final result = scannerDecision(
        {...fresh, 'elapsed_seconds': 0}..remove('scanned_at'),
      );
      expect(result.accepted, isFalse);
      expect(result.color, 'RED');
      expect(result.status, 'ALREADY_SCANNED');
    });
    test('duplicate or ambiguous $color response cannot show success', () {
      for (final row in [
        {...fresh, '_status': 409, 'status': 'ALREADY_SCANNED'},
        {...fresh, '_status': 0},
        {...fresh, 'scanned_at': null},
        {...fresh, 'scanned_at': 'invalid'},
        {...fresh, '_status': 503},
        {...fresh, 'status': 'CLOSED'},
      ]) {
        final decision = scannerDecision(row);
        expect(decision.accepted, isFalse);
        expect(['GREEN', 'ORANGE'], isNot(contains(decision.color)));
      }
    });
  }
}
