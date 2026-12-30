// Receive handling of a v4 (ratchet) chat message whose text equals the
// loopback self-test payload (T212). The self-test itself travels as a v3
// envelope with a pending message id (pinned by `t20_loopback_test.dart` and
// `v3_receive_test.dart`); a v4 message from the partner is a chat message
// whatever its text, so it is surfaced and channel-ACKed like any other.

import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/wait_for.dart';
import 'v3_receive_test.dart' show Rig, chat, expectCursorAdvanced, id, settle;

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  test('a v4 chat message with the loopback self-test text is surfaced and '
      'channel-ACKed', () async {
    final rig = await Rig.create();
    rig.batches.add([rig.item(await rig.v4(chat(9, 'loopback self-test')))]);

    final returned = await rig.client.fetchMessages(rig.ownOh);

    expect(returned.map((m) => m.body.text), ['loopback self-test']);
    expect(returned.single.id, HEX.encode(id(9)));
    await waitFor(
      () => rig.depositsToPartner.isNotEmpty,
      description: 'channel-ACK deposit',
    );
    await settle();
    expect(await rig.ackedIds(), [HEX.encode(id(9))]);
    expectCursorAdvanced(rig, 1);
  });
}
