/// Khóa cache SQLite cho [LocalDatabaseService.api_daily_cache].
/// RTDB chỉ bị gọi lại khi bản lưu cũ hơn 6 giờ, hoặc khi kéo để làm mới.
class ApiDailyCacheKeys {
  ApiDailyCacheKeys._();

  static const String homePage = 'HomePage';
  static const String grammarList = 'GrammarList';
  static const String anotherSeriesSubKeysHome = 'AS_SubKeys_Home';
  static const String anotherSeriesSubKeysList = 'AS_SubKeys_List';
}
