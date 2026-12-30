import 'package:redpanda_light_client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:test/test.dart';

void main() {
  test('every status of a node has words of its own', () {
    final unexpected = plainReason('something new');
    for (final status in Status.values) {
      final words = plainReason('status $status');
      expect(words, endsWith('.'), reason: status.name);
      expect(words, isNot(contains(status.name)), reason: status.name);
      if (status != Status.OK && status != Status.STATUS_UNSPECIFIED) {
        expect(words, isNot(unexpected), reason: status.name);
      }
    }
    expect(plainReason('status 4'), unexpected);
  });

  test('exception text is not shown', () {
    for (final reason in [
      'error: FormatException: abc',
      'deposit failed: DepositException(abc)',
      'Bad state: abc',
    ]) {
      expect(plainReason(reason), isNot(contains('abc')));
    }
  });

  test('the time of a lost test message stays', () {
    expect(
      plainReason('not received within 60s'),
      'The test message did not arrive within 60 s.',
    );
  });
}
