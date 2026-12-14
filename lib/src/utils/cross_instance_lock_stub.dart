/// Runs [action] while no other instance of the app sharing this store runs
/// an action under the same [name].
///
/// Outside the browser there is no lock shared between processes, so this
/// only runs [action]. A second instance there, such as a push handler,
/// is covered by the client using a token the other instance stored.
Future<T> runExclusiveAcrossInstances<T>(
  String name,
  Future<T> Function() action,
) =>
    action();
