import 'dart:ui' show DisplayFeatureType, DisplayFeatureState;

import 'package:flutter/widgets.dart';

/// Material-inspired window size classes for adaptive layouts.
enum WindowSizeClass { compact, medium, expanded }

class ResponsiveLayout {
  /// Phone / narrow pane.
  static const double compactMax = 600;

  /// Tablet / large phone landscape threshold for episode split.
  /// 700dp: iPad Mini portrait (~768) được split; pane hẹp đã xử lý bằng
  /// flex 5:5 + EpisodeInfoSlide cột dọc / ẩn banner khi <320.
  static const double episodeSplitMin = 700;

  /// Expanded (large tablet / desktop).
  static const double expandedMin = 840;

  /// Thẻ chọn chuyên mục trên trang chủ: mỗi ô cần khoảng này cho vòng chữ và hai dòng tên.
  static const double homeCategoryCardMin = 200;
  static const double homeCategoryCardGap = 12;

  /// Danh sách bài: một cột căn giữa từ mốc này, trần [episodeListMaxWidth] đến khi đủ rộng để chia đôi.
  static const double episodeListCenteredMin = 600;
  static const double episodeListMaxWidth = 720;

  /// Hai cột khi mỗi cột còn chỗ cho ảnh 150dp của bài mới nhất.
  static const double episodeListTwoColumnMin = 840;

  /// Số cột thẻ trang chủ. Kẹp 2–4. Ô hẹp hơn [homeCategoryCardMin] thì không tăng cột.
  static int homeCategoryColumnCount(double availableWidth) {
    if (availableWidth <= 0) return 2;
    final raw = ((availableWidth + homeCategoryCardGap) /
            (homeCategoryCardMin + homeCategoryCardGap))
        .floor();
    if (raw < 2) return 2;
    if (raw > 4) return 4;
    return raw;
  }

  static bool episodeListUsesTwoColumns(double width) =>
      width >= episodeListTwoColumnMin;

  static bool episodeListShouldCenter(double width) =>
      width >= episodeListCenteredMin && !episodeListUsesTwoColumns(width);

  static WindowSizeClass sizeClassOf(double width) {
    if (width >= expandedMin) return WindowSizeClass.expanded;
    if (width >= compactMax) return WindowSizeClass.medium;
    return WindowSizeClass.compact;
  }

  /// Vertical fold/hinge (Z Fold open, Duo) that suggests a two-pane layout.
  static bool hasVerticalFold(BuildContext context) {
    final features = MediaQuery.displayFeaturesOf(context);
    for (final f in features) {
      final isFoldOrHinge =
          f.type == DisplayFeatureType.fold ||
          f.type == DisplayFeatureType.hinge;
      if (!isFoldOrHinge) continue;
      if (f.state == DisplayFeatureState.postureFlat ||
          f.state == DisplayFeatureState.postureHalfOpened ||
          f.state == DisplayFeatureState.unknown) {
        // Vertical seam: taller than wide.
        if (f.bounds.height > f.bounds.width) return true;
      }
    }
    return false;
  }

  /// Gap (dp) to leave for a vertical hinge/fold, if any.
  static double hingeGapWidth(BuildContext context) {
    final features = MediaQuery.displayFeaturesOf(context);
    for (final f in features) {
      final isFoldOrHinge =
          f.type == DisplayFeatureType.fold ||
          f.type == DisplayFeatureType.hinge;
      if (!isFoldOrHinge) continue;
      if (f.bounds.height > f.bounds.width) {
        return f.bounds.width.clamp(0.0, 48.0);
      }
    }
    return 0;
  }

  /// Episode Detail: two-pane when wide enough or vertical fold present.
  static bool useEpisodeSplitLayout(
    BuildContext context, {
    double? width,
  }) {
    final w = width ?? MediaQuery.sizeOf(context).width;
    return w >= episodeSplitMin || hasVerticalFold(context);
  }
}
