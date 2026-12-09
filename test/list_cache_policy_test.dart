import 'package:flutter_test/flutter_test.dart';
import 'package:bbc_reborn/services/list_cache_policy.dart';

void main() {
  final now = DateTime(2026, 12, 4, 18);

  test('bản vừa tải và bản dưới 6 giờ là còn mới', () {
    expect(ListCachePolicy.isFresh(now, now), isTrue);
    expect(
      ListCachePolicy.isFresh(now.subtract(const Duration(hours: 5, minutes: 59)), now),
      isTrue,
    );
  });

  test('đúng 6 giờ và cũ hơn thì phải tải lại', () {
    expect(
      ListCachePolicy.isFresh(now.subtract(const Duration(hours: 6)), now),
      isFalse,
    );
    expect(
      ListCachePolicy.isFresh(now.subtract(const Duration(hours: 7)), now),
      isFalse,
    );
  });

  test('chưa từng tải thành công không được coi là còn mới', () {
    expect(ListCachePolicy.isFresh(null, now), isFalse);
  });

  test('phiên đã mở không gọi lại nguồn chưa ghi nhận, nhưng gọi lại bản quá 6 giờ', () {
    expect(ListCachePolicy.isFreshOrUnchecked(null, now), isTrue);
    expect(
      ListCachePolicy.isFreshOrUnchecked(
        now.subtract(const Duration(hours: 2)),
        now,
      ),
      isTrue,
    );
    expect(
      ListCachePolicy.isFreshOrUnchecked(
        now.subtract(const Duration(hours: 6)),
        now,
      ),
      isFalse,
    );
  });

  test('kéo để làm mới dưới 2 phút không gọi mạng, đủ 2 phút thì gọi', () {
    expect(
      ListCachePolicy.isWithinForceRefreshCooldown(
        now.subtract(const Duration(minutes: 1, seconds: 59)),
        now,
      ),
      isTrue,
    );
    expect(
      ListCachePolicy.isWithinForceRefreshCooldown(
        now.subtract(const Duration(minutes: 2)),
        now,
      ),
      isFalse,
    );
    expect(ListCachePolicy.isWithinForceRefreshCooldown(null, now), isFalse);
  });

  test('mốc 6 giờ quyết định có gọi mạng hay không', () {
    bool shouldRefresh({
      required bool forceRefresh,
      required bool hasCache,
      DateTime? fetchedAt,
    }) {
      return forceRefresh ||
          !hasCache ||
          !ListCachePolicy.isFresh(fetchedAt, now);
    }

    expect(
      shouldRefresh(
        forceRefresh: false,
        hasCache: true,
        fetchedAt: now.subtract(const Duration(hours: 1)),
      ),
      isFalse,
    );
    expect(
      shouldRefresh(
        forceRefresh: false,
        hasCache: true,
        fetchedAt: now.subtract(const Duration(hours: 8)),
      ),
      isTrue,
    );
    expect(
      shouldRefresh(forceRefresh: true, hasCache: true, fetchedAt: now),
      isTrue,
    );
    expect(
      shouldRefresh(forceRefresh: false, hasCache: false, fetchedAt: now),
      isTrue,
    );
  });
}
