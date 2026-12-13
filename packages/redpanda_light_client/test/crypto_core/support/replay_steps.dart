// Which step-wise replay test replays which step of
// `test/golden/fixtures/replay_vectors.json`, by the step's name in the
// vectors.
//
// Each of the three tests selects its steps through its own set here and
// requires a body for exactly these names. `replay_direct_identities_test.dart`
// checks that the three sets together are every step of the vectors, each
// exactly once — so that check is about what the tests really replay.

/// The steps `replay_link_onion_test.dart` replays.
const Set<String> linkOnionReplaySteps = {
  'KeyPair.generate',
  'NodeId.random',
  'ActivePeer.connect (handshake against the scripted reference node)',
  'GarlicBuilder.build plain, hops 0..3',
  'GarlicBuilder.build tagged, hops 0..3',
  'GarlicBuilder.build acked + tagged, hops 0..3, return path hops 3..6',
  'GarlicBuilder.buildRecordStore, hops 0..3',
  'GarlicBuilder.buildRecordLookup, hops 0..3, return path hops 3..5',
  'GarlicBuilder.encryptLayer, hop 2',
  'GarlicBuilder.buildPacket (packet id and padding)',
  'RgbBuilder.build (session tag)',
};

/// The steps `replay_e2e_test.dart` replays.
const Set<String> e2eReplaySteps = {
  'RatchetSession.create creator, then joiner',
  'ratchet a0: alice.encrypt, bob.decrypt',
  'ratchet a1: alice.encrypt, bob.decrypt',
  'ratchet b0: bob.encrypt, alice.decrypt (DH ratchet step at alice: '
      'nonce 12, then fresh key 32)',
  'ratchet a2: alice.encrypt, bob.decrypt (DH ratchet step at bob: '
      'nonce 12, then fresh key 32)',
  'ratchet b1: bob.encrypt, alice.decrypt (DH ratchet step at alice: '
      'nonce 12, then fresh key 32)',
  'MessageCryptoV3.encrypt',
  'MessageCryptoV4.seal',
  'GroupCryptoSession.encrypt x2',
  'GroupCryptoSession.seal',
};

/// The steps `replay_direct_identities_test.dart` replays.
const Set<String> directIdentityReplaySteps = {
  'OHKeypair.generate',
  'Channel.generate',
  'ChannelRendezvous.encryptRecordContent',
  'ChannelRendezvous.buildSignedRecord',
  'RedPandaLightClient.rotateGroupKey (offline admin, one other member)',
};
