// What the fetch path does with the picture fields while nothing handles them
// yet, over the scripted node of `v3_receive_test.dart`.

import 'dart:typed_data';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/domain/picture_reference.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/wait_for.dart';
import 'v3_receive_test.dart';

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  test('a picture shows its caption; a report is neither shown nor '
      'acknowledged', () async {
    final rig = await Rig.create();
    final report = ChannelMessage(
      messageId: id(1),
      timestampMs: 1,
      content: '',
      pictureReport: PictureReport([
        PictureStatus(id: Uint8List(16), standing: PictureStanding.complete),
      ]),
    );
    final picture = ChannelMessage(
      messageId: id(2),
      timestampMs: 2,
      content: 'caption',
      picture: ShownPicture(
        key: Uint8List(32),
        size: 600,
        sha256: Uint8List(32),
        place: MailboxPieces(id: Uint8List(16), count: 3, pieceSize: 256),
      ),
    );
    rig.batches.add([
      rig.item(await rig.v4(report)),
      rig.item(await rig.v4(picture)),
    ]);

    final returned = await rig.client.fetchMessages(rig.ownOh);
    await waitFor(
      () => rig.depositsToPartner.isNotEmpty,
      description: 'the channel-ACK',
    );
    await settle();

    expect(returned.map((m) => m.body.text), ['caption']);
    expect(await rig.ackedIds(), ['02' * 16]);
  });
}
