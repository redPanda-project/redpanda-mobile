/// Which connected node takes which copy of a message, and how the paths of a
/// copy stay away from the nodes taking the copies.
library;

import 'package:redpanda_light_client/src/garlic/onion_router.dart';

/// Nodes hosting mailboxes, by address and by node id.
typedef Hosts = ({Set<String> addresses, Set<String> nodeIds});

/// The node to hand each of [copies] copies to, out of [connected] in their
/// order. The first copy goes to [first]. Every further one goes to a node of
/// its own which hosts no mailbox of the [contact] (it would see the sender and
/// the deposit together), preferably none of our [own] either; if there is no
/// such node, to [first].
List<T> chooseEntries<T>(
  T first,
  Iterable<T> connected, {
  required int copies,
  required String Function(T node) addressOf,
  required String? Function(T node) nodeIdOf,
  required Hosts contact,
  required Hosts own,
}) {
  final firstId = nodeIdOf(first);
  // Without its id no other node is known to be another one.
  if (firstId == null) return List.filled(copies, first);
  final taken = {firstId};
  bool hosts(Hosts mailboxes, T node) =>
      mailboxes.addresses.contains(addressOf(node)) ||
      mailboxes.nodeIds.contains(nodeIdOf(node));
  T next() {
    final free = [
      for (final node in connected)
        if (nodeIdOf(node) case final id?)
          if (!taken.contains(id) && !hosts(contact, node)) node,
    ];
    if (free.isEmpty) return first;
    final node = free.firstWhere(
      (n) => !hosts(own, n),
      orElse: () => free.first,
    );
    taken.add(nodeIdOf(node)!);
    return node;
  }

  return [for (var i = 0; i < copies; i++) i == 0 ? first : next()];
}

/// [select] with [nodes] left out, unless that gives a shorter path than
/// leaving nobody out.
OnionPath pathKeepingOut(
  Set<String> nodes,
  OnionPath Function(Set<String> leftOut) select,
) {
  final usual = select(const {});
  if (nodes.isEmpty) return usual;
  final without = select(nodes);
  return without.length >= usual.length ? without : usual;
}
