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
    if (kIsWeb) return Uri.base.origin;
    return 'https://2-29-14-242.sslip.io';
  }

  String? _token;
  String get token => _token ?? '';

  void setToken(String token) => _token = token;
  void clearToken() => _token = null;

  Uri _uri(String path, [Map<String, dynamic>? query]) =>
      Uri.parse('$baseUrl/api$path').replace(queryParameters: query);

  /// Résout une URL d'image en URL absolue chargeable depuis cette app.
  ///
  /// - `/api/media/{id}` (relatif, forme canonique du serveur) → base API + chemin ;
  /// - ancienne URL absolue `/api/media/{id}` quel que soit scheme/hôte/port
  ///   (ex. `http://hôte-interne/api/media/12` figée en base) → reconstruite
  ///   sur la base API courante (https public) ;
  /// - toute autre URL absolue (externe) → inchangée.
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

  String resolveUrl(String url) => resolveMediaUrl(url, baseUrl);

  /// Forme canonique à stocker côté serveur pour un média de l'API :
  /// `/api/media/{id}` (sans variante), ou null si l'URL n'est pas un média interne.
  static String? canonicalMediaPath(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return null;
    final match = RegExp(r'/api/media/(\d+)').firstMatch(uri.path);
    return match == null ? null : '/api/media/${match.group(1)}';
  }

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (_token != null) 'Authorization': 'Bearer $_token',
      };

  Future<dynamic> get(
    String path, {
    Map<String, dynamic>? query,
    bool auth = true,
    bool noCache = false,
    Duration? timeout,
  }) async {
    final headers = auth ? _headers : {'Content-Type': 'application/json'};
    // Paramètre anti-cache : garantit une réponse fraîche du navigateur /
    // WebView lors des rechargements automatiques (les endpoints de données
    // ne doivent jamais afficher un état périmé).
    final effectiveQuery = noCache
        ? {
            ...?query,
            '_ts': DateTime.now().millisecondsSinceEpoch.toString(),
          }
        : query;
    final request =
        _client.get(_uri(path, effectiveQuery), headers: headers);
    final res = await (timeout == null ? request : request.timeout(timeout));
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

  Future<dynamic> delete(String path) async {
    final res = await _client.delete(_uri(path), headers: _headers);
    return _decode(res);
  }

  Future<Map<String, dynamic>> uploadImage(Uint8List bytes,
      {String filename = 'photo.jpg',
      String contentType = 'image/jpeg'}) async {
    final uri = Uri.parse('$baseUrl/api/admin/uploads');
    final request = http.MultipartRequest('POST', uri)
      ..files.add(http.MultipartFile.fromBytes(
        'file',
        bytes,
        filename: filename,
        contentType: MediaType.parse(contentType),
      ));
    if (token.isNotEmpty) {
      request.headers['Authorization'] = 'Bearer $_token';
    }
    final streamed = await _client.send(request);
    final res = await http.Response.fromStream(streamed);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final decoded =
          _tryDecode(utf8.decode(res.bodyBytes));
      if (decoded is Map) {
        return decoded.cast<String, dynamic>();
      }
      throw ApiException('Réponse du serveur illisible', statusCode: res.statusCode);
    }
    final body = _tryDecode(utf8.decode(res.bodyBytes));
    final message = body is Map && body['detail'] != null
        ? body['detail'].toString()
        : 'Erreur serveur (${res.statusCode})';
    throw ApiException(message, statusCode: res.statusCode);
  }

  dynamic _decode(http.Response res) {
    final text = utf8.decode(res.bodyBytes);
    final body = text.isEmpty ? null : _tryDecode(text);
    if (res.statusCode >= 200 && res.statusCode < 300) return body;
    final message = body is Map && body['detail'] != null
        ? body['detail'].toString()
        : 'Erreur serveur (${res.statusCode})';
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