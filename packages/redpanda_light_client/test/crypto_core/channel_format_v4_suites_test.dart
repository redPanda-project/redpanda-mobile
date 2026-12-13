// Channel format v4 has fixed sizes (`ChannelRendezvous.authSeedLength`,
// `kEncLength`, `nonceLength`, `tagLength`, `verifyKeyLength`,
// `publicExportLength`, `signatureLength`); the code no longer asks the suites
// for them. This test fails loudly when a suite the root hands out stops
// fitting them, instead of channel ids, `K_enc` or DHT locations changing
// silently after a suite swap.
import 'package:redpanda_light_client/src/crypto/channel_rendezvous.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:test/test.dart';

void main() {
  tearDown(resetCryptoForTesting);

  void expectFormatV4(CryptoRoot root) {
    final aead = root.e2e.aead;
    expect(aead.keyLength, ChannelRendezvous.kEncLength, reason: 'K_enc');
    expect(aead.nonceLength, ChannelRendezvous.nonceLength);
    expect(aead.tagLength, ChannelRendezvous.tagLength);

    final signer = root.signatures.signer;
    final verifier = root.signatures.verifier;
    expect(signer.privateKeyLength, ChannelRendezvous.authSeedLength);
    expect(signer.publicKeyLength, ChannelRendezvous.verifyKeyLength);
    expect(verifier.publicKeyLength, ChannelRendezvous.verifyKeyLength);
    expect(signer.signatureLength, ChannelRendezvous.signatureLength);
    expect(verifier.signatureLength, ChannelRendezvous.signatureLength);

    expect(
      ChannelRendezvous.verifyKeyLength + root.onion.dh.publicKeyLength,
      ChannelRendezvous.publicExportLength,
      reason: 'public export = verify key + ONION DH public key',
    );

    // Channel id, participant ids, record seed and DHT location are SHA-256.
    expect(root.digest.length, 32);
  }

  test('the format constants are the v4 literals', () {
    expect(ChannelRendezvous.authSeedLength, 32);
    expect(ChannelRendezvous.kEncLength, 32);
    expect(ChannelRendezvous.nonceLength, 12);
    expect(ChannelRendezvous.tagLength, 16);
    expect(ChannelRendezvous.verifyKeyLength, 32);
    expect(ChannelRendezvous.publicExportLength, 64);
    expect(ChannelRendezvous.signatureLength, 64);
    expect(ChannelRendezvous.recordSizeBytes, 1024);
    expect(ChannelRendezvous.plaintextLength, 996);
  });

  test('the production root fits channel format v4', () {
    expectFormatV4(crypto);
  });

  test('CryptoRoot.standard fits channel format v4', () {
    expectFormatV4(CryptoRoot.standard());
  });
}
