import '../models/episode.dart';
import '../utils/debug_source_log.dart';
import 'firebase_service.dart';

/// Tái dùng [FirebaseService.getHomePageData] cho favourites.
/// Bản còn mới dưới 6 giờ không gọi thêm RTDB.
///
/// Theo dõi chi phí: Firebase Console → Realtime Database → Usage (downloaded GB);
/// Google Cloud Billing → filter SKU Storage egress sau khi triển khai.
class ApiDailyCacheService {
  static final ApiDailyCacheService _instance = ApiDailyCacheService._internal();
  factory ApiDailyCacheService() => _instance;
  ApiDailyCacheService._internal();

  final FirebaseService _firebase = FirebaseService();

  /// Resolve favourite từ cùng snapshot HomePage (không GET [HomePage.json] thêm).
  Future<List<Episode>> episodesMatchingFavouriteIds(List<String> favouriteIds) async {
    if (favouriteIds.isEmpty) return [];
    debugLogDataSource(
      'Favourites',
      'Resolve favourites via getHomePageData() (shared HomePage cache — no extra GET)',
    );
    final categories = await _firebase.getHomePageData();
    final out = <Episode>[];
    final set = favouriteIds.toSet();
    for (final cat in categories) {
      for (final ep in cat.episodes) {
        final id = ep.id ?? '';
        if (id.isNotEmpty && set.contains(id)) {
          out.add(ep);
        }
      }
    }
    return out;
  }
}
