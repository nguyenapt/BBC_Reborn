import 'package:flutter/material.dart';
import '../models/episode.dart';
import '../services/episode_cache_service.dart';
import '../services/firebase_service.dart';
import '../services/list_cache_policy.dart';
import '../services/language_manager.dart';
import '../services/learning_progress_service.dart';
import '../services/episode_detail_open_helper.dart';
import '../widgets/episode_row.dart';
import '../widgets/banner_ad_widget.dart';
import '../widgets/floating_bottom_nav_bar.dart';
import '../widgets/other_programs_category_widget.dart';
import '../utils/category_names.dart';
import '../utils/user_facing_error.dart';

class CategoriesScreen extends StatefulWidget {
  final String? initialTab;
  
  const CategoriesScreen({super.key, this.initialTab});

  @override
  State<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends State<CategoriesScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final LanguageManager _languageManager = LanguageManager();
  final EpisodeCacheService _episodeCacheService = EpisodeCacheService();
  final LearningProgressService _learningProgress = LearningProgressService();
  
  late final VoidCallback _learningProgressListener;
  // Data cho từng tab
  Map<String, List<Episode>> _episodesData = {};
  final Map<String, Future<void>> _categoryLoads = {};
  Future<void>? _anotherSeriesLoad;
  Map<String, bool> _loadingStates = {
    '6M': false,
    'TEWS': false,
    'REE': false,
    'AS': false,
  };
  Map<String, String?> _errorStates = {
    '6M': null,
    'TEWS': null,
    'REE': null,
    'AS': null,
  };
  // Theo dõi các năm đã load cho mỗi category
  Map<String, List<int>> _loadedYears = {
    '6M': [],
    'TEWS': [],
    'REE': [],
  };
  // Trạng thái loading more cho mỗi category
  Map<String, bool> _loadingMoreStates = {
    '6M': false,
    'TEWS': false,
    'REE': false,
  };
  // Data cho tab Another Series riêng (map sub -> episodes)
  Map<String, List<Episode>> _anotherSeriesData = {};
  List<String> _anotherSeriesDisplayOrder = [];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    
    // Xác định tab ban đầu
    final categories = ['6M', 'TEWS', 'REE', 'AS'];
    String initialCategory = '6M'; // Default
    
    if (widget.initialTab != null) {
      final tabIndex = categories.indexOf(widget.initialTab!);
      if (tabIndex != -1) {
        _tabController.index = tabIndex;
        initialCategory = widget.initialTab!;
      }
    }
    
    // Load data cho tab được chọn
    if (initialCategory == 'AS') {
      _loadAnotherSeriesTabData();
    } else {
      _loadCategoryData(initialCategory);
    }
    
    // Listen to tab changes
    _tabController.addListener(_onTabChanged);
    _learningProgressListener = () {
      if (mounted) setState(() {});
    };
    _learningProgress.addListener(_learningProgressListener);
    _learningProgress.initialize();
  }

  @override
  void dispose() {
    _learningProgress.removeListener(_learningProgressListener);
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    super.dispose();
  }

  List<Episode> _mergeEpisodes(List<Episode> episodes) {
    final unique = <String, Episode>{};
    for (final episode in episodes) {
      final key = episode.id ??
          '${episode.episodeName}-${episode.publishedDate.toIso8601String()}';
      unique[key] = episode;
    }
    final all = unique.values.toList()
      ..sort((a, b) => b.publishedDate.compareTo(a.publishedDate));
    return all;
  }

  Future<void> _loadCategoryData(String category, {bool forceRefresh = false}) {
    final existing = _categoryLoads[category];
    if (existing != null) return existing;
    late final Future<void> run;
    run = _loadCategoryDataNow(category, forceRefresh: forceRefresh).whenComplete(() {
      if (identical(_categoryLoads[category], run)) {
        _categoryLoads.remove(category);
      }
    });
    _categoryLoads[category] = run;
    return run;
  }

  Future<void> _loadCategoryDataNow(String category, {bool forceRefresh = false}) async {
    final currentYear = DateTime.now().year;
    final previousYear = currentYear - 1;

    if (!forceRefresh &&
        _episodesData.containsKey(category) &&
        (_loadedYears[category]?.isNotEmpty ?? false)) {
      final stamps = await Future.wait([
        _episodeCacheService.categoryFetchedAt(category, currentYear),
        _episodeCacheService.categoryFetchedAt(category, previousYear),
      ]);
      if (!mounted) return;
      if (ListCachePolicy.isFreshOrUnchecked(stamps[0]) &&
          ListCachePolicy.isFreshOrUnchecked(stamps[1])) {
        return;
      }
    }

    final cachedPair = await Future.wait([
      _episodeCacheService.readCachedCategoryEpisodes(category, currentYear),
      _episodeCacheService.readCachedCategoryEpisodes(category, previousYear),
    ]);
    if (!mounted) return;
    final cachedEpisodes = _mergeEpisodes([...cachedPair[0], ...cachedPair[1]]);
    final haveMemory = _episodesData[category]?.isNotEmpty ?? false;

    if (cachedEpisodes.isNotEmpty) {
      setState(() {
        _episodesData[category] = cachedEpisodes;
        _loadedYears[category] = [currentYear, previousYear];
        _loadingStates[category] = false;
        _errorStates[category] = null;
      });
    } else if (!haveMemory) {
      setState(() {
        _loadingStates[category] = true;
        _errorStates[category] = null;
      });
    }

    final stamps = await Future.wait([
      _episodeCacheService.categoryFetchedAt(category, currentYear),
      _episodeCacheService.categoryFetchedAt(category, previousYear),
    ]);
    if (!mounted) return;
    final refreshCurrent = forceRefresh
        ? !ListCachePolicy.isWithinForceRefreshCooldown(stamps[0])
        : !ListCachePolicy.isFresh(stamps[0]);
    final refreshPrevious = forceRefresh
        ? !ListCachePolicy.isWithinForceRefreshCooldown(stamps[1])
        : !ListCachePolicy.isFresh(stamps[1]);
    if (!refreshCurrent && !refreshPrevious && (cachedEpisodes.isNotEmpty || haveMemory)) {
      return;
    }

    try {
      final yearResults = await Future.wait([
        _episodeCacheService.getCategoryEpisodes(
          category,
          currentYear,
          forceRefresh: refreshCurrent,
        ),
        _episodeCacheService.getCategoryEpisodes(
          category,
          previousYear,
          forceRefresh: refreshPrevious,
        ),
      ]);
      if (!mounted) return;
      setState(() {
        _episodesData[category] = _mergeEpisodes([
          ...yearResults[0],
          ...yearResults[1],
        ]);
        _loadedYears[category] = [currentYear, previousYear];
        _loadingStates[category] = false;
        _errorStates[category] = null;
      });
    } catch (e) {
      if (!mounted) return;
      if (_episodesData[category]?.isNotEmpty ?? false) {
        setState(() => _loadingStates[category] = false);
        return;
      }
      setState(() {
        _errorStates[category] = UserFacingError.message(e);
        _loadingStates[category] = false;
      });
    }
  }

  Future<void> _loadMoreYears(String category) async {
    if (_loadingMoreStates[category] == true) {
      return; // Đang load rồi
    }

    setState(() {
      _loadingMoreStates[category] = true;
    });

    try {
      final loadedYears = _loadedYears[category]!;
      if (loadedYears.isEmpty) {
        setState(() {
          _loadingMoreStates[category] = false;
        });
        return;
      }

      // Tìm năm nhỏ nhất đã load
      final minLoadedYear = loadedYears.reduce((a, b) => a < b ? a : b);
      final nextYear = minLoadedYear - 1;

      // Giới hạn load đến năm 2020
      if (nextYear < 2020) {
        setState(() {
          _loadingMoreStates[category] = false;
        });
        return;
      }

      // Lấy dữ liệu năm tiếp theo
      final nextYearEpisodes = await _episodeCacheService.getCategoryEpisodes(category, nextYear);
      
      // Gộp với episodes hiện có và sắp xếp lại
      final currentEpisodes = _episodesData[category] ?? [];
      final Map<String, Episode> uniqueEpisodes = {};
      for (final episode in [...currentEpisodes, ...nextYearEpisodes]) {
        final key = episode.id ?? '${episode.episodeName}-${episode.publishedDate.toIso8601String()}';
        uniqueEpisodes[key] = episode;
      }
      final allEpisodes = uniqueEpisodes.values.toList()
        ..sort((a, b) => b.publishedDate.compareTo(a.publishedDate));
      
      setState(() {
        _episodesData[category] = allEpisodes;
        _loadedYears[category] = [...loadedYears, nextYear];
        _loadingMoreStates[category] = false;
      });
    } catch (e) {
      setState(() {
        _loadingMoreStates[category] = false;
      });
      // Không hiển thị error khi load more, chỉ im lặng fail
      print('Error loading more years for $category: $e');
    }
  }

  bool _canLoadMore(String category) {
    final loadedYears = _loadedYears[category] ?? [];
    if (loadedYears.isEmpty) return false;
    
    final minLoadedYear = loadedYears.reduce((a, b) => a < b ? a : b);
    return minLoadedYear > 2020; // Có thể load thêm nếu năm nhỏ nhất > 2020
  }

  void _onTabChanged() {
    if (!_tabController.indexIsChanging) {
      final currentIndex = _tabController.index;
      final categories = ['6M', 'TEWS', 'REE', 'AS'];
      final currentCategory = categories[currentIndex];
      
      print('Tab changed to: $currentCategory (index: $currentIndex)');
      
      if (currentCategory == 'AS') {
        print('Loading Another Series tab data...');
        _loadAnotherSeriesTabData();
      } else {
        _loadCategoryData(currentCategory);
      }
    }
  }

  void _navigateToEpisodeDetail(Episode episode) {
    // Tìm danh sách episodes của category hiện tại
    final currentIndex = _tabController.index;
    final categories = ['6M', 'TEWS', 'REE', 'AS'];
    final currentCategory = categories[currentIndex];
    
    List<Episode> categoryEpisodes = [];
    if (currentCategory == 'AS') {
      // Lấy tất cả episodes từ các sub trong Another Series tab
      _anotherSeriesData.values.forEach((episodes) {
        categoryEpisodes.addAll(episodes);
      });
    } else {
      categoryEpisodes = _episodesData[currentCategory] ?? [];
    }

    EpisodeDetailOpenHelper.open(
      context: context,
      episode: episode,
      categoryEpisodes: categoryEpisodes,
    );
  }

  Future<void> _loadAnotherSeriesTabData({bool forceRefresh = false}) {
    final existing = _anotherSeriesLoad;
    if (existing != null) return existing;
    late final Future<void> run;
    run = _loadAnotherSeriesTabDataNow(forceRefresh: forceRefresh).whenComplete(() {
      if (identical(_anotherSeriesLoad, run)) _anotherSeriesLoad = null;
    });
    _anotherSeriesLoad = run;
    return run;
  }

  Future<void> _loadAnotherSeriesTabDataNow({bool forceRefresh = false}) async {
    if (!forceRefresh && _loadingStates['AS'] == true) {
      print('Another Series tab data is already loading...');
      return;
    }

    final fixedCodes = CategoryNames.anotherSeriesFixedProgramCodes;
    final hasAllFixedSlots =
        fixedCodes.every((c) => _anotherSeriesData.containsKey(c));
    final hasData =
        _anotherSeriesData.values.any((episodes) => episodes.isNotEmpty);
    if (!forceRefresh && hasData && hasAllFixedSlots) {
      final fetchedAt = await FirebaseService.anotherSeriesSubKeysFetchedAt(
        forHomePage: false,
      );
      if (!mounted) return;
      if (ListCachePolicy.isFreshOrUnchecked(fetchedAt)) {
        print('Another Series tab data already loaded');
        return;
      }
    }

    print('Loading Another Series tab data from List/AS.json...');

    final cachedKeys = await FirebaseService.readCachedAnotherSeriesSubKeys(
      forHomePage: false,
    );
    final cachedFixed = await Future.wait(fixedCodes.map(
      (category) => _episodeCacheService
          .readCachedAnotherSeriesFixedCategoryEpisodes(category),
    ));
    final cachedSubs = await Future.wait(cachedKeys.map(
      (sub) => _episodeCacheService.readCachedAnotherSeriesSubEpisodes(
        sub,
        forHomePage: false,
      ),
    ));
    if (!mounted) return;

    final cachedData = <String, List<Episode>>{};
    final cachedSubsWithData = <String>[];
    for (var i = 0; i < cachedKeys.length; i++) {
      if (cachedSubs[i].isNotEmpty) {
        cachedData[cachedKeys[i]] = cachedSubs[i];
        cachedSubsWithData.add(cachedKeys[i]);
      }
    }
    for (var i = 0; i < fixedCodes.length; i++) {
      cachedData[fixedCodes[i]] = cachedFixed[i];
    }
    final cachedFixedSet = fixedCodes.toSet();
    final haveCache = cachedData.values.any((episodes) => episodes.isNotEmpty);
    if (haveCache) {
      setState(() {
        _anotherSeriesData = cachedData;
        _anotherSeriesDisplayOrder = [
          ...cachedSubsWithData.where((s) => !cachedFixedSet.contains(s)),
          ...fixedCodes,
        ];
        _loadingStates['AS'] = false;
        _errorStates['AS'] = null;
      });
    } else if (!_anotherSeriesData.values.any((episodes) => episodes.isNotEmpty)) {
      setState(() {
        _loadingStates['AS'] = true;
        _errorStates['AS'] = null;
      });
    }

    if (forceRefresh && haveCache) {
      final fetchedAt = await FirebaseService.anotherSeriesSubKeysFetchedAt(
        forHomePage: false,
      );
      if (!mounted) return;
      if (ListCachePolicy.isWithinForceRefreshCooldown(fetchedAt)) return;
    }

    try {
      final fixedFuture = Future.wait(fixedCodes.map((category) async {
        try {
          print('Loading fixed section $category...');
          final episodes = await _episodeCacheService
              .getAnotherSeriesFixedCategoryEpisodes(
            category,
            forceRefresh: forceRefresh,
          );
          print('$category - Total: ${episodes.length} episodes');
          return MapEntry(category, episodes);
        } catch (e) {
          print('Error loading fixed section $category: $e');
          return MapEntry(category, <Episode>[]);
        }
      }));

      final asSubs = await FirebaseService.fetchAnotherSeriesSubKeys(
        forHomePage: false,
        forceRefresh: forceRefresh,
      );
      print('Another Series subs=$asSubs');

      final subResults = await Future.wait(asSubs.map((sub) async {
        try {
          print('Loading Another Series sub: $sub...');
          final episodes = await _episodeCacheService.getAnotherSeriesSubEpisodes(
            sub,
            forHomePage: false,
            forceRefresh: forceRefresh,
          );
          print('$sub - Total: ${episodes.length} episodes');
          return MapEntry(sub, episodes);
        } catch (e) {
          print('Error loading Another Series sub $sub: $e');
          return MapEntry(sub, <Episode>[]);
        }
      }));
      final fixedResults = await fixedFuture;
      if (!mounted) return;

      final allData = <String, List<Episode>>{};
      final subsWithData = <String>[];
      for (final entry in subResults) {
        if (entry.value.isNotEmpty) {
          allData[entry.key] = entry.value;
          subsWithData.add(entry.key);
        }
      }
      for (final entry in fixedResults) {
        allData[entry.key] = entry.value;
      }

      final fixedSet = fixedCodes.toSet();
      final subsOrdered =
          subsWithData.where((s) => !fixedSet.contains(s)).toList();
      final refreshedHasData =
          allData.values.any((episodes) => episodes.isNotEmpty);
      if (!refreshedHasData && haveCache) {
        setState(() => _loadingStates['AS'] = false);
        return;
      }

      setState(() {
        _anotherSeriesData = allData;
        _anotherSeriesDisplayOrder = [...subsOrdered, ...fixedCodes];
        _loadingStates['AS'] = false;
        _errorStates['AS'] = null;
      });
    } catch (e) {
      print('Error loading Another Series tab data: $e');
      if (!mounted) return;
      if (_anotherSeriesData.values.any((episodes) => episodes.isNotEmpty)) {
        setState(() => _loadingStates['AS'] = false);
        return;
      }
      setState(() {
        _errorStates['AS'] = UserFacingError.message(e);
        _loadingStates['AS'] = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _languageManager,
      builder: (context, child) {
        return Scaffold(
          backgroundColor: Theme.of(context).colorScheme.surface,
          body: Column(
            children: [
              // Custom Header
              _buildHeader(),

              const SizedBox(height: 16),
              
              // TabBar với shadow
              _buildTabBar(),
              // TabBarView content
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    _buildCategoryContent('6M'),
                    _buildCategoryContent('TEWS'),
                    _buildCategoryContent('REE'),
                    _buildAnotherSeriesContent(),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeader() {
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
      child: Row(
        children: [         
          // Title và subtitle
          Expanded(
            child: Text(
              _languageManager.getText('categories'),
              style: theme.textTheme.headlineSmall!.copyWith(
                color: colorScheme.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          // App icon đơn giản
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: colorScheme.surfaceVariant,
            ),
            child: Icon(
              Icons.list_outlined,
              color: colorScheme.onSurface,
              size: 20,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTabBar() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Theme.of(context).colorScheme.shadow.withOpacity(0.1),
            spreadRadius: 1,
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: TabBar(
        controller: _tabController,
        indicator: UnderlineTabIndicator(
          borderSide: BorderSide(
            color: Theme.of(context).colorScheme.primary,
            width: 3,
          ),
          insets: const EdgeInsets.symmetric(horizontal: 4),
        ),
        indicatorSize: TabBarIndicatorSize.tab,
        labelColor: Theme.of(context).colorScheme.primary,
        unselectedLabelColor: Theme.of(context).colorScheme.onSurface.withOpacity(0.6),
        labelStyle: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
        unselectedLabelStyle: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
        dividerColor: Theme.of(context).colorScheme.surface.withOpacity(0),
        labelPadding: const EdgeInsets.symmetric(horizontal: 1, vertical: 1),
        tabs: [
          _buildTabLabel(0, '6 Minutes', 'English'),
          _buildTabLabel(1, 'The English', 'We Speak'),
          _buildTabLabel(2, 'Real Easy', 'English'),
          _buildTabLabel(3, 'Another', 'Series'),
        ],
      ),
    );
  }

  Widget _buildTabLabel(int index, String firstLine, String secondLine) {
    return Tab(
      child: ListenableBuilder(
        listenable: _tabController,
        builder: (context, child) {
          final isSelected = _tabController.index == index;
          final color = isSelected
              ? Theme.of(context).colorScheme.primary
              : Theme.of(context).colorScheme.onSurface.withOpacity(0.6);
          
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  firstLine,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  secondLine,
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w400,
                    color: color,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildCategoryContent(String category) {
    if (_loadingStates[category] == true) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(
              _languageManager.getText('loading'),
              style: TextStyle(
                fontSize: 16,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
          ],
        ),
      );
    }

    if (_errorStates[category] != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.error_outline,
              size: 64,
              color: Theme.of(context).colorScheme.onSurface.withOpacity(0.4),
            ),
            const SizedBox(height: 16),
            Text(
              _languageManager.getText('errorOccurred'),
              style: TextStyle(
                fontSize: 18, 
                fontWeight: FontWeight.bold,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _errorStates[category]!,
              style: TextStyle(
                fontSize: 14, 
                color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6),
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () => _loadCategoryData(category),
              child: Text(_languageManager.getText('tryAgain')),
            ),
          ],
        ),
      );
    }

    final episodes = _episodesData[category] ?? [];
    
    if (episodes.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.library_music_outlined,
              size: 64,
              color: Theme.of(context).colorScheme.onSurface.withOpacity(0.4),
            ),
            const SizedBox(height: 16),
            Text(
              _languageManager.getText('noData'),
              style: TextStyle(
                fontSize: 18, 
                fontWeight: FontWeight.bold,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'No episodes available for $category',
              style: TextStyle(
                fontSize: 14, 
                color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _loadCategoryData(category, forceRefresh: true),
      child: ListView.builder(
        padding: FloatingBottomNavBar.scrollPadding(context),
        itemCount: episodes.length + 1 + (_canLoadMore(category) ? 1 : 0) + 1, // +1 for load more button, +1 for banner ad
        itemBuilder: (context, index) {
          // Load More button (trước banner ad)
          if (_canLoadMore(category) && index == episodes.length) {
            return Container(
              margin: const EdgeInsets.symmetric(vertical: 8),
              child: _loadingMoreStates[category] == true
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: CircularProgressIndicator(),
                      ),
                    )
                  : ElevatedButton(
                      onPressed: () => _loadMoreYears(category),
                      child: Text(_languageManager.getText('loadMore')),
                    ),
            );
          }
          
          // Banner ad ở cuối danh sách
          final bannerAdIndex = _canLoadMore(category) ? episodes.length + 1 : episodes.length;
          if (index == bannerAdIndex) {
            return const BannerAdWidget();
          }
          
          if (index >= 0 && index < episodes.length) {
            final episode = episodes[index];
            final isLatest = index == 0; // Episode đầu tiên là mới nhất
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              child: EpisodeRow(
                episode: episode,
                onTap: () => _navigateToEpisodeDetail(episode),
                languageManager: _languageManager,
                isLatest: isLatest,
                learningProgress: _learningProgress.getProgressForEpisode(episode),
              ),
            );
          }
          
          // Fallback - không nên xảy ra
          return const SizedBox.shrink();
        },
      ),
    );
  }

  Widget _buildAnotherSeriesContent() {
    if (_loadingStates['AS'] == true) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(
              _languageManager.getText('loading'),
              style: TextStyle(
                fontSize: 16,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
          ],
        ),
      );
    }

    if (_errorStates['AS'] != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.error_outline,
              size: 64,
              color: Theme.of(context).colorScheme.onSurface.withOpacity(0.4),
            ),
            const SizedBox(height: 16),
            Text(
              _languageManager.getText('errorOccurred'),
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _errorStates['AS']!,
              style: TextStyle(
                fontSize: 14,
                color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6),
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () => _loadAnotherSeriesTabData(),
              child: Text(_languageManager.getText('tryAgain')),
            ),
          ],
        ),
      );
    }

    if (_anotherSeriesData.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.library_music_outlined,
              size: 64,
              color: Theme.of(context).colorScheme.onSurface.withOpacity(0.4),
            ),
            const SizedBox(height: 16),
            Text(
              _languageManager.getText('noData'),
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
          ],
        ),
      );
    }

    // Tránh trạng thái "màn trắng": map có key nhưng tất cả list episode rỗng
    final hasAnyEpisodes =
        _anotherSeriesData.values.any((episodes) => episodes.isNotEmpty);
    if (!hasAnyEpisodes) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.library_music_outlined,
              size: 64,
              color: Theme.of(context).colorScheme.onSurface.withOpacity(0.4),
            ),
            const SizedBox(height: 16),
            Text(
              _languageManager.getText('noData'),
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
          ],
        ),
      );
    }

    final subs = _anotherSeriesDisplayOrder;

    return RefreshIndicator(
      onRefresh: () => _loadAnotherSeriesTabData(forceRefresh: true),
      child: ListView.builder(
        padding: FloatingBottomNavBar.scrollPadding(
          context,
          left: 0,
          top: 8,
          right: 0,
          bottom: 8,
        ),
        itemCount: subs.length + 1, // +1 for banner ad
        itemBuilder: (context, index) {
          // Banner ad ở cuối
          if (index == subs.length) {
            return const BannerAdWidget();
          }

          final sub = subs[index];
          final episodes = _anotherSeriesData[sub] ?? [];
          final fixedSlots =
              CategoryNames.anotherSeriesFixedProgramCodes.toSet();

          if (episodes.isEmpty && !fixedSlots.contains(sub)) {
            return const SizedBox.shrink();
          }

          return OtherProgramsCategoryWidget(
            categoryName: sub,
            episodes: episodes,
            onEpisodeTap: (episode) => _navigateToEpisodeDetail(episode),
            languageManager: _languageManager,
            showPlaceholderWhenEmpty: fixedSlots.contains(sub),
          );
        },
      ),
    );
  }

}
