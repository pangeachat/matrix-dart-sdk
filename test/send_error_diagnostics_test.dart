import 'package:http/http.dart' show Response;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'package:matrix/matrix.dart';
import 'fake_client.dart';

void main() {
  group('unexpectedResponse', () {
    MatrixApi apiAnswering(Response response) => MatrixApi(
          homeserver: Uri.parse('https://fakeserver.notexisting'),
          httpClient: MockClient((_) async => response),
        );

    test('names the status and content type, not the body', () async {
      final api = apiAnswering(
        Response(
          '<html>secret@example.com</html>',
          502,
          headers: {'content-type': 'text/html; charset=utf-8'},
        ),
      );
      await expectLater(
        api.getVersions(),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            'Exception: http error response (status 502, content-type text/html)',
          ),
        ),
      );
    });

    test('says none when there is no content type', () async {
      final api = apiAnswering(Response('', 503));
      await expectLater(
        api.getVersions(),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            'Exception: http error response (status 503, content-type none)',
          ),
        ),
      );
    });

    test('still throws MatrixException for a 4xx Matrix error', () async {
      final api = apiAnswering(
        Response('{"errcode":"M_LIMIT_EXCEEDED","error":"slow down"}', 429),
      );
      await expectLater(
        api.getVersions(),
        throwsA(isA<MatrixException>()),
      );
    });
  });

  group('lastSendEventFailure', () {
    late Client client;
    late Room room;

    setUp(() async {
      client = await getClient();
      room = Room(id: '!1234:example.com', client: client);
    });

    tearDown(() => client.dispose(closeDatabase: true));

    test('keeps the error of a send that returned null', () async {
      // The fake homeserver answers an unknown txid with M_UNRECOGNIZED.
      final eventId = await room.sendTextEvent('hello', txid: 'failedtxid');
      expect(eventId, isNull);
      final failure = room.lastSendEventFailure;
      expect(failure?.txid, 'failedtxid');
      expect(
        failure?.error,
        isA<MatrixException>()
            .having((e) => e.errcode, 'errcode', 'M_UNRECOGNIZED'),
      );
    });

    test('is not set by a send that succeeded', () async {
      final eventId = await room.sendTextEvent('hello', txid: '1234');
      expect(eventId, isNotNull);
      expect(room.lastSendEventFailure, isNull);
    });
  });
}
