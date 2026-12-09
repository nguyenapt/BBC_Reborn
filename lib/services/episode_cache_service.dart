import 'package:flutter/foundation.dart';
import '../models/episode.dart';
import '../utils/debug_source_log.dart';
import 'firebase_service.dart';
import 'list_cache_policy.dart';
import 'local_database_service.dart';

class EpisodeCacheService {
  static final EpisodeCacheService _instance = EpisodeCacheService._internal();
  factory EpisodeCacheService() => _instance;
  EpisodeCacheService._internal();

  final LocalDatabaseService _db = LocalDatabaseService();

  Future<List<Episode>> readCachedCategoryEpisodes(String category, int year) async {
    if (kIsWeb) return const [];
    return _db.getEpisodesByCategoryYear(category, year);
  }

  Future<DateTime?> categoryFetchedAt(String category, int year) async {
    if (kIsWeb) return null;
    return _db.getCategoryLastFetched(category, year);
  }

  Future<List<Episode>> getCategoryEpisodes(
    String category,
    int year, {
    bool forceRefresh = false,
  }) async {
    if (kIsWeb) {
      debugLogDataSource(
        'Category',
        '$category/$year | Web — RTDB (no SQLite)',
      );
      return FirebaseService.getCategoryData(category, year);
    }

    final cached = await _db.getEpisodesByCategoryYear(category, year);
    final lastFetched = await _db.getCategoryLastFetched(category, year);
    final fresh = !forceRefresh &&
        cached.isNotEmpty &&
        ListCachePolicy.isFresh(lastFetched);

    if (fresh) {
      debugLogDataSource(
        'Category',
        '$category/$year | SQLite episodes (fresh <${ListCachePolicy.maxAge.inHours}h) — skip RTDB',
      );
      return cached;
    }

    try {
      debugLogDataSource(
        'Category',
        '$category/$year | RTDB REST GET .../$category/$year.json',
      );
      final apiEpisodes = await FirebaseService.getCategoryData(category, year);
      // Response rỗng không đánh dấu đã tải, để lần sau còn thử lại.
      // insert (ignore) thêm episode mới, không ghi đè hàng cũ (giữ transcript).
      if (apiEpisodes.isNotEmpty) {
        await _db.insertEpisodesIfMissing(category, year, apiEpisodes);
        await _db.upsertCategoryFetch(category, year, DateTime.now());
      }
    } catch (e) {
      debugPrint('Error fetching category $category/$year: $e');
    }

    final refreshed = await _db.getEpisodesByCategoryYear(category, year);
    return refreshed.isNotEmpty ? refreshed : cached;
  }

  Future<List<Episode>> getCategoryEpisodesWithoutYear(
    String category, {
    bool forceRefresh = false,
  }) async {
    if (kIsWeb) {
      debugLogDataSource(
        'Category',
        '$category (no year) | Web — RTDB (no SQLite)',
      );
      return FirebaseService.getCategoryDataWithoutYear(category);
    }

    final year = LocalDatabaseService.noYear;
    final cached = await _db.getEpisodesByCategoryYear(category, year);
    final lastFetched = await _db.getCategoryLastFetched(category, year);
    final fresh = !forceRefresh &&
        cached.isNotEmpty &&
        ListCachePolicy.isFresh(lastFetched);

    if (fresh) {
      debugLogDataSource(
        'Category',
        '$category (no year) | SQLite episodes (fresh <${ListCachePolicy.maxAge.inHours}h) — skip RTDB',
      );
      return cached;
    }

    try {
      debugLogDataSource(
        'Category',
        '$category (no year) | RTDB REST GET .../$category.json',
      );
      final apiEpisodes = await FirebaseService.getCategoryDataWithoutYear(category);
      if (apiEpisodes.isNotEmpty) {
        await _db.insertEpisodesIfMissing(category, year, apiEpisodes);
        await _db.upsertCategoryFetch(category, year, DateTime.now());
      }
    } catch (e) {
      debugPrint('Error fetching category $category: $e');
    }

    final refreshed = await _db.getEpisodesByCategoryYear(category, year);
    return refreshed.isNotEmpty ? refreshed : cached;
  }

  /// Gộp `/{category}/{year}.json` cho năm hiện tại và [yearsBack] năm trước (trùng id gộp một).
  Future<List<Episode>> getCategoryEpisodesYearMerged(
    String category, {
    int yearsBack = 1,
    bool forceRefresh = false,
  }) async {
    final currentYear = DateTime.now().year;
    final lists = await Future.wait([
      for (var i = 0; i <= yearsBack; i++)
        () async {
          final year = currentYear - i;
          try {
            return await getCategoryEpisodes(
              category,
              year,
              forceRefresh: forceRefresh,
            );
          } catch (e) {
            debugPrint('getCategoryEpisodesYearMerged $category/$year: $e');
            return <Episode>[];
          }
        }(),
    ]);
    final unique = <String, Episode>{};
    for (final list in lists) {
      for (final e in list) {
        final key =
            e.id ?? '${e.episodeName}-${e.publishedDate.toIso8601String()}';
        unique[key] = e;
      }
    }
    final merged = unique.values.toList()
      ..sort((a, b) => b.publishedDate.compareTo(a.publishedDate));
    return merged;
  }

  /// Slot cố định trên Another Series: hầu hết dùng `/CAT.json`; **BSA** dùng `/BSA/{year}.json`.
  Future<List<Episode>> getAnotherSeriesFixedCategoryEpisodes(
    String category, {
    bool forceRefresh = false,
  }) async {
    if (category == 'BSA') {
      return getCategoryEpisodesYearMerged(
        category,
        forceRefresh: forceRefresh,
      );
    }
    return getCategoryEpisodesWithoutYear(category, forceRefresh: forceRefresh);
  }

  Future<List<Episode>> readCachedAnotherSeriesSubEpisodes(
    String sub, {
    required bool forHomePage,
  }) async {
    if (kIsWeb) return const [];
    final cacheCategory = forHomePage ? 'AS|home|$sub' : 'AS|list|$sub';
    return _db.getEpisodesByCollectionKey(cacheCategory);
  }

  Future<List<Episode>> readCachedAnotherSeriesFixedCategoryEpisodes(
    String category,
  ) async {
    if (category == 'BSA') {
      final currentYear = DateTime.now().year;
      final lists = await Future.wait([
        readCachedCategoryEpisodes(category, currentYear),
        readCachedCategoryEpisodes(category, currentYear - 1),
      ]);
      final unique = <String, Episode>{};
      for (final list in lists) {
        for (final episode in list) {
          final key = episode.id ??
              '${episode.episodeName}-${episode.publishedDate.toIso8601String()}';
          unique[key] = episode;
        }
      }
      final merged = unique.values.toList()
        ..sort((a, b) => b.publishedDate.compareTo(a.publishedDate));
      return merged;
    }
    return readCachedCategoryEpisodes(category, LocalDatabaseService.noYear);
  }

  /// Another Series: slim `List/HomePage/AS/{sub}` vs `List/AS/{sub}` — cache tách biệt.
  Future<List<Episode>> getAnotherSeriesSubEpisodes(
    String sub, {
    required bool forHomePage,
    bool forceRefresh = false,
  }) async {
    final cacheCategory =
        forHomePage ? 'AS|home|$sub' : 'AS|list|$sub';

    if (kIsWeb) {
      debugLogDataSource(
        'Category',
        '$cacheCategory (Another Series) | Web — RTDB (no SQLite)',
      );
      final slim = await FirebaseService.getAnotherSeriesListEpisodes(
        sub,
        forHomePage: forHomePage,
      );
      // Nếu node List/AS chưa sẵn sàng hoặc rỗng, fallback sang tree đầy đủ AS/{sub}.
      if (slim.isNotEmpty) return slim;
      return FirebaseService.getAnotherSeriesFullBulk(sub);
    }

    // Lưu entity episode theo `id` một lần (episodes table),
    // và lưu membership + thứ tự theo collection_key (collection tables).
    final lastFetched = await _db.getCollectionLastFetched(cacheCategory);
    final cached = await _db.getEpisodesByCollectionKey(cacheCategory);
    final fresh = !forceRefresh &&
        cached.isNotEmpty &&
        ListCachePolicy.isFresh(lastFetched);

    if (fresh) {
      debugLogDataSource(
        'Category',
        '$cacheCategory | SQLite episodes (fresh <${ListCachePolicy.maxAge.inHours}h) — skip RTDB',
      );
      return cached;
    }

    try {
      debugLogDataSource(
        'Category',
        '$cacheCategory | RTDB Another Series slim list',
      );
      final apiEpisodes = await FirebaseService.getAnotherSeriesListEpisodes(
        sub,
        forHomePage: forHomePage,
      );
      final resolved = apiEpisodes.isNotEmpty
          ? apiEpisodes
          : await FirebaseService.getAnotherSeriesFullBulk(sub);
      // Response rỗng không đánh dấu đã tải, để lần sau còn thử lại.
      // insert (ignore) thêm episode mới, không ghi đè transcript đã lưu.
      if (resolved.isNotEmpty) {
        await _db.insertEpisodesIfMissing(
          sub,
          LocalDatabaseService.noYear,
          resolved,
        );
        await _db.replaceCollectionItems(
          collectionKey: cacheCategory,
          episodeIds: resolved.map((e) => e.resolvedStorageId).toList(),
        );
        await _db.upsertCollectionFetch(cacheCategory, DateTime.now());
        final refreshedNow = await _db.getEpisodesByCollectionKey(cacheCategory);
        return refreshedNow.isNotEmpty ? refreshedNow : resolved;
      }
    } catch (e) {
      debugPrint('Error fetching Another Series $cacheCategory: $e');
    }

    final refreshed = await _db.getEpisodesByCollectionKey(cacheCategory);
    return refreshed.isNotEmpty ? refreshed : cached;
  }
}
