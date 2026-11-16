import 'dart:convert';
import 'dart:io';

import 'package:carelink_plugin/carelink_exception.dart';
import 'package:nivo_plugins/persistent_http_client.dart';

/// HTTP client for the CareLink Connect (Care Partner Android app) API.
class CareLinkHttp with PersistentHttpClient {
  static const userAgent =
      'Dalvik/2.1.0 (Linux; U; Android 10; Nexus 5X Build/QQ3A.200805.001)';

  Future<dynamic> getJson(
    String url, {
    String? accessToken,
    String? magIdentifier,
  }) async {
    final text = await _send(
      'GET',
      url,
      accessToken: accessToken,
      magIdentifier: magIdentifier,
    );
    return text.trim().isEmpty ? null : jsonDecode(text);
  }

  Future<dynamic> postJson(
    String url,
    Map<String, dynamic> body, {
    String? accessToken,
    String? magIdentifier,
  }) async {
    final text = await _send(
      'POST',
      url,
      body: jsonEncode(body),
      contentType: 'application/json',
      accessToken: accessToken,
      magIdentifier: magIdentifier,
    );
    return text.trim().isEmpty ? null : jsonDecode(text);
  }

  Future<Map<String, dynamic>> postForm(
    String url,
    Map<String, String> fields, {
    String? magIdentifier,
  }) async {
    final text = await _send(
      'POST',
      url,
      body: Uri(queryParameters: fields).query,
      contentType: 'application/x-www-form-urlencoded',
      magIdentifier: magIdentifier,
    );
    final decoded = jsonDecode(text);
    if (decoded is! Map<String, dynamic>) {
      throw CareLinkException('Unexpected token response from CareLink');
    }
    return decoded;
  }

  Future<String> _send(
    String method,
    String url, {
    String? body,
    String contentType = 'application/json',
    String? accessToken,
    String? magIdentifier,
  }) async {
    try {
      final target = Uri.parse(url);
      final request = method == 'GET'
          ? await httpClient.getUrl(target)
          : await httpClient.postUrl(target);
      request.headers.set('accept', 'application/json');
      request.headers.set('user-agent', userAgent);
      if (body != null) {
        request.headers.set('content-type', contentType);
      }
      if (magIdentifier != null && magIdentifier.isNotEmpty) {
        request.headers.set('mag-identifier', magIdentifier);
      }
      if (accessToken != null && accessToken.isNotEmpty) {
        request.headers.set('authorization', 'Bearer $accessToken');
      }
      if (body != null) {
        request.write(body);
      }
      final response = await request.close();
      final text = await response.transform(utf8.decoder).join();
      if (response.statusCode >= 400) {
        throw CareLinkException(
          'CareLink HTTP ${response.statusCode}',
          statusCode: response.statusCode,
        );
      }
      return text;
    } on SocketException catch (e) {
      throw CareLinkException('Network error: $e');
    } on FormatException catch (e) {
      throw CareLinkException('Invalid response from CareLink: ${e.message}');
    }
  }
}
