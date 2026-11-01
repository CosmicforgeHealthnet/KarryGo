import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

/// Uploads a photo or PDF as evidence for one support case.
///
/// Customer service checks the customer owns the case and returns a
/// short-lived upload grant; the file then goes straight to the media service
/// with that grant. The returned media reference is attached to the case
/// through [SupportApi.addEvidence].
class EvidenceUploader {
  EvidenceUploader({required ApiCoreConfig customerConfig, http.Client? client})
    : _config = customerConfig,
      _client = client ?? http.Client();

  final ApiCoreConfig _config;
  final http.Client _client;

  static const maxBytes = 10 << 20;
  static const supportedMimeTypes = {'image/jpeg', 'image/png', 'image/webp', 'application/pdf'};

  /// Returns the media reference to attach to the complaint.
  Future<String> upload({
    required String accessToken,
    required String complaintId,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    if (!supportedMimeTypes.contains(mimeType)) {
      throw const ApiException(code: ApiErrorCode.validationFailed, message: 'Use a photo or a PDF.');
    }
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw const ApiException(code: ApiErrorCode.validationFailed, message: 'Files must be under 10 MB.');
    }
    try {
      final sessionResponse = await _client.post(
        _config.uri('/media-upload-sessions'),
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          'Authorization': 'Bearer $accessToken',
          'Idempotency-Key': _uuid(),
        },
        body: jsonEncode({
          'purpose': 'DISPUTE_ATTACHMENT',
          'source_authority': 'SUPPORT_DISPUTE',
          'source_ref': complaintId,
          'mime_type': mimeType,
          'byte_size': bytes.length,
        }),
      );
      final session = _data(sessionResponse);

      final uploadResponse = await _client.post(
        Uri.parse(session['upload_url'].toString()),
        headers: {
          'Content-Type': mimeType,
          'X-Declared-Size': '${bytes.length}',
          'X-Declared-Checksum-SHA256': sha256.convert(bytes).toString(),
          'X-Upload-Authorization-ID': session['upload_session_id'].toString(),
          'X-Upload-Token': session['upload_token'].toString(),
        },
        body: bytes,
      );
      if (uploadResponse.statusCode < 200 || uploadResponse.statusCode >= 300) {
        throw ApiException(
          code: 'upload_failed',
          message: 'The file could not be uploaded. Please try again.',
          statusCode: uploadResponse.statusCode,
        );
      }
      return session['media_ref'].toString();
    } on ApiException {
      rethrow;
    } catch (error) {
      throw ApiException.network(error);
    }
  }

  Map<String, dynamic> _data(http.Response response) {
    final decoded = response.body.isEmpty ? const {} : jsonDecode(response.body);
    final map = decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{};
    if (response.statusCode < 200 || response.statusCode >= 300 || map['success'] != true) {
      throw ApiException.fromErrorEnvelope(map, statusCode: response.statusCode);
    }
    final data = map['data'];
    return data is Map ? Map<String, dynamic>.from(data) : const {};
  }

  static final _random = Random.secure();

  /// The session endpoint requires a UUID v4 idempotency key.
  static String _uuid() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
        '${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}
