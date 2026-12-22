import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_finalized/main.dart';

void main() {
  const path = String.fromEnvironment('QA_REPORT');
  test('deployed workbook loads, preserves both meal types and exports', () {
    final book = decodeReport(File(path).readAsBytesSync());
    final rows = book['All Students']!;
    expect(rows, hasLength(3));
    expect(rows.skip(1).map((r) => r[2]), unorderedEquals(['VEG', 'NONVEG']));
    expect(decodeReport(encodeReport(rows)!).values.first, rows);
  }, skip: path.isEmpty ? 'Pass a two-student QA_REPORT workbook' : false);
}
