import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a 404 from loadTripleNassau is "none", not a logged error', () {
    final src = File('lib/providers/round_provider.dart').readAsStringSync();
    final at = src.indexOf('Future<void> loadTripleNassau');
    final end = src.indexOf('finally', at);
    final body = src.substring(at, end);
    expect(body, contains('on ApiException catch'));
    expect(body, contains('statusCode == 404'));
    expect(body, contains('_tripleNassauSummary = null'));
  });
}
