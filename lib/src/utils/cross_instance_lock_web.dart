import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

/// Runs [action] while no other instance of the app sharing this store runs
/// an action under the same [name].
///
/// In the browser every tab of the app shares one store and one session, so
/// two tabs can renew the session with the same refresh token. This holds a
/// Web Lock, which is shared by every tab of the origin. Where the browser
/// has no Web Locks, [action] runs unguarded, as before.
Future<T> runExclusiveAcrossInstances<T>(
  String name,
  Future<T> Function() action,
) async {
  final navigator = web.window.navigator;
  if (!(navigator as JSObject).has('locks')) return action();

  late T result;
  Object? error;
  StackTrace? stackTrace;
  await navigator.locks
      .request(
        name,
        ((web.Lock? _) => () async {
              try {
                result = await action();
              } catch (e, s) {
                error = e;
                stackTrace = s;
              }
            }()
                .toJS).toJS,
      )
      .toDart;
  final e = error;
  if (e != null) Error.throwWithStackTrace(e, stackTrace!);
  return result;
}
