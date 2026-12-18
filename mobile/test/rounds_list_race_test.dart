import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

// A Stop watching reload on Active and the reload a tab switch starts can both
// be in flight; the older one landing last emptied the Completed list's own
// rounds (the server filters those by tab, the phone filters the rest).
void main() {
  final src =
      File('lib/screens/casual_rounds_list_screen.dart').readAsStringSync();
  test('only the latest load may write the list', () {
    expect(src, contains('final seq = ++_loadSeq;'));
    expect(src, contains('if (mounted && seq == _loadSeq) {'));
    expect(src, contains('!silent && seq == _loadSeq'));
  });
}
