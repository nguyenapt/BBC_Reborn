/// Danh sách Home, category, grammar, sub key AS: hiện cache ngay,
/// chỉ gọi RTDB khi bản lưu cũ hơn [maxAge] hoặc người dùng kéo để làm mới.
class ListCachePolicy {
  ListCachePolicy._();

  static const Duration maxAge = Duration(hours: 6);

  /// Kéo để làm mới bỏ qua mốc 6 giờ, nhưng không gọi lại RTDB nếu vừa tải
  /// thành công trong khoảng này.
  static const Duration minForceRefreshInterval = Duration(minutes: 2);

  static bool isFresh(DateTime? fetchedAt, [DateTime? now]) {
    if (fetchedAt == null) return false;
    final clock = now ?? DateTime.now();
    return clock.difference(fetchedAt) < maxAge;
  }

  /// Kéo để làm mới: còn trong [minForceRefreshInterval] thì không gọi mạng.
  /// Chưa có lần tải thành công thì vẫn gọi.
  static bool isWithinForceRefreshCooldown(DateTime? fetchedAt, [DateTime? now]) {
    if (fetchedAt == null) return false;
    final clock = now ?? DateTime.now();
    return clock.difference(fetchedAt) < minForceRefreshInterval;
  }

  /// Phiên màn hình đã có dữ liệu: năm/nguồn chưa từng tải thành công (null)
  /// không bị gọi lại cho đến khi kéo để làm mới. Bản đã ghi nhận thì chỉ bỏ
  /// qua mạng khi còn trong [maxAge].
  static bool isFreshOrUnchecked(DateTime? fetchedAt, [DateTime? now]) {
    return fetchedAt == null || isFresh(fetchedAt, now);
  }
}
