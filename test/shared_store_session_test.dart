/*
 *   Famedly Matrix SDK
 *   Copyright (C) 2019, 2020 Famedly GmbH
 *
 *   This program is free software: you can redistribute it and/or modify
 *   it under the terms of the GNU Affero General Public License as
 *   published by the Free Software Foundation, either version 3 of the
 *   License, or (at your option) any later version.
 *
 *   This program is distributed in the hope that it will be useful,
 *   but WITHOUT ANY WARRANTY; without even the implied warranty of
 *   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
 *   GNU Affero General Public License for more details.
 *
 *   You should have received a copy of the GNU Affero General Public License
 *   along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'package:test/test.dart';

import 'package:matrix/matrix.dart';
import 'fake_database.dart';

/// Two instances of the app sharing one store and one session, as browser
/// tabs do. Each instance has its own database handle, so its own cache of
/// the stored session, as each tab does.
void main() {
  late Directory dir;
  late String path;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('shared_store');
    path = '${dir.path}/store.sqlite';
  });

  tearDown(() async {
    await dir.delete(recursive: true);
  });

  Future<(Client, _Server)> instance() async {
    final api = _Server(FakeMatrixApi());
    final client = Client(
      'testclient',
      httpClient: api,
      database: await getDatabase(databasePath: path),
      onSoftLogout: (client) => client.refreshAccessToken(),
    );
    await client.checkHomeserver(
      Uri.parse('https://fakeServer.notExisting'),
      checkWellKnown: false,
    );
    await client.init(
      newToken: 'abcd',
      newRefreshToken: 'refresh_abcd',
      newUserID: '@test:fakeServer.notExisting',
      newHomeserver: client.homeserver,
      newDeviceName: 'Text Matrix Client',
      newDeviceID: 'GHTYAJCE',
      waitForFirstSync: false,
    );
    await client.abortSync();
    client.backgroundSync = false;
    return (client, api);
  }

  test('an instance uses the session another instance renewed', () async {
    final (a, _) = await instance();
    final (b, bApi) = await instance();
    // Both have read the stored session, so both have it cached.
    expect(a.accessToken, 'abcd');
    expect(b.accessToken, 'abcd');

    await a.refreshAccessToken();
    await b.refreshAccessToken();

    expect(a.accessToken, 'a_new_token');
    expect(b.accessToken, 'a_new_token');
    // Renewing again with the same refresh token would make the homeserver
    // delete A's new tokens.
    expect(bApi.refreshes, 0);
    await a.dispose(closeDatabase: true);
    await b.dispose(closeDatabase: true);
  });

  test(
      'a refused renewal uses the session another instance renewed '
      'meanwhile, and does not sign out', () async {
    final (a, _) = await instance();
    final (b, bApi) = await instance();
    // A renews while B's request is on its way: the homeserver refuses B.
    bApi.onRefresh = () async {
      await a.refreshAccessToken();
      return {'errcode': 'M_UNKNOWN_TOKEN', 'error': 'Invalid refresh token'};
    };

    await b.refreshAccessToken();

    expect(b.accessToken, 'a_new_token');
    expect(b.isLogged(), true);
    await a.dispose(closeDatabase: true);
    await b.dispose(closeDatabase: true);
  });

  test(
      'a sync refused for an unknown token uses the session another '
      'instance renewed, and keeps the store', () async {
    final (a, _) = await instance();
    final (b, bApi) = await instance();
    await a.refreshAccessToken();
    // The homeserver deleted B's tokens when A renewed.
    bApi.unknownTokenOnSync = true;

    await b.oneShotSync();

    expect(b.accessToken, 'a_new_token');
    expect(b.isLogged(), true);
    final stored = await a.database.getClient('testclient');
    expect(stored?['token'], 'a_new_token');
    await a.dispose(closeDatabase: true);
    await b.dispose(closeDatabase: true);
  });

  Future<void> storeSession(
    Client writer, {
    required String token,
    required String deviceId,
    Duration validFor = const Duration(minutes: 5),
  }) =>
      writer.database.updateClient(
        writer.homeserver.toString(),
        token,
        DateTime.now().add(validFor),
        'refresh_$token',
        writer.userID!,
        deviceId,
        writer.deviceName,
        writer.prevBatch,
        null,
      );

  test(
      'a sync refused for an unknown token does not take the token of a '
      'new sign-in on another device', () async {
    final (a, _) = await instance();
    final (b, bApi) = await instance();
    // Tab A signed out and in again, as a new device.
    await storeSession(a, token: 'other_device_token', deviceId: 'OTHERDEV');
    bApi.unknownTokenOnSync = true;

    await b.oneShotSync();

    expect(b.accessToken, isNot('other_device_token'));
    expect(b.isLogged(), false);
    await a.dispose(closeDatabase: true);
    await b.dispose(closeDatabase: true);
  });

  test('a renewal does not take a stored token about to expire', () async {
    final (a, _) = await instance();
    final (b, bApi) = await instance();
    await storeSession(
      a,
      token: 'nearly_expired',
      deviceId: 'GHTYAJCE',
      validFor: const Duration(seconds: 10),
    );

    await b.refreshAccessToken();

    expect(bApi.refreshes, 1);
    expect(b.accessToken, 'a_new_token');
    await a.dispose(closeDatabase: true);
    await b.dispose(closeDatabase: true);
  });

  test('a sync refused for an unknown token with no newer session signs out',
      () async {
    final (b, bApi) = await instance();
    bApi.unknownTokenOnSync = true;

    await b.oneShotSync();

    expect(b.isLogged(), false);
    await b.dispose(closeDatabase: true);
  });
}

/// The fake homeserver, with the answers these tests need in front of it.
class _Server extends http.BaseClient {
  final FakeMatrixApi inner;
  _Server(this.inner);

  int refreshes = 0;

  /// Answers /refresh instead of the fake when set.
  Future<Map<String, Object?>> Function()? onRefresh;

  /// Answers every sync as a deleted access token.
  bool unknownTokenOnSync = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    if (path.endsWith('/client/v3/refresh')) {
      refreshes++;
      final answer = onRefresh;
      if (answer != null) return _json(await answer(), 401);
    }
    if (unknownTokenOnSync && path.endsWith('/client/v3/sync')) {
      return _json(
        {
          'errcode': 'M_UNKNOWN_TOKEN',
          'error': 'Invalid access token passed.',
          'soft_logout': false,
        },
        401,
      );
    }
    return inner.send(request);
  }

  static http.StreamedResponse _json(Map<String, Object?> body, int status) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(body))),
        status,
        headers: {'content-type': 'application/json'},
      );
}
