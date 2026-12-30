import 'dart:math';

import 'package:redpanda_light_client/src/crypto/picture_pieces.dart';
import 'package:redpanda_light_client/src/domain/picture_reference.dart';
import 'package:redpanda_light_client/src/garlic/onion_router_v23.dart';
import 'package:redpanda_light_client/src/garlic/onion_router_v24.dart';

/// Picture bytes per piece: what a sealed piece can carry over four hops on
/// protocol 23 and on protocol 24 under any shipped suite, so that a picture
/// split before a switch still fits after it. Four, because a path of
/// protocol 24 can end at the node of the mailbox as one hop more.
int picturePieceSize() => min(
  min(
        const OnionBudgets23().maxPayload(4),
        const OnionBudgets24().maxPayload(4),
      ) -
      PicturePieces.overhead,
  PictureLimits.maxPieceSize,
);
