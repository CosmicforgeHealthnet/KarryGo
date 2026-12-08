import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:karryam_chat/src/cfmeet/cfmeet_api.dart';

void main() {
  test(
    'compressed photos use actual MIME and refresh token after storage upload',
    () async {
      final bytes = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 0, 0]);
      var uploaded = false, finalized = false;
      final api = CfMeetApi(
        client: MockClient((request) async {
          if (request.url.host == 'storage.test') {
            expect(request.bodyBytes, bytes);
            expect(request.headers['content-type'], 'image/png');
            uploaded = true;
            return http.Response('', 200);
          }
          if (request.url.path.endsWith('/finalize')) {
            expect(uploaded, isTrue);
            expect(
              request.headers['authorization'],
              'CF-Client-Token renewed-after-upload',
            );
            finalized = true;
            return http.Response('{"state":"READY"}', 200);
          }
          final metadata = jsonDecode(request.body) as Map;
          expect(metadata['mediaType'], 'image/png');
          expect(metadata['size'], bytes.length);
          return http.Response(
            jsonEncode({
              'attachmentId': 'attachment',
              'upload': {
                'method': 'PUT',
                'url': 'https://storage.test/photo',
                'headers': [
                  {'name': 'content-type', 'value': 'image/png'},
                ],
              },
            }),
            201,
          );
        }),
      );
      final id = await api.upload(
        'initial-token',
        'conversation',
        bytes: bytes,
        kind: 'IMAGE',
        mediaType: 'image/jpeg',
        fileName: 'compressed-photo.png',
        currentToken: () async => 'renewed-after-upload',
      );
      expect(id, 'attachment');
      expect(finalized, isTrue);
      api.close();
    },
  );
}
