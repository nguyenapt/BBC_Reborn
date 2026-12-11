import 'package:flutter/material.dart';
import 'dart:math';
import 'dart:async';
import '../services/audio_player_service.dart';
import '../models/category.dart';
import '../models/episode_learning_progress.dart';
import '../models/episode.dart';
import '../models/vocabulary_item.dart';
import '../services/list_cache_policy.dart';
import '../services/firebase_service.dart';
import '../services/episode_cache_service.dart';
import '../services/language_manager.dart';
import '../services/image_cache_service.dart';
import '../services/episode_detail_open_helper.dart';
import '../services/learning_progress_service.dart';
import '../services/saved_grammar_service.dart';
import '../services/vocabulary_service.dart';
import '../services/vocabulary_practice_service.dart';
import '../widgets/category_group_box.dart';
import '../widgets/heart_widget.dart';
import '../widgets/home_learning_dashboard.dart';
import '../widgets/streak_widget.dart';
import '../widgets/daily_goal_widget.dart';
import '../widgets/other_programs_category_widget.dart';
import '../utils/category_names.dart';
import '../utils/responsive_layout.dart';
import '../utils/user_facing_error.dart';
import 'categories_screen.dart';
import 'grammar_screen.dart';
import 'episode_search_screen.dart';
import 'vocabulary_practice_screen.dart';
import 'saved_screen.dart';
import '../widgets/floating_bottom_nav_bar.dart';

class HomePage extends StatefulWidget {
  final Function(String)? onNavigateToCategory;
  final Function(String)? onNavigateToGrammar;
  final VoidCallback? onNavigateToMyHubDailyGoal;

  const HomePage({
    super.key,
    this.onNavigateToCategory,
    this.onNavigateToGrammar,
    this.onNavigateToMyHubDailyGoal,
  });

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final FirebaseService _firebaseService = FirebaseService();
  final EpisodeCacheService _episodeCacheService = EpisodeCacheService();
  final LanguageManager _languageManager = LanguageManager();
  final LearningProgressService _learningProgress = LearningProgressService();
  final VocabularyService _vocabularyService = VocabularyService();
  final VocabularyPracticeService _vocabPracticeService = VocabularyPracticeService();
  final SavedGrammarService _savedGrammarService = SavedGrammarService();
  List<Category> _categories = [];
  List<Category> _anotherSeriesCategories = [];
  Category? _bsaCategory;
  bool _isLoading = true;
  bool _extrasLoading = false;
  int _loadGeneration = 0;
  Future<void>? _loadInFlight;
  String? _error;
  late final String _heroImageAsset;
  static String? _sessionHeroImageAsset;
  Episode? _continueEpisode;
  EpisodeLearningProgress? _continueProgress;
  VocabularyItem? _wordOfTheDay;

  static const List<String> _heroImageAssets = [
    'assets/images/hero/cta_modern.png',
    // Add more images here, e.g.
     'assets/images/hero/hero_01.png',
     'assets/images/hero/hero_02.png',
     'assets/images/hero/hero_03.png',
  ];

  @override
  void initState() {
    super.initState();
    _sessionHeroImageAsset ??= _pickHeroImageForSession(_heroImageAssets);
    _heroImageAsset = _sessionHeroImageAsset!;
    _learningProgress.addListener(_onLearningProgressChanged);
    _vocabularyService.addListener(_onLearningProgressChanged);
    unawaited(_bootstrapLearningDashboard());
    _loadData();
  }

  Future<void> _bootstrapLearningDashboard() async {
    await Future.wait([
      _vocabularyService.initialize(),
      _vocabPracticeService.initialize(),
      _learningProgress.initialize(),
    ]);
    await _refreshWordOfTheDay();
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _refreshWordOfTheDay() async {
    final items = _vocabularyService.savedVocabularies;
    final word = await _vocabPracticeService.pickWordOfTheDayCached(items);
    if (mounted) {
      _wordOfTheDay = word;
    }
  }

  @override
  void dispose() {
    _learningProgress.removeListener(_onLearningProgressChanged);
    _vocabularyService.removeListener(_onLearningProgressChanged);
    super.dispose();
  }

  Future<void> _loadData({bool forceRefresh = false}) {
    final inFlight = _loadInFlight;
    if (inFlight != null) return inFlight;
    late final Future<void> run;
    run = _loadDataBody(forceRefresh: forceRefresh).whenComplete(() {
      if (identical(_loadInFlight, run)) _loadInFlight = null;
    });
    _loadInFlight = run;
    return run;
  }

  Future<void> _loadDataBody({bool forceRefresh = false}) async {
    final generation = ++_loadGeneration;
    CachedHomePage? cached;
    try {
      cached = await _firebaseService.readCachedHomePage();
    } catch (e) {
      print('Home cache read failed: $e');
    }
    if (!mounted || generation != _loadGeneration) return;

    final fetchedAt = cached?.fetchedAt;
    final hasCache = cached != null && cached.categories.isNotEmpty;
    final shouldRefresh =
        forceRefresh || !hasCache || !ListCachePolicy.isFresh(fetchedAt);

    if (hasCache) {
      print('Loaded ${cached.categories.length} categories from cache');
      _preloadImages(cached.categories, const <Category>[]);
      setState(() {
        _categories = cached!.categories;
        _isLoading = false;
        _error = null;
      });
      unawaited(_resolveContinueEpisode());
    } else {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    if (forceRefresh &&
        hasCache &&
        ListCachePolicy.isWithinForceRefreshCooldown(fetchedAt)) {
      return;
    }

    final extrasFuture = _loadHomeExtras(generation, forceRefresh: shouldRefresh);
    if (!shouldRefresh) {
      await extrasFuture;
      return;
    }

    try {
      print('Loading home page data...');
      final categories = await _firebaseService.getHomePageData(forceRefresh: true);
      if (mounted && generation == _loadGeneration) {
        print('Loaded ${categories.length} categories');
        _preloadImages(categories, const <Category>[]);
        setState(() {
          _categories = categories;
          _isLoading = false;
          _error = null;
        });
        if (!hasCache) unawaited(_resolveContinueEpisode());
      }
    } catch (e) {
      print('Error loading data: $e');
      if (mounted && generation == _loadGeneration && _categories.isEmpty) {
        setState(() {
          _error = UserFacingError.message(e);
          _isLoading = false;
          _extrasLoading = false;
        });
      }
    }
    await extrasFuture;
  }

  /// Another Series và BSA không chặn danh sách chính. Lỗi mạng giữ bản đang hiện.
  Future<void> _loadHomeExtras(int generation, {required bool forceRefresh}) async {
    if (!mounted || generation != _loadGeneration) return;
    setState(() => _extrasLoading = true);
    try {
      final results = await Future.wait([
        _loadAnotherSeriesCategories(forceRefresh: forceRefresh),
        _loadBsaCategory(forceRefresh: forceRefresh),
      ]);
      if (!mounted || generation != _loadGeneration) return;

      final anotherSeries = results[0] as List<Category>;
      final bsaCategory = results[1] as Category?;
      print(
        'Home extras: Another Series ${anotherSeries.length}, BSA ${bsaCategory == null ? 0 : bsaCategory.episodes.length}',
      );
      _preloadImages(const <Category>[], anotherSeries, bsaCategory: bsaCategory);
      setState(() {
        _anotherSeriesCategories = anotherSeries;
        _bsaCategory = bsaCategory;
        _extrasLoading = false;
      });
    } catch (e) {
      print('Home extras load error: $e');
      if (!mounted || generation != _loadGeneration) return;
      setState(() => _extrasLoading = false);
    }
  }

  Future<Category?> _loadBsaCategory({required bool forceRefresh}) async {
    try {
      final episodes = await _episodeCacheService
          .getAnotherSeriesFixedCategoryEpisodes(
        'BSA',
        forceRefresh: forceRefresh,
      );
      if (episodes.isEmpty) return null;
      return Category(name: 'BSA', episodes: episodes);
    } catch (e) {
      print('BSA (home) load error: $e');
      return null;
    }
  }

  Future<List<Category>> _loadAnotherSeriesCategories({
    required bool forceRefresh,
  }) async {
    try {
      final subKeys = await FirebaseService.fetchAnotherSeriesSubKeys(
        forHomePage: true,
        forceRefresh: forceRefresh,
      );
      final loaded = await Future.wait(subKeys.map((sub) async {
        try {
          final episodes =
              await _episodeCacheService.getAnotherSeriesSubEpisodes(
            sub,
            forHomePage: true,
            forceRefresh: forceRefresh,
          );
          return Category(name: sub, episodes: episodes);
        } catch (e) {
          print('Another Series (home) sub $sub error: $e');
          return Category(name: sub, episodes: const []);
        }
      }));
      return [
        for (final category in loaded)
          if (category.episodes.isNotEmpty) category,
      ];
    } catch (e) {
      print('Another Series (home) load error: $e');
      return [];
    }
  }

  /// Preload images for better performance
  void _preloadImages(
    List<Category> categories,
    List<Category> anotherSeries, {
    Category? bsaCategory,
  }) {
    final imageUrls = <String>[];
    
    // Collect all image URLs from first few episodes of each category
    for (final category in [
      ...categories,
      ...anotherSeries,
      if (bsaCategory != null) bsaCategory,
    ]) {
      final episodes = category.episodes.take(1); // Preload 1 thumb/category — giảm Storage egress
      for (final episode in episodes) {
        if (episode.thumbImage.isNotEmpty) {
          imageUrls.add(episode.thumbImage);
        }
      }
    }
    
    // Preload images in background
    if (imageUrls.isNotEmpty) {
      ImageCacheService().preloadImages(imageUrls);
    }
  }

  void _navigateToEpisodeDetail(Episode episode) {
    // Tìm category chứa episode này
    Category? episodeCategory;
    for (final category in _categories) {
      if (category.name == episode.category) {
        episodeCategory = category;
        break;
      }
    }
    if (episodeCategory == null) {
      for (final category in _anotherSeriesCategories) {
        if (category.name == episode.category) {
          episodeCategory = category;
          break;
        }
      }
    }
    if (episodeCategory == null && _bsaCategory != null) {
      if (_bsaCategory!.name == episode.category) {
        episodeCategory = _bsaCategory;
      }
    }

    final resolvedCategory = episodeCategory;
    if (resolvedCategory != null) {
      EpisodeDetailOpenHelper.open(
        context: context,
        episode: episode,
        categoryEpisodes: resolvedCategory.episodes,
      );
    } else {
      // Fallback nếu không tìm thấy category
      EpisodeDetailOpenHelper.open(
        context: context,
        episode: episode,
        categoryEpisodes: [episode],
      );
    }
  }

  void _navigateToCategory(String categoryName) {
    if (CategoryNames.opensAnotherSeriesTab(categoryName)) {
      if (widget.onNavigateToCategory != null) {
        widget.onNavigateToCategory!('AS');
      } else {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => const CategoriesScreen(initialTab: 'AS'),
          ),
        );
      }
      return;
    }

    // Kiểm tra nếu là category EG (English Grammar) thì navigate đến Grammar screen
    if (categoryName == 'EG') {
      if (widget.onNavigateToGrammar != null) {
        widget.onNavigateToGrammar!('English Grammar');
      } else {
        // Fallback: sử dụng Navigator.push
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => const GrammarScreen(initialTab: 'English Grammar'),
          ),
        );
      }
      return;
    }
    
    // Sử dụng callback từ main.dart nếu có, ngược lại sử dụng Navigator.push
    if (widget.onNavigateToCategory != null) {
      widget.onNavigateToCategory!(categoryName);
    } else {
      // Fallback: sử dụng Navigator.push
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => CategoriesScreen(initialTab: categoryName),
        ),
      );
    }
  }

  Episode? _findEpisodeById(String episodeId) {
    for (final category in [
      ..._categories,
      ..._anotherSeriesCategories,
      if (_bsaCategory != null) _bsaCategory!,
    ]) {
      for (final episode in category.episodes) {
        if (episode.id == episodeId || episode.resolvedStorageId == episodeId) {
          return episode;
        }
      }
    }
    return null;
  }

  Future<void> _resolveContinueEpisode() async {
    await _learningProgress.initialize();
    await _vocabPracticeService.initialize();
    final progress = _learningProgress.getMostRecentContinue();
    if (progress == null) {
      if (mounted) {
        setState(() {
          _continueProgress = null;
          _continueEpisode = null;
        });
      }
      return;
    }

    var episode = _findEpisodeById(progress.episodeId);
    episode ??= await _learningProgress.resolveEpisodeForProgress(progress);

    if (mounted) {
      setState(() {
        _continueProgress = progress;
        _continueEpisode = episode;
      });
    }
  }

  void _onLearningProgressChanged() {
    if (mounted) {
      unawaited(_resolveContinueEpisode());
      unawaited(_refreshWordOfTheDay().then((_) {
        if (mounted) setState(() {});
      }));
    }
  }

  int _countDueVocab() {
    final items = _vocabularyService.savedVocabularies;
    return items.where((w) => _vocabPracticeService.isDue(w)).length;
  }

  /// Welcome CTA chỉ cho user mới chưa bắt đầu học.
  bool _shouldShowWelcomeHero() {
    final hasContinue =
        _continueProgress != null && _continueEpisode != null;
    if (hasContinue) return false;
    if (_learningProgress.hasEverLearned) return false;
    return true;
  }

  Widget _buildLearningDashboard() {
    final continueProgress = _continueProgress;
    final continueEpisode = _continueEpisode;
    final vocabItems = _vocabularyService.savedVocabularies;
    final wordOfDay = _wordOfTheDay;
    final latest = _getLatestEpisode();

    return HomeLearningDashboard(
      continueProgress: continueProgress,
      continueEpisode: continueEpisode,
      dueVocabCount: _countDueVocab(),
      dueGrammarCount: _savedGrammarService.dueReviewItems.length,
      wordOfTheDay: wordOfDay,
      latestEpisode: latest,
      onContinueTap: continueEpisode == null
          ? null
          : () => _openContinueLearning(continueEpisode, continueProgress!),
      onReviewVocabTap: vocabItems.isEmpty
          ? null
          : () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => VocabularyPracticeScreen(
                    allWords: vocabItems,
                  ),
                ),
              );
            },
      onReviewGrammarTap: _savedGrammarService.dueReviewItems.isEmpty
          ? null
          : () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => const MyLearningScreen(),
                ),
              );
            },
      onWordOfDayTap: wordOfDay == null
          ? null
          : () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => VocabularyPracticeScreen(
                    allWords: vocabItems,
                    initialWords: [wordOfDay],
                  ),
                ),
              );
            },
      onLatestEpisodeTap: latest == null ? null : () => _navigateToEpisodeDetail(latest),
    );
  }

  void _openContinueLearning(
    Episode episode,
    EpisodeLearningProgress progress,
  ) {
    if (progress.lastPositionMs > 0) {
      AudioPlayerService().setPendingSeekPosition(
        Duration(milliseconds: progress.lastPositionMs),
      );
    }
    _navigateToEpisodeDetail(episode);
  }

  // Xây dựng Pinned Header với màu sắc theo theme
  Widget _buildPinnedHeader() {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        boxShadow: [
          BoxShadow(
            color: colorScheme.shadow.withOpacity(0.1),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      padding: EdgeInsets.only(
        top: MediaQuery.of(context).padding.top + 16,
        left: 16,
        right: 16,
        bottom: 16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [          
              // App title
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _languageManager.getText('homeTitleMain'),
                      style: theme.textTheme.headlineSmall!.copyWith(
                        color: colorScheme.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _languageManager.getText('homeTitleSub'),
                      style: theme.textTheme.bodySmall!.copyWith(
                        color: colorScheme.onSurface.withOpacity(0.8),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: _openSearch,
                icon: Icon(
                  Icons.search,
                  color: colorScheme.onSurface,
                ),
                tooltip: _languageManager.getText('searchEpisodes'),
              ),
              const SizedBox(width: 8),
              const StreakWidget(),
              const SizedBox(width: 8),
              const HeartWidget(),
            ],
          ),
        ],
      ),
    );
  }

  void _openSearch() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const EpisodeSearchScreen(),
      ),
    );
  }

  Episode? _getLatestEpisode() {
    Episode? latest;
    for (final category in [
      ..._categories,
      ..._anotherSeriesCategories,
      if (_bsaCategory != null) _bsaCategory!,
    ]) {
      for (final episode in category.episodes) {
        if (latest == null || episode.publishedDate.isAfter(latest.publishedDate)) {
          latest = episode;
        }
      }
    }
    return latest;
  }

  void _openLatestEpisode() {
    final latest = _getLatestEpisode();
    if (latest == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_languageManager.getText('noData')),
          duration: const Duration(seconds: 2),
        ),
      );
      return;
    }
    _navigateToEpisodeDetail(latest);
  }

  Widget _buildHeroSection() {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final strongAccent = Color.lerp(colorScheme.primary, colorScheme.onSurface, 0.22)!;

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: colorScheme.shadow.withOpacity(0.08),
            blurRadius: 12,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _languageManager.getText('homeHeroTitle'),
                  style: theme.textTheme.titleMedium!.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _languageManager.getText('homeHeroSubtitle'),
                  style: theme.textTheme.bodyMedium!.copyWith(
                    color: colorScheme.onSurface.withOpacity(0.7),
                  ),
                ),
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: _openLatestEpisode,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: strongAccent,
                    foregroundColor: colorScheme.onPrimary,
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    elevation: 0,
                  ),
                  child: Text(_languageManager.getText('startPracticingListening')),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.asset(
              _heroImageAsset,
              width: 120,
              height: 120,
              fit: BoxFit.cover,
            ),
          ),
        ],
      ),
    );
  }

  String _pickHeroImageForSession(List<String> assets) {
    if (assets.isEmpty) {
      return 'assets/images/hero/cta_modern.png';
    }
    final index = Random().nextInt(assets.length);
    return assets[index];
  }

  /// Categories từ [getHomePageData] chưa render ở block ưu tiên / Another Series.
  /// BSA bỏ qua khi đã có [_bsaCategory] (tránh trùng key `BSA` trong List/HomePage.json).
  List<Category> _remainingHomeCategories() {
    return _categories.where((c) {
      if (c.name == '6M' || c.name == 'TEWS' || c.name == 'REE') return false;
      if (c.name == 'BSA' && _bsaCategory != null) return false;
      return true;
    }).toList();
  }

  Widget _buildAnotherSeriesSection() {
    if (_anotherSeriesCategories.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final strongAccent = Color.lerp(colorScheme.primary, colorScheme.onSurface, 0.22)!;

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            decoration: BoxDecoration(
              color: colorScheme.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: colorScheme.outlineVariant.withOpacity(0.35),
              ),
              boxShadow: [
                BoxShadow(
                  color: colorScheme.shadow.withOpacity(0.06),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 16),
                for (int i = 0; i < _anotherSeriesCategories.length; i++) ...[
                  OtherProgramsCategoryWidget(
                    categoryName: _anotherSeriesCategories[i].name,
                    episodes: _anotherSeriesCategories[i].episodes,
                    onEpisodeTap: _navigateToEpisodeDetail,
                    languageManager: _languageManager,
                    onViewAllTap: _navigateToCategory,
                  ),
                  if (i != _anotherSeriesCategories.length - 1)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Divider(
                        height: 18,
                        thickness: 1.2,
                        color: colorScheme.outlineVariant.withOpacity(0.55),
                      ),
                    ),
                ],
              ],
            ),
          ),
          Positioned(
            top: -10,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(
                  color: colorScheme.surface,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: colorScheme.outlineVariant.withOpacity(0.55),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: colorScheme.shadow.withOpacity(0.06),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Text(
                  _languageManager.getText('homeAnotherSeriesSection'),
                  style: theme.textTheme.labelMedium!.copyWith(
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.2,
                    color: strongAccent,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCategorySection() {
    final theme = Theme.of(context);
    final cardColor = theme.colorScheme.surface;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _languageManager.getText('chooseListeningCategory'),
            style: theme.textTheme.titleMedium!.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              const gap = ResponsiveLayout.homeCategoryCardGap;
              final columns = ResponsiveLayout.homeCategoryColumnCount(
                constraints.maxWidth,
              );
              final cellWidth = columns <= 1
                  ? constraints.maxWidth
                  : (constraints.maxWidth - gap * (columns - 1)) / columns;
              final spanLast = columns == 2;
              final cards = <({String letter, String title, String subtitle, String tab})>[
                (
                  letter: '6',
                  title: _languageManager.getText('categorySixMinutes'),
                  subtitle: _languageManager.getText('categoryConversation'),
                  tab: '6M',
                ),
                (
                  letter: 'T',
                  title: _languageManager.getText('categoryTheEnglish'),
                  subtitle: _languageManager.getText('categoryWeSpeak'),
                  tab: 'TEWS',
                ),
                (
                  letter: 'R',
                  title: _languageManager.getText('categoryRealEasy'),
                  subtitle: _languageManager.getText('categoryEnglish'),
                  tab: 'REE',
                ),
                (
                  letter: 'E',
                  title: _languageManager.getText('categoryEnglish'),
                  subtitle: _languageManager.getText('categoryGrammar'),
                  tab: 'EG',
                ),
                (
                  letter: 'A',
                  title: 'Another',
                  subtitle: 'Series',
                  tab: 'AS',
                ),
              ];
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (var i = 0; i < cards.length; i++)
                    _buildCategoryCard(
                      width: spanLast && i == cards.length - 1
                          ? constraints.maxWidth
                          : cellWidth,
                      letter: cards[i].letter,
                      title: cards[i].title,
                      subtitle: cards[i].subtitle,
                      color: cardColor,
                      badgeColor: theme.colorScheme.primary,
                      onTap: () => _navigateToCategory(cards[i].tab),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryCard({
    required double width,
    required String letter,
    required String title,
    required String subtitle,
    required Color color,
    required Color badgeColor,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    return SizedBox(
      width: width,
      child: Container(
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: theme.colorScheme.outlineVariant.withOpacity(0.35),
          ),
          boxShadow: [
            BoxShadow(
              color: theme.colorScheme.shadow.withOpacity(0.06),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: badgeColor,
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      letter,
                      style: theme.textTheme.labelLarge!.copyWith(
                        color: theme.colorScheme.onPrimary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: theme.textTheme.bodyMedium!.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: theme.textTheme.bodySmall!.copyWith(
                            color: theme.colorScheme.onSurface.withOpacity(0.6),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _languageManager,
      builder: (context, child) {
        if (_isLoading) {
          return Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                CircularProgressIndicator(),
                SizedBox(height: 16),
                Text(_languageManager.getText('loading')),
              ],
            ),
          );
        }

    if (_error != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.error_outline,
              size: 64,
              color: Theme.of(context).colorScheme.error.withOpacity(0.75),
            ),
            const SizedBox(height: 16),
            Text(
              _languageManager.getText('errorOccurred'),
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurface.withOpacity(0.68),
              ),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: _loadData,
              child: Text(_languageManager.getText('tryAgain')),
            ),
          ],
        ),
      );
    }

    if (!_extrasLoading &&
        _categories.isEmpty &&
        _anotherSeriesCategories.isEmpty &&
        _bsaCategory == null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.inbox_outlined,
              size: 64,
              color: Theme.of(context).colorScheme.onSurface.withOpacity(0.45),
            ),
            const SizedBox(height: 16),
            Text(
              _languageManager.getText('noData'),
              style: TextStyle(
                fontSize: 18,
                color: Theme.of(context).colorScheme.onSurface.withOpacity(0.72),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _loadData(forceRefresh: true),
      child: CustomScrollView(
        slivers: <Widget>[
          // PinnedHeaderSliver cho WelcomeHeader
          PinnedHeaderSliver(
            child: _buildPinnedHeader(),
          ),

          SliverToBoxAdapter(
            child: DailyGoalWidget(
              onTap: widget.onNavigateToMyHubDailyGoal,
            ),
          ),

          SliverToBoxAdapter(
            child: _buildLearningDashboard(),
          ),

          if (_shouldShowWelcomeHero())
            SliverToBoxAdapter(
              child: _buildHeroSection(),
            ),

          // Category cards
          SliverToBoxAdapter(
            child: _buildCategorySection(),
          ),

          // Priority sections: 6M -> TEWS -> REE
          SliverList(
            delegate: SliverChildListDelegate(
              [
                for (final name in const ['6M', 'TEWS', 'REE'])
                  ..._categories
                      .where((c) => c.name == name)
                      .map(
                        (category) => CategoryGroupBox(
                          category: category,
                          onEpisodeTap: _navigateToEpisodeDetail,
                          onViewAllTap: _navigateToCategory,
                        ),
                      ),
                if (_bsaCategory != null)
                  CategoryGroupBox(
                    category: _bsaCategory!,
                    onEpisodeTap: _navigateToEpisodeDetail,
                    onViewAllTap: _navigateToCategory,
                  ),
              ],
            ),
          ),

          SliverToBoxAdapter(
            child: _buildAnotherSeriesSection(),
          ),

          // Remaining categories (HomePage slim)
          SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                final remaining = _remainingHomeCategories();
                final category = remaining[index];
                return CategoryGroupBox(
                  category: category,
                  onEpisodeTap: _navigateToEpisodeDetail,
                  onViewAllTap: _navigateToCategory,
                );
              },
              childCount: _remainingHomeCategories().length,
            ),
          ),          
          
          SliverToBoxAdapter(
            child: SizedBox(
              height: FloatingBottomNavBar.scrollPadding(context).bottom,
            ),
          ),
        ],
      ),
    );
      },
    );
  }
}
