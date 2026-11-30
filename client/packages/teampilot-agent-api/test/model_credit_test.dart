import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  group('splitModelCreditText', () {
    test('splits a pure multiplier from no tags', () {
      expect(splitModelCreditText('x0.29 credits'), (
        description: null,
        creditMultiplier: 'x0.29 credits',
      ));
      expect(splitModelCreditText('x0.00'), (
        description: null,
        creditMultiplier: 'x0.00',
      ));
      expect(splitModelCreditText('0.3×'), (
        description: null,
        creditMultiplier: '0.3×',
      ));
    });

    test('splits the multiplier off a tag summary', () {
      expect(splitModelCreditText('Reasoning · Vision · New · 0.50x Credit'), (
        description: 'Reasoning · Vision · New',
        creditMultiplier: '0.50x Credit',
      ));
    });

    test('keeps ordinary descriptions intact', () {
      expect(splitModelCreditText('Vision'), (
        description: 'Vision',
        creditMultiplier: null,
      ));
      expect(splitModelCreditText('A very fast model'), (
        description: 'A very fast model',
        creditMultiplier: null,
      ));
      expect(splitModelCreditText('box'), (
        description: 'box',
        creditMultiplier: null,
      ));
    });

    test('treats empty text as absent', () {
      expect(splitModelCreditText(null), (
        description: null,
        creditMultiplier: null,
      ));
      expect(splitModelCreditText('  '), (
        description: null,
        creditMultiplier: null,
      ));
    });
  });
}
