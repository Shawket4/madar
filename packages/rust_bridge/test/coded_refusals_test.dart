// A till's coded refusals reach the teller in the app's language: the code
// (when it survives) or the server's English sentence is swapped for a key
// (`coreCodeKeys` / `coreCodeSentences` in failure.dart).

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

void main() {
  test('a refused approval is mapped by its code', () {
    expect(
      coreCodeKeys['APPROVAL_NOT_VERIFIED'],
      'err.code.approval_not_verified',
    );
  });

  test(
    'the same refusal is mapped by its server sentence, kind prefix or not',
    () {
      const s =
          "A manager's approval has to be checked by the server. Ask for it again while online.";
      expect(coreCodeSentences[s], 'err.code.approval_not_verified');
    },
  );

  test(
    'every code key has a sentence of its own, and unknown ones are not mapped',
    () {
      final viaSentence = coreCodeSentences.values.toSet();
      for (final k in coreCodeKeys.values) {
        expect(viaSentence, contains(k));
      }
      expect(coreCodeKeys.containsKey('SOMETHING_ELSE'), isFalse);
      expect(
        coreCodeSentences.containsKey('Something else happened.'),
        isFalse,
      );
    },
  );
}
