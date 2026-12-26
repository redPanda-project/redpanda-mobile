/// Another policy of an effective epoch has been seen (MS-CA spec §6.2,
/// rule 1).
final class Equivocation {
  /// The epoch they share.
  final int epoch;

  /// Whether all root signatures of the other one verified; if not, only its
  /// cheap signature is known to be valid. That is no sign of a forgery:
  /// anybody who holds the other policy can use up the full checks of an epoch
  /// with mangled copies, so a suspicion has to be heard of as loudly as a
  /// proof.
  final bool proven;

  const Equivocation(this.epoch, {required this.proven});

  @override
  bool operator ==(Object other) =>
      other is Equivocation && other.epoch == epoch && other.proven == proven;

  @override
  int get hashCode => Object.hash(epoch, proven);

  @override
  String toString() => 'Equivocation(epoch $epoch, proven: $proven)';
}

/// What is known about other policies of an effective epoch: the highest epoch
/// one was seen of, whose full verifications it bounds, and the highest epoch
/// with a proof.
final class EquivocationWatch {
  static const int maxFullChecksPerEpoch = 4;

  int _epoch = 0;
  int _fullChecks = 0;
  int _provenEpoch = 0;

  /// Records a policy whose cheap signature over other bytes of the epoch is
  /// valid. Returns whether to verify it in full, which then counts against
  /// the budget of the epoch.
  bool suspect(int epoch) {
    _advance(epoch);
    if (epoch < _epoch ||
        _provenEpoch == _epoch ||
        _fullChecks == maxFullChecksPerEpoch) {
      return false;
    }
    _fullChecks++;
    return true;
  }

  /// Records a second, fully verified policy of the epoch.
  void proven(int epoch) {
    _advance(epoch);
    if (epoch > _provenEpoch) _provenEpoch = epoch;
  }

  void _advance(int epoch) {
    if (epoch > _epoch) {
      _epoch = epoch;
      _fullChecks = 0;
    }
  }

  Equivocation? get latest =>
      _epoch == 0 ? null : Equivocation(_epoch, proven: _provenEpoch == _epoch);

  /// The proof of the highest epoch; a later suspicion does not remove it.
  Equivocation? get lastProof =>
      _provenEpoch == 0 ? null : Equivocation(_provenEpoch, proven: true);
}
