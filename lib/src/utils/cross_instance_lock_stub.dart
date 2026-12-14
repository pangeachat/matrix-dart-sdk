/// Runs [action] while no other instance of the app sharing this store runs
/// an action under the same [name].
///
/// Outside the browser one app instance owns its store, so this only runs
/// [action]. See the web version.
Future<T> runExclusiveAcrossInstances<T>(
  String name,
  Future<T> Function() action,
) =>
    action();
