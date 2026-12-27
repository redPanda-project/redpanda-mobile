/// The crypto state of a test client, kept in memory: what a protocol-24
/// client needs before it dials.
library;

import 'package:redpanda_light_client/redpanda_light_client.dart';

/// Confirms every policy [client] hands over, keeps its key bundles and
/// restores an empty state. Without protocol 24 it does nothing. Returns the
/// bundles, by fingerprint; pass them as [bundles] to a later client that
/// shall know them.
Future<Map<String, StoredBundle>> useMemoryCryptoStore(
  RedPandaClient client, {
  Map<String, StoredBundle>? bundles,
}) async {
  final kept = bundles ?? <String, StoredBundle>{};
  if (!client.keepsCryptoState) return kept;
  client.stateUpdates.listen((update) {
    switch (update) {
      case PolicyStoreRequest():
        client.confirmPolicyPersisted(update.signedPolicy, stored: true);
      case BundleCacheUpdate():
        for (final bundle in update.upserts) {
          kept['${bundle.fingerprint}'] = bundle;
        }
        for (final removed in update.removed) {
          kept.remove('$removed');
        }
      default:
    }
  });
  await client.restoreCryptoState(StoredCryptoState(bundles: [...kept.values]));
  return kept;
}
