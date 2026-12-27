import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

final dbProvider = Provider<AppDatabase>((ref) {
  return AppDatabase();
});

final redPandaClientProvider = Provider<RedPandaClient>((ref) {
  return RedPandaIsolateClient(
    seeds: RedPandaLightClient.defaultSeeds,
    // --dart-define=RP_PROTOCOL24=true: speak protocol 24 only.
    protocol24: const bool.fromEnvironment('RP_PROTOCOL24'),
    // --dart-define=RP_SEED_PINS=ip:port=<64 hex>,...: read with it only.
    seedPins: const String.fromEnvironment('RP_SEED_PINS'),
  );
});

/// The crypto policy in effect; nothing without
/// [RedPandaClient.keepsCryptoState]. The app listens from its start on, as
/// the status is published once and then on changes only.
final cryptoPolicyStatusProvider = StreamProvider<CryptoPolicyStatus>((ref) {
  final client = ref.watch(redPandaClientProvider);
  return client.stateUpdates.of<CryptoPolicyStatus>();
});

final connectionStatusProvider = StreamProvider<ConnectionStatus>((ref) {
  final client = ref.watch(redPandaClientProvider);
  return client.connectionStatus;
});

final peerCountProvider = StreamProvider<int>((ref) {
  final client = ref.watch(redPandaClientProvider);
  return client.peerCountStream;
});

final peerStatsSnapshotProvider = StreamProvider<PeerStatsSnapshot>((ref) {
  final client = ref.watch(redPandaClientProvider);
  return client.peerStatsStream;
});

final activePeersProvider = Provider<List<String>>((ref) {
  final snapshot = ref.watch(peerStatsSnapshotProvider);
  return snapshot.value?.activePeerAddresses.toList() ?? [];
});

final connectingPeersProvider = Provider<List<String>>((ref) {
  final snapshot = ref.watch(peerStatsSnapshotProvider);
  return snapshot.value?.connectingPeerAddresses.toList() ?? [];
});

final incomingMessagesProvider = StreamProvider<DecryptedMessage>((ref) {
  final client = ref.watch(redPandaClientProvider);
  return client.incomingMessages;
});
