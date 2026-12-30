import 'package:drift/drift.dart' show CouldNotRollBackException;
import 'package:drift/isolate.dart';
import 'package:drift/native.dart';

/// Whether a failed write is the fault of the storage (full, locked, I/O) and
/// may work later, not of the data written.
bool isStorageError(Object error) {
  var cause = error;
  while (cause is DriftRemoteException) {
    cause = cause.remoteCause;
  }
  if (cause is CouldNotRollBackException) return true;
  // SQLITE_PERM is left out: no later attempt changes it.
  return cause is SqliteException &&
      const {5, 6, 7, 8, 10, 13, 14}.contains(cause.resultCode);
}
