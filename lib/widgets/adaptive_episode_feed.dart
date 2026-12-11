import 'package:flutter/material.dart';

import '../models/episode.dart';
import '../utils/responsive_layout.dart';

/// Danh sách bài: một cột đến 840dp (căn giữa, trần 720dp từ 600dp),
/// rồi hai cột với bài mới nhất trải hết hàng.
class AdaptiveEpisodeFeed extends StatelessWidget {
  final List<Episode> episodes;
  final Future<void> Function() onRefresh;
  final EdgeInsets padding;
  final double itemGap;
  final Widget Function(Episode episode, {required bool isLatest}) itemBuilder;
  final Widget? loadMore;
  final Widget? banner;

  const AdaptiveEpisodeFeed({
    super.key,
    required this.episodes,
    required this.onRefresh,
    required this.padding,
    required this.itemBuilder,
    this.banner,
    this.loadMore,
    this.itemGap = 4,
  });

  static const double _columnGap = 8;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final twoColumn = ResponsiveLayout.episodeListUsesTwoColumns(width);
        return RefreshIndicator(
          onRefresh: onRefresh,
          child: twoColumn
              ? _buildTwoColumn()
              : _buildSingle(
                  center: ResponsiveLayout.episodeListShouldCenter(width),
                ),
        );
      },
    );
  }

  Widget _tile(Episode episode, {required bool isLatest}) {
    return Padding(
      padding: EdgeInsets.only(bottom: itemGap),
      child: itemBuilder(episode, isLatest: isLatest),
    );
  }

  Widget _frame(Widget child, {required bool center}) {
    if (!center) return child;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: ResponsiveLayout.episodeListMaxWidth,
        ),
        child: child,
      ),
    );
  }

  Widget _buildSingle({required bool center}) {
    final more = loadMore != null;
    final hasBanner = banner != null;
    final count = episodes.length + (more ? 1 : 0) + (hasBanner ? 1 : 0);
    return ListView.builder(
      padding: padding,
      itemCount: count,
      itemBuilder: (context, index) {
        if (more && index == episodes.length) {
          return _frame(loadMore!, center: center);
        }
        final bannerIndex = more ? episodes.length + 1 : episodes.length;
        if (hasBanner && index == bannerIndex) {
          return _frame(banner!, center: center);
        }
        if (index < 0 || index >= episodes.length) {
          return const SizedBox.shrink();
        }
        return _frame(
          _tile(episodes[index], isLatest: index == 0),
          center: center,
        );
      },
    );
  }

  Widget _buildTwoColumn() {
    final rest = episodes.length <= 1 ? 0 : episodes.length - 1;
    final pairCount = (rest / 2).ceil();
    final head = episodes.isEmpty ? 0 : 1;
    final more = loadMore != null ? 1 : 0;
    final tail = banner != null ? 1 : 0;
    final count = head + pairCount + more + tail;
    return ListView.builder(
      padding: padding,
      itemCount: count,
      itemBuilder: (context, index) {
        var cursor = 0;
        if (head == 1) {
          if (index == cursor) {
            return _tile(episodes.first, isLatest: true);
          }
          cursor++;
        }
        if (index < cursor + pairCount) {
          final pair = index - cursor;
          final left = 1 + pair * 2;
          final right = left + 1;
          return Padding(
            padding: EdgeInsets.only(bottom: itemGap),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: itemBuilder(episodes[left], isLatest: false),
                ),
                const SizedBox(width: _columnGap),
                Expanded(
                  child: right < episodes.length
                      ? itemBuilder(episodes[right], isLatest: false)
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          );
        }
        cursor += pairCount;
        if (loadMore != null && index == cursor) return loadMore!;
        final ad = banner;
        if (ad != null) return ad;
        return const SizedBox.shrink();
      },
    );
  }
}
