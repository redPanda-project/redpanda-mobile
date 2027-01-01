import 'package:redpanda_light_client/src/garlic/entry_choice.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:redpanda_light_client/src/garlic/onion_router.dart';
import 'package:test/test.dart';

typedef Node = ({String address, String? id});

Node node(String address, String? id) => (address: address, id: id);

const Hosts none = (addresses: <String>{}, nodeIds: <String>{});

Hosts at({Set<String> addresses = const {}, Set<String> ids = const {}}) =>
    (addresses: addresses, nodeIds: ids);

final a = node('a:1', 'A');
final b = node('b:1', 'B');
final c = node('c:1', 'C');

List<String> entries(
  List<Node> connected, {
  int copies = 3,
  Hosts contact = none,
  Hosts own = none,
}) => [
  for (final n in chooseEntries(
    connected.first,
    connected,
    copies: copies,
    addressOf: (n) => n.address,
    nodeIdOf: (n) => n.id,
    contact: contact,
    own: own,
  ))
    n.address,
];

void main() {
  test('each copy gets a node of its own, the first the first', () {
    expect(entries([a, b, c]), ['a:1', 'b:1', 'c:1']);
  });

  test('another address of a taken node is no other node', () {
    expect(entries([a, node('a:2', 'A'), b, node('b:2', 'B'), c]), [
      'a:1',
      'b:1',
      'c:1',
    ]);
  });

  test('without enough nodes the rest go to the first', () {
    expect(entries([a]), ['a:1', 'a:1', 'a:1']);
    expect(entries([a, b]), ['a:1', 'b:1', 'a:1']);
    expect(entries([a, node('a:2', 'A')]), ['a:1', 'a:1', 'a:1']);
  });

  test('a node of unknown id takes no further copy, and with an unknown first '
      'one all stay together', () {
    expect(entries([a, node('x:1', null), b]), ['a:1', 'b:1', 'a:1']);
    expect(entries([node('x:1', null), b, c]), ['x:1', 'x:1', 'x:1']);
  });

  test('a host of a mailbox of the contact takes no further copy', () {
    final d = node('d:1', 'D');
    expect(entries([a, b, c, d], contact: at(ids: {'B'}, addresses: {'c:1'})), [
      'a:1',
      'd:1',
      'a:1',
    ]);
  });

  test('the first copy stays where it is, whatever that node hosts', () {
    expect(entries([a, b], copies: 2, contact: at(ids: {'A'})), ['a:1', 'b:1']);
  });

  test('a host of an own mailbox is taken last', () {
    expect(entries([a, b, c], own: at(ids: {'B'})), ['a:1', 'c:1', 'b:1']);
  });

  group('a path with nodes left out', () {
    OnionPath of(int length) => OnionPath([
      for (var i = 0; i < length; i++)
        GarlicHop(
          nodeId: List.filled(20, i),
          encryptionPublicKey: List.filled(32, i),
        ),
    ]);

    test('is taken if it is as long', () {
      final leftOut = of(3);
      final path = pathKeepingOut({
        'A',
      }, (out) => out.isEmpty ? of(3) : leftOut);
      expect(path, same(leftOut));
    });

    test('is not taken if it is shorter', () {
      final usual = of(3);
      final path = pathKeepingOut({'A'}, (out) => out.isEmpty ? usual : of(2));
      expect(path, same(usual));
    });
  });
}
