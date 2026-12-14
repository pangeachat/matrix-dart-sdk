import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'package:matrix/matrix_api_lite/utils/logs.dart';

/// How long to wait for another tab to release the lock before running the
/// action without it. A renewal request times out well before this, so only
/// a tab the browser suspended while holding the lock makes others wait
/// this long.
const lockWait = Duration(seconds: 60);

/// Runs [action] while no other instance of the app sharing this store runs
/// an action under the same [name].
///
/// In the browser every tab of the app shares one store and one session, so
/// two tabs can renew the session with the same refresh token. This holds a
/// Web Lock, which is shared by every tab of the origin. Where there are no
/// Web Locks, the browser refuses the request, or the lock is not released
/// within [lockWait], [action] runs unguarded, as before.
Future<T> runExclusiveAcrossInstances<T>(
  String name,
  Future<T> Function() action,
) async {
  if (!globalContext.has('window')) return action();
  final navigator = web.window.navigator;
  if (!(navigator as JSObject).has('locks')) return action();

  var started = false;
  late T result;
  Object? error;
  StackTrace? stackTrace;
  try {
    await navigator.locks
        .request(
          name,
          web.LockOptions(
            signal: web.AbortSignal.timeout(lockWait.inMilliseconds),
          ),
          ((web.Lock? _) => () async {
                started = true;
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
  } catch (e) {
    // Errors from [action] are caught inside, so this is the lock itself.
    if (started) rethrow;
    Logs().w('Could not take the lock "$name"; going on without it', e);
    return action();
  }
  final e = error;
  if (e != null) Error.throwWithStackTrace(e, stackTrace!);
  return result;
}
