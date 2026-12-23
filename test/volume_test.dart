import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_finalized/main.dart';

void main() {
  test('18000 distinct synthetic students survive export and import', () {
    final data = [
      ['Username', 'Net ID', 'Hostel', 'Status', 'Time'],
      for (int i = 0; i < 18000; i++)
        [
          'Test $i',
          'S${i.toString().padLeft(6, '0')}',
          'Block ${i % 12}',
          i.isEven ? 'VEG' : 'NON-VEG',
          '07:45 AM',
        ],
    ];

    final bytes = encodeReport(data)!;

    final rows = decodeReport(bytes).values.first;
    expect(rows.length, data.length);
    for (int i = 0; i < data.length; i++) {
      expect(rows[i], data[i], reason: 'row $i');
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
