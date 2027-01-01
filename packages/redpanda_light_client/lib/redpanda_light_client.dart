/// The RedPanda Light Client Core Library.
library;

///
/// This library provides the strictly isolated networking and protocol logic.
/// It must NOT import Flutter or any UI components.

export 'src/client_facade.dart';
export 'src/client/redpanda_light_client.dart';
export 'src/client/isolate_client.dart' hide runWorker;
export 'src/models/connection_status.dart';
export 'src/models/node_id.dart';
export 'src/models/key_pair.dart';
export 'src/logging/logger.dart';
export 'src/diagnostics/diag_catalogue.dart';
export 'src/diagnostics/rp_diag.dart';
export 'src/diagnostics/rp_network.dart';
export 'src/peer_repository.dart';
export 'src/models/peer_stats.dart';
export 'src/models/peer_stats_snapshot.dart';
export 'src/models/discovered_peer.dart';
export 'src/garlic/ack_tag_store.dart';
export 'src/garlic/garlic_builder.dart';
export 'src/garlic/hop_selector.dart';
export 'src/garlic/node_scorer.dart';
export 'src/garlic/onion_router.dart' show OnionBudgets;
export 'src/garlic/onion_router_v24.dart' show OnionBudgets24;
export 'src/garlic/onion_router_v23.dart' show OnionBudgets23;
export 'src/garlic/picture_piece_size.dart' show picturePieceSize;
export 'src/garlic/return_path.dart';
export 'src/garlic/rgb_builder.dart';
export 'src/garlic/session_tag_store.dart';
export 'src/domain/channel.dart';
export 'src/domain/channel_doctor_report.dart';
export 'src/domain/garlic_session_update.dart';
export 'src/domain/group_state.dart';
export 'src/domain/loopback_result.dart';
export 'src/domain/message_body.dart';
export 'src/domain/message_way.dart';
export 'src/domain/picture_updates.dart';
export 'src/domain/oh_descriptor.dart';
export 'src/domain/oh_registration.dart';
export 'src/domain/contact_name_update.dart';
export 'src/domain/pairing_received.dart';
export 'src/domain/picture_reference.dart'
    show
        MailboxPieces,
        PictureFault,
        PictureLimits,
        PicturePlace,
        PictureReference,
        PictureReport,
        PictureStanding,
        PictureStatus,
        ShownPicture,
        UnshownPicture;
export 'src/domain/oh_fetch_status.dart';
export 'src/domain/plain_reason.dart';
export 'src/domain/oh_mailbox_update.dart';
export 'src/domain/counterpart_oh_update.dart';
export 'src/domain/rendezvous_state_update.dart';
export 'src/domain/decrypted_message.dart';
export 'src/domain/received_batch.dart';
export 'src/domain/reverse_garlic_block.dart';
export 'src/domain/routing_ack.dart';
export 'src/domain/send_exceptions.dart';
export 'src/domain/reaction.dart';
export 'src/domain/sign.dart';
export 'src/domain/sign_received.dart';
export 'src/domain/state_update.dart';
export 'src/domain/crypto_state_update.dart';
export 'src/crypto/oh_id.dart';
export 'src/crypto/oh_keypair.dart';
export 'src/crypto/channel_message.dart';
export 'src/crypto/group_control.dart';
export 'src/crypto/group_crypto.dart';
export 'src/crypto/group_intents.dart';
export 'src/crypto/group_ledger.dart'
    show GroupBox, GroupBudgets, GroupIntentOutcome, GroupLedger, GroupReceipt;
export 'src/crypto/group_lines.dart';
export 'src/crypto/message_crypto_v3.dart';
export 'src/crypto/message_crypto_v4.dart';
export 'src/crypto/pairing.dart';
export 'src/crypto/picture_pieces.dart' show PicturePiece, PicturePieces;
export 'src/crypto/ratchet.dart';
export 'src/generated/commands.pb.dart';
export 'src/generated/outbound.pb.dart' hide RoutingAck;
// The crypto core, as far as the app's production code needs it: the ports
// of the current isolate (`crypto.e2e.dh`, `crypto.signatures.signer`,
// `crypto.random`, …) and the exception that the exported protocol classes
// throw. Everything else — ids, port interfaces, key handles, byte helpers,
// `Layer` (which would clash with `Layer` of package:flutter/rendering.dart)
// — stays internal; the app reads results through type inference. The
// testing-only entry points are in `crypto_testing.dart`, which shipped code
// must not import (test/crypto_core/crypto_import_rule_test.dart).
export 'src/crypto/api/api.dart' show AeadAuthenticationException;
export 'src/crypto/crypto_root.dart' show CryptoRoot, crypto;
