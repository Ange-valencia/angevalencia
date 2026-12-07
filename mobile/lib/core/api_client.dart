import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

class ApiException implements Exception {
  final String message;
  final int statusCode;

  ApiException(this.message, {this.statusCode = 0});

  @override
  String toString() => message;
}

class ApiClient {
  ApiClient({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static String get baseUrl {
    const fromEnv = String.fromEnvironment('API_URL');
    if (fromEnv.isNotEmpty) return fromEnv;
    // UI web : même origine que la page (https://2-29-14-242.sslip.io).
    // Évite les appels cross-origin et suit automatiquement le domaine servi.
    if (kIsWeb) return Uri.base.origin;
    return 'https://2-29-14-242.sslip.io';
  }

  String? _token;
  String get token => _token ?? '';

  void setToken(String token) => _token = token;
  void clearToken() => _token = null;

  Uri _uri(String path, [Map<String, dynamic>? query]) =>
      Uri.parse('$baseUrl/api$path').replace(queryParameters: query);

  /// Résout une URL d'image en URL absolue chargeable depuis cette app :
  /// `/api/media/{id}` (relatif ou ancienne absolue quel que soit le
  /// scheme/hôte figé) est reconstruite sur la base API courante ;
  /// toute autre URL absolue (externe) est inchangée.
  static String resolveMediaUrl(String url, String base) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return trimmed;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return trimmed;
    final match = RegExp(r'/api/media/\d+').firstMatch(uri.path);
    if (match != null) {
      final path = match.group(0)!;
      final query = uri.query.isEmpty ? '' : '?${uri.query}';
      return '$base$path$query';
    }
    if (uri.hasScheme) return trimmed;
    if (trimmed.startsWith('/')) return '$base$trimmed';
    return trimmed;
  }

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (_token != null) 'Authorization': 'Bearer $_token',
      };

  Future<dynamic> get(String path, {Map<String, dynamic>? query, bool auth = true}) async {
    final headers = auth ? _headers : {'Content-Type': 'application/json'};
    final res = await _client.get(_uri(path, query), headers: headers);
    return _decode(res);
  }

  Future<dynamic> post(String path, {Object? body, bool auth = true}) async {
    final headers = auth ? _headers : {'Content-Type': 'application/json'};
    final res = await _client.post(_uri(path),
        headers: headers, body: jsonEncode(body ?? {}));
    return _decode(res);
  }

  Future<dynamic> put(String path, {Object? body}) async {
    final res =
        await _client.put(_uri(path), headers: _headers, body: jsonEncode(body ?? {}));
    return _decode(res);
  }

  /// Envoi d'image en multipart (photo jointe à un message de l'Assistance).
  /// [path] complet après `/api`, ex. `/chat/upload`. Renvoie `{id, url}`.
  Future<Map<String, dynamic>> uploadImage(String path, Uint8List bytes,
      {String filename = 'photo.jpg',
      String contentType = 'image/jpeg'}) async {
    final request = http.MultipartRequest('POST', _uri(path))
      ..headers['Authorization'] = 'Bearer $_token'
      ..files.add(http.MultipartFile.fromBytes(
        'file',
        bytes,
        filename: filename,
        contentType: MediaType.parse(contentType),
      ));
    final streamed = await _client.send(request);
    final res = await http.Response.fromStream(streamed);
    return (_decode(res) as Map).cast<String, dynamic>();
  }

  dynamic _decode(http.Response res) {
    final text = utf8.decode(res.bodyBytes);
    final body = text.isEmpty ? null : _tryDecode(text);
    if (res.statusCode >= 200 && res.statusCode < 300) return body;
    final message = body is Map && body['detail'] != null
        ? body['detail'].toString()
        : 'Une erreur est survenue. Réessayez.';
    throw ApiException(message, statusCode: res.statusCode);
  }

  dynamic _tryDecode(String text) {
    try {
      return jsonDecode(text);
    } catch (_) {
      return text;
    }
  }
}

/// Message affiché si un client essaie d'utiliser un code déjà utilisé.
const String kUniqueCodeUsedMessage = 'Ce code a déjà été utilisé';

/// Vérifie qu'un code unique CMD-XXXX n'est pas déjà utilisé.
/// Lève [ApiException] avec [kUniqueCodeUsedMessage] si le code existe déjà.
Future<bool> checkUniqueCode(ApiClient api, String code) async {
  await api.post('/orders/check-unique-code', body: {'code': code.trim()});
  return true;
}
