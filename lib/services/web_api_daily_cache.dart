import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'list_cache_policy.dart';

/// Bản cache web (SharedPreferences), kể cả khi đã quá [ListCachePolicy.maxAge].
class WebApiCacheEntry {
  final String payload;
  final DateTime? fetchedAt;

  const WebApiCacheEntry({required this.payload, this.fetchedAt});
}

/// Cache danh sách trên web (không dùng SQLite).
///
/// [getPayload] chỉ trả dữ liệu còn mới (dưới 6 giờ). [readEntry] trả cả bản cũ
/// để UI vẽ ngay rồi tải lại nền.
class WebApiDailyCache {
  WebApiDailyCache._();

  static String _payloadKey(String cacheKey) => 'web_api_daily_payload_$cacheKey';
  static String _dateKey(String cacheKey) => 'web_api_daily_date_$cacheKey';
  static String _fetchedAtKey(String cacheKey) => 'web_api_daily_fetched_at_$cacheKey';

  static String _today() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  static Future<WebApiCacheEntry?> readEntry(String cacheKey) async {
    final prefs = await SharedPreferences.getInstance();
    final payload = prefs.getString(_payloadKey(cacheKey));
    if (payload == null || payload.isEmpty) return null;
    final iso = prefs.getString(_fetchedAtKey(cacheKey));
    return WebApiCacheEntry(
      payload: payload,
      fetchedAt: iso == null ? null : DateTime.tryParse(iso),
    );
  }

  static Future<String?> getPayload(String cacheKey) async {
    final entry = await readEntry(cacheKey);
    if (entry == null || !ListCachePolicy.isFresh(entry.fetchedAt)) return null;
    return entry.payload;
  }

  static Future<void> putPayload(String cacheKey, String payload) async {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();
    await prefs.setString(_payloadKey(cacheKey), payload);
    await prefs.setString(_fetchedAtKey(cacheKey), now.toIso8601String());
    await prefs.setString(_dateKey(cacheKey), _today());
  }

  static Future<List<String>?> getStringList(String cacheKey) async {
    final payload = await getPayload(cacheKey);
    return _decodeStringList(payload);
  }

  static Future<({List<String> values, DateTime? fetchedAt})?> readStringList(
    String cacheKey,
  ) async {
    final entry = await readEntry(cacheKey);
    if (entry == null) return null;
    final values = _decodeStringList(entry.payload);
    if (values == null) return null;
    return (values: values, fetchedAt: entry.fetchedAt);
  }

  static List<String>? _decodeStringList(String? payload) {
    if (payload == null) return null;
    try {
      final decoded = json.decode(payload);
      if (decoded is List) {
        return decoded.map((e) => e.toString()).toList();
      }
    } catch (_) {}
    return null;
  }

  static Future<void> putStringList(String cacheKey, List<String> values) async {
    await putPayload(cacheKey, json.encode(values));
  }
}
