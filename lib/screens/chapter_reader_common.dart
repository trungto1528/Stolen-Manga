import 'dart:async';
import 'dart:convert';
import 'dart:core';
import 'dart:io';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:novel_app/screens/story_detail_screen.dart';
import 'package:novel_app/services/last_read.dart';
import 'package:novel_app/services/reading_list.dart';

import '../config/api_config.dart';
import '../models/User.dart';
import '../offline/service/offline_entry_service.dart';
import '../offline/service/offline_mode_service.dart';
import '../services/app_preference.dart';
import '../services/chapter_cache_manager.dart';
import '../services/chapter_fetcher.dart';
import '../services/chapter_image_prefetcher.dart';
import '../services/comment_service.dart';
import '../services/story_fetcher.dart';
import '../widget/sequential_chapter_image.dart';

abstract class ChapterReaderScreenStateBase<T extends StatefulWidget>
    extends State<T> {
  final ScrollController scrollController = ScrollController();
  final ScrollController _horizontalScrollController = ScrollController();
  final PageController _pageController = PageController();
  bool _isJumpingToInitialPage = false;
  int _jumpToImageRequestId = 0;
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final GlobalKey _listViewKey = GlobalKey();
  final GlobalKey _readerViewportKey = GlobalKey();
  final FocusNode _keyboardFocusNode = FocusNode();
  final TransformationController transformController =
  TransformationController();

  // Windows continuous mode: toàn bộ chương được biến đổi như một canvas.
  final TransformationController _windowsCanvasController =
  TransformationController();
  final GlobalKey _windowsCanvasKey = GlobalKey();
  bool _mobileZoomed = false;
  final Set<int> _activePointers = <int>{};
  Size _mobileViewport = Size.zero;
  bool _showScrollToTopButton = false;
  Timer? _scrollListenerTimer;
  Map<String, dynamic>? chapter;
  List<dynamic> blocks = [];
  List<dynamic> chapters = [];
  List<dynamic> _allChapters = [];
  List<String> sources = [];
  late String currentSource;
  List<int> _imageIndexByBlockIndex = [];
  List<int> _imageBlockIndexes = [];
  List<GlobalKey> _imageKeys = [];
  List<double?> _imageDimensions = [];

  // Neo trang đang đọc trong viewport khi ảnh phía trước tải xong và đổi chiều cao.
  // Scroll offset sẽ được bù tương ứng để trang neo không bị đẩy xuống.
  int? _scrollAnchorImageIndex;
  int _scrollAnchorChapterId = 0;
  double _scrollAnchorViewportOffset = 0.0;
  bool _scrollAnchorAlignBottom = false;
  bool _scrollAnchorCorrectionScheduled = false;
  final Set<int> _finishedInitialImageIndexes = {};

  // Cache ảnh trong RAM cho toàn bộ chương đang xem để khi lùi lại trang
  // trong cùng một màn hình đọc không phải tải lại từ mạng/dĩa.
  final Map<String, ImageProvider> _memoryImageCache = {};

  // Tăng mỗi khi mở chương mới hoặc rời màn hình để hủy prefetch cũ.
  int _prefetchGeneration = 0;

  // Debounce lưu tiến độ trang: chờ người đọc dừng vuốt mới gửi lên server.
  Timer? _pageSaveDebounceTimer;
  bool _isCtrlZooming = false;
  late int currentChapterId;
  late double lastChapterNumber;
  late String lastStoryTitle;
  late String coverUrl;
  late int index;
  int? nextId;
  int? prevId;
  int totalPages = 0;
  int currentPage = 0;
  int initialImageCount = 0;
  bool allowRemainingImages = false;
  bool useOfflineImages = false;
  bool loading = true;

  // ===== BÌNH LUẬN =====
  List<Map<String, dynamic>> comments = [];
  bool commentLoading = false;
  final TextEditingController commentController = TextEditingController();
  int? replyingToCommentId;
  int commentCount = 0;
  double zoomScale = 1.0;
  double maxAllowedZoomScale = 2.5;
  double scrollSensitivity = 1.0;
  double lastAvailableWidth = 0.0;
  double lastBaseContentWidth = 0.0;
  static const double minZoomScale = 0.5;
  static const double maxZoomLimit = 3.5;
  static const double zoomStep = 0.1;
  int chapterId = 0;
  int storyId = 0;
  int? startPage;
  String source = '';
  bool usePageMode = false;
  bool tapNavigationEnabled = true;
  String currentChapterType = '';

  bool get isWnChapter => currentChapterType.trim().toLowerCase() == 'wn';

  bool get isWindows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  bool get isMobile =>
      !kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS);

  bool get isOffline => OfflineModeService.isOffline.value;

  // ============================================================
  // CÀI ĐẶT
  // ============================================================
  Future<void> loadReaderSettings() async {
    try {
      final prefs = await AppPreferences.getInstance();
      final sensitivity = prefs.getDouble('reader_scroll_sensitivity') ?? 1.0;
      final pageMode = prefs.getBool('reader_page_mode') ?? false;
      final tapNav = prefs.getBool('reader_tap_navigation_enabled') ?? true;
      if (!mounted) return;
      setState(() {
        scrollSensitivity = sensitivity.clamp(0.5, 10.0).toDouble();
        usePageMode = isWnChapter ? false : pageMode;
        tapNavigationEnabled = tapNav;
      });
    } catch (e) {
      debugPrint('Không thể tải thông tin cài đặt: $e');
    }
  }

  /// Chuyển chế độ đọc sang trạng thái được chỉ định.
  /// Giao diện được cập nhật ngay, không phải chờ lưu Preferences.
  Future<void> setReaderMode(bool nextMode) async {
    if (isWnChapter || nextMode == usePageMode) return;
    if (!usePageMode) {
      updateReadingProgress();
    }
    if (!mounted) return;
    setState(() {
      usePageMode = nextMode;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || totalPages == 0) return;
      final targetPage = (currentPage - 1).clamp(0, totalPages - 1);
      if (nextMode) {
        if (_pageController.hasClients) {
          _pageController.jumpToPage(targetPage);
        }
        _precachePageWindow(targetPage.toInt() + 1);
      } else {
        _jumpToImage(targetPage);
      }
    });
    try {
      final prefs = await AppPreferences.getInstance();
      await prefs.setBool('reader_page_mode', nextMode);
    } catch (e) {
      debugPrint('Không thể lưu chế độ đọc: $e');
    }
  }

  /// Giữ lại hàm toggle để tương thích với các vị trí gọi hiện tại.
  Future<void> toggleReaderMode() async {
    await setReaderMode(!usePageMode);
  }

  /// Lưu độ nhạy cuộn.
  Future<void> _saveScrollSensitivity(double value) async {
    final normalizedValue = value.clamp(0.5, 10.0).toDouble();
    try {
      final prefs = await AppPreferences.getInstance();
      await prefs.setDouble('reader_scroll_sensitivity', normalizedValue);
    } catch (e) {
      debugPrint('Không thể lưu độ nhạy cuộn: $e');
    }
  }

  Future<void> _saveTapNavigationEnabled(bool value) async {
    try {
      final prefs = await AppPreferences.getInstance();
      await prefs.setBool('reader_tap_navigation_enabled', value);
    } catch (e) {
      debugPrint('Không thể lưu cài đặt nhấn để chuyển trang: $e');
    }
  }

  Future<void> showReaderSettingsDialog() async {
    if (isWnChapter) return;
    var selectedPageMode = usePageMode;
    var selectedSensitivity = scrollSensitivity;
    var selectedTapNavigation = tapNavigationEnabled;
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Cài đặt đọc'),
              content: SizedBox(
                width: 360,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Chế độ hiển thị',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Switch.adaptive(
                          value: selectedPageMode,
                          onChanged: (value) {
                            setDialogState(() {
                              selectedPageMode = value;
                            });
                            // Chuyển chế độ đọc ngay khi gạt công tắc.
                            setReaderMode(value);
                          },
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            selectedPageMode
                                ? 'Đang ở chế độ từng trang'
                                : 'Đang ở chế độ cuộn',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const Divider(),
                    const SizedBox(height: 8),
                    const Text(
                      'Nhấn để chuyển trang (chế độ cuộn)',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Switch.adaptive(
                          value: selectedTapNavigation,
                          onChanged: (value) {
                            setDialogState(() {
                              selectedTapNavigation = value;
                            });
                            if (mounted) {
                              setState(() {
                                tapNavigationEnabled = value;
                              });
                            }
                            _saveTapNavigationEnabled(value);
                          },
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            selectedTapNavigation
                                ? 'Bật: Nhấn trái/phải để chuyển trang'
                                : 'Tắt: Nhấn trái/phải không chuyển trang',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                    if (isWindows) ...[
                      const SizedBox(height: 16),
                      const Divider(),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Độ nhạy cuộn',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                          Text('${selectedSensitivity.toStringAsFixed(1)}x'),
                        ],
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: Slider(
                              value: selectedSensitivity,
                              min: 0.5,
                              max: 10.0,
                              divisions: 95,
                              label:
                              '${selectedSensitivity.toStringAsFixed(1)}x',
                              onChanged: (value) {
                                setDialogState(() {
                                  selectedSensitivity = value;
                                });
                                // Áp dụng độ nhạy ngay khi kéo.
                                if (mounted) {
                                  setState(() {
                                    scrollSensitivity = value
                                        .clamp(0.5, 10.0)
                                        .toDouble();
                                  });
                                }
                              },
                              onChangeEnd: (value) {
                                // Lưu sau khi người dùng kết thúc kéo.
                                _saveScrollSensitivity(value);
                              },
                            ),
                          ),
                          const SizedBox(width: 4),
                          SizedBox(
                            width: 44,
                            child: TextButton(
                              onPressed: () {
                                setDialogState(() {
                                  selectedSensitivity = 1.0;
                                });
                                // Đặt lại độ nhạy và áp dụng ngay.
                                if (mounted) {
                                  setState(() {
                                    scrollSensitivity = 1.0;
                                  });
                                }
                                // Lưu giá trị mặc định ngay lập tức.
                                _saveScrollSensitivity(1.0);
                              },
                              style: TextButton.styleFrom(
                                padding: EdgeInsets.zero,
                                minimumSize: const Size(40, 36),
                              ),
                              child: const Text('1x'),
                            ),
                          ),
                        ],
                      ),
                      const Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Chậm', style: TextStyle(fontSize: 12)),
                          Text('Nhanh', style: TextStyle(fontSize: 12)),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Áp dụng cho con lăn chuột, phím mũi tên lên/xuống '
                            'và nút cuộn.',
                        style: Theme.of(context).textTheme.bodySmall,
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void setupScrollListener() {
    _scrollListenerTimer = Timer.periodic(const Duration(milliseconds: 100), (
        _,
        ) {
      if (!mounted) {
        _scrollListenerTimer?.cancel();
        return;
      }
      if (!scrollController.hasClients) return;
      final show = scrollController.offset > 300;
      if (show != _showScrollToTopButton) {
        setState(() => _showScrollToTopButton = show);
      }
    });
  }

  void scrollToTop() {
    if (usePageMode) {
      if (_pageController.hasClients) {
        _pageController.animateToPage(
          0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    } else if (isWindows && !usePageMode) {
      _windowsCanvasController.value = Matrix4.identity();
      _scheduleReadingProgressUpdate();
    } else {
      scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _showPageJumpDialog() async {
    if (totalPages <= 1 || !mounted) return;

    final page = await showDialog<int>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) {
        return _PageJumpDialog(
          initialPage: currentPage,
          totalPages: totalPages,
        );
      },
    );

    // Chỉ thực hiện nhảy trang sau khi dialog đã đóng hoàn toàn.
    // page == null nghĩa là người dùng đã hủy hoặc nhấn ra ngoài dialog.
    if (!mounted || page == null) return;
    _confirmPageJump(page);
  }

  void _confirmPageJump(int page) {
    if (!mounted || page < 1 || page > totalPages) return;

    if (usePageMode) {
      if (_pageController.hasClients) {
        _pageController.animateToPage(
          page - 1,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    } else {
      _jumpToImage(page - 1, animate: true);
    }

    setState(() => currentPage = page);
    _savePageProgressDebounced(page);
  }

  // ============================================================
  // KHỞI TẠO TRUYỆN
  // ============================================================
  Future<void> initData() async {
    if (mounted) {
      setState(() {
        loading = true;
      });
    }
    try {
      final storyData = await StoryFetcher().fetchStory(storyId);
      final allChapters = storyData['chapters'] is List
          ? List<dynamic>.from(storyData['chapters'])
          : <dynamic>[];
      final sourceSet = <String>{};
      for (final item in allChapters) {
        if (item is! Map) continue;
        final itemSource = item['createdBy']?.toString().trim() ?? '';
        if (itemSource.isNotEmpty) {
          sourceSet.add(itemSource);
        }
      }
      final sourceList = sourceSet.toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      var initialSource = source;
      var initialChapters = getChaptersBySourceFrom(allChapters, initialSource);
      if (initialChapters.isEmpty && allChapters.isNotEmpty) {
        dynamic initialChapter;
        for (final item in allChapters) {
          if (chapterIdOf(item) == chapterId) {
            initialChapter = item;
            break;
          }
        }
        if (initialChapter is Map) {
          initialSource = initialChapter['createdBy']?.toString().trim() ?? '';
        }
        if (initialSource.isEmpty && sourceList.isNotEmpty) {
          initialSource = sourceList.first;
        }
        initialChapters = getChaptersBySourceFrom(allChapters, initialSource);
      }
      if (!mounted) return;
      setState(() {
        _allChapters = allChapters;
        sources = sourceList;
        currentSource = initialSource;
        chapters = initialChapters;
        lastStoryTitle = storyData['title']?.toString() ?? '';
        coverUrl = storyData['coverUrl']?.toString() ?? '';
      });
      var targetChapterId = chapterId;
      // Kiểm tra trong toàn bộ chapter (allChapters) trước, không giới hạn source,
      // tránh trường hợp chapter muốn đọc bị loại ra do lọc theo source dẫn đến
      // nhầm sang chapter khác và load sai trang.
      final chapterExistsInAll = allChapters.any(
            (item) => chapterIdOf(item) == targetChapterId,
      );
      if (!chapterExistsInAll && allChapters.isNotEmpty) {
        targetChapterId = chapterIdOf(chapters.first) ?? chapterId;
      }
      await fetchChapter(targetChapterId);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        loading = false;
      });
      debugPrint('Lỗi tải thông tin truyện: $e');
      showError('Không thể tải thông tin truyện: $e');
    }
  }

  int? chapterIdOf(dynamic item) {
    if (item is! Map) return null;
    final value = item['id'];
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '');
  }

  double _getChapterNumber(dynamic item) {
    if (item is! Map) return 0;
    return parseChapterNumber(item['chapterNumber']);
  }

  String _resolveChapterType(int id, Map<String, dynamic> chapterData) {
    for (final item in _allChapters) {
      if (chapterIdOf(item) == id && item is Map) {
        final type = item['chapterType']?.toString().trim() ?? '';
        if (type.isNotEmpty) return type.toLowerCase();
      }
    }
    // Một số backend có thể trả chapterType trực tiếp trong nội dung chapter.
    return chapterData['chapterType']?.toString().trim().toLowerCase() ?? '';
  }

  double parseChapterNumber(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? 0;
  }

  List<dynamic> getChaptersBySourceFrom(
      List<dynamic> sourceChapters,
      String source,
      ) {
    final filtered = sourceChapters.where((item) {
      if (item is! Map) return false;
      return (item['createdBy']?.toString().trim() ?? '') == source;
    }).toList();
    filtered.sort((a, b) {
      final numberA = parseChapterNumber(a['chapterNumber']);
      final numberB = parseChapterNumber(b['chapterNumber']);
      final comparison = numberA.compareTo(numberB);
      if (comparison != 0) return comparison;
      return (chapterIdOf(a) ?? 0).compareTo(chapterIdOf(b) ?? 0);
    });
    return filtered;
  }

  List<dynamic> getChaptersBySource(String source) =>
      getChaptersBySourceFrom(_allChapters, source);

  // ============================================================
  // ĐỔI SOURCE
  // ============================================================
  Future<void> changeSource(String newSource) async {
    if (newSource == currentSource || loading) return;
    final filtered = getChaptersBySource(newSource);
    if (filtered.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Source "$newSource" không có chapter.')),
      );
      return;
    }
    setState(() {
      currentSource = newSource;
      chapters = filtered;
    });
    updateNextPrev();
  }

  // ============================================================
  // TẢI CHƯƠNG
  // ============================================================
  Future<void> fetchChapter(int id, {bool openAtLastPage = false}) async {
    if (!mounted) return;
    final prefetchGeneration = ++_prefetchGeneration;
    _jumpToImageRequestId++;
    _clearScrollAnchor();
    setState(() {
      loading = true;
    });
    try {
      final data = await ChapterFetcher().fetchChapter(id, storyId: storyId);
      if (!mounted) return;
      final resolvedChapterType = _resolveChapterType(id, data);
      final isWn = resolvedChapterType == 'wn';
      final readerPrefs = await AppPreferences.getInstance();
      final savedPageMode = readerPrefs.getBool('reader_page_mode') ?? false;
      // Đọc trang đã lưu cho chương này để tiếp tục đọc từ trang dở.
      final savedPage = await _loadSavedPage(id);
      final newBlocks = List<dynamic>.from(data['blocks'] ?? []);
      final imageIndexByBlockIndex = <int>[];
      final imageBlockIndexes = <int>[];
      final imageUrls = <String>[];
      final imageDimensions = <double?>[];
      var imageCount = 0;
      for (int i = 0; i < newBlocks.length; i++) {
        final block = newBlocks[i];
        if (block is Map && block['type'] == 'image') {
          imageIndexByBlockIndex.add(imageCount);
          imageBlockIndexes.add(i);
          imageCount++;
          final imageName = block['data']?.toString() ?? '';
          if (imageName.isNotEmpty) {
            imageUrls.add('${ApiConfig.chapterImage}/$imageName');
          }
          final w = block['w'] is num ? block['w'].toDouble() : null;
          final h = block['h'] is num ? block['h'].toDouble() : null;
          if (w != null && h != null && w > 0) {
            imageDimensions.add(h / w);
          } else {
            imageDimensions.add(null);
          }
        } else {
          imageIndexByBlockIndex.add(-1);
        }
      }
      bool offlineImages = false;
      final storyAvailable = await OfflineEntryService.instance
          .isStoryAvailable(storyId);
      if (storyAvailable) {
        offlineImages = await OfflineEntryService.instance.isChapterAvailable(
          storyId,
          id,
        );
      }
      final imageKeys = List<GlobalKey>.generate(
        imageCount,
            (_) => GlobalKey(),
      );
      currentChapterId = id;
      setState(() {
        chapter = data;
        currentChapterType = resolvedChapterType;
        // WN luôn dùng cuộn liên tục; khi quay lại truyện tranh, khôi phục
        // chế độ từng trang đã lưu trong Preferences.
        usePageMode = isWn ? false : savedPageMode;
        blocks = newBlocks;
        _imageIndexByBlockIndex = imageIndexByBlockIndex;
        _imageBlockIndexes = imageBlockIndexes;
        _imageKeys = imageKeys;
        _imageDimensions = imageDimensions;
        _clearScrollAnchor();
        totalPages = imageCount;
        final defaultPage = openAtLastPage ? imageCount : 1;
        int? initialPage;
        if (!openAtLastPage) {
          // Trang được truyền trực tiếp từ luồng "đọc tiếp" là nguồn ưu tiên.
          // Chỉ dùng trang local đã lưu khi không có startPage được truyền vào.
          initialPage = startPage ?? savedPage;
          // startPage chỉ dùng một lần, tránh áp nhầm sang chương khác.
          startPage = null;
        }
        currentPage = !isWn && imageCount > 0
            ? ((initialPage != null &&
            initialPage >= 1 &&
            initialPage <= imageCount)
            ? initialPage
            : defaultPage)
            : 0;
        // Tất cả ảnh của chương được phép tải ngay, không chờ cuộn tới.
        initialImageCount = 0;
        _finishedInitialImageIndexes.clear();
        allowRemainingImages = true;
        // Xóa cache ảnh RAM của chương cũ để không trùng lẫn khi mở chương mới.
        _memoryImageCache.clear();
        useOfflineImages = offlineImages;
        zoomScale = 1.0;
        _isCtrlZooming = false;
        transformController.value = Matrix4.identity();
        _windowsCanvasController.value = Matrix4.identity();
        _mobileZoomed = false;
        _activePointers.clear();
        lastChapterNumber = parseChapterNumber(data['chapterNumber']);
        loading = false;
      });
      updateNextPrev();
      _loadCommentCount();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || currentChapterId != id) return;
        // Tải trước toàn bộ ảnh của chương vào đúng cache đĩa mà
        // các widget đọc ảnh đang dùng. Nhờ vậy khi chuyển trang
        // không phải chờ tải mạng lại.
        if (!offlineImages && imageUrls.isNotEmpty) {
          final orderedUrls = openAtLastPage
              ? imageUrls.reversed.toList(growable: false)
              : imageUrls;
          ChapterImagePrefetcher.prefetchChapterImages(
            orderedUrls,
            concurrency: 3,
            isCancelled: () =>
            !mounted ||
                currentChapterId != id ||
                _prefetchGeneration != prefetchGeneration,
          );
        }
        if (!isWnChapter &&
            totalPages > 0 &&
            usePageMode &&
            _pageController.hasClients) {
          final targetPage = (currentPage - 1).clamp(0, totalPages - 1).toInt();
          _isJumpingToInitialPage = true;
          _pageController.jumpToPage(targetPage);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || currentChapterId != id) return;
            _isJumpingToInitialPage = false;
            updateReadingProgress();
          });
        } else if (scrollController.hasClients) {
          // ListView được tái sử dụng khi đổi chương nên offset cũ có thể còn
          // nằm giữa chương trước. Luôn đưa về đầu chương mới trước khi dò
          // item lazy, sau đó mới nhảy tới trang đích.
          _isJumpingToInitialPage = true;
          final targetPage = openAtLastPage ? totalPages : currentPage;
          scrollController.jumpTo(0);

          if (!isWnChapter && targetPage >= 1 && targetPage <= totalPages) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted || currentChapterId != id) return;
              _jumpToImage(
                targetPage - 1,
                animate: false,
                alignBottom: openAtLastPage,
                onCompleted: () {
                  if (!mounted || currentChapterId != id) return;
                  _isJumpingToInitialPage = false;
                  if (openAtLastPage && !usePageMode) {
                    if (currentPage != totalPages) {
                      setState(() => currentPage = totalPages);
                    }
                    _savePageProgressDebounced(totalPages);
                  } else {
                    updateReadingProgress();
                  }
                },
              );
            });
          } else {
            _isJumpingToInitialPage = false;
            updateReadingProgress();
          }
        } else {
          _isJumpingToInitialPage = false;
        }
        if (_horizontalScrollController.hasClients) {
          _horizontalScrollController.jumpTo(0);
        }
        _keyboardFocusNode.requestFocus();
        // Giải mã sẵn vài trang quanh trang đang mở vào bộ nhớ.
        _precachePageWindow(
          totalPages > 0
              ? (openAtLastPage ? totalPages : currentPage)
              : currentPage,
        );
      });
      await saveReadingHistory(id);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        loading = false;
      });
      debugPrint('Lỗi tải chương: $e');
      showError('Không thể tải chương: $e');
    }
  }

  Future<void> saveReadingHistory(int chapterId) async {
    try {
      final prefs = await AppPreferences.getInstance();
      final userString = prefs.getString('user');
      if (userString != null) {
        final user = User.fromJson(jsonDecode(userString));
        await LastRead().updateLastRead(
          user.id,
          storyId,
          chapterId,
          currentSource,
          page: currentPage,
        );
        await ReadingList().save(user.id, storyId, chapterId);
      } else {
        await saveLastRead(chapterId);
      }
    } catch (e) {
      debugPrint('Không thể lưu lịch sử đọc: $e');
    }
  }

  Future<void> _loadCommentCount() async {
    try {
      final uri = Uri.parse(
        '${ApiConfig.api}/comments/chapter/$currentChapterId/count',
      );
      final res = await http.get(uri);
      if (res.statusCode == 200) {
        final count = int.tryParse(res.body) ?? 0;
        if (!mounted) return;
        setState(() => commentCount = count);
      }
    } catch (e) {
      debugPrint('Không thể tải số lượng bình luận: $e');
    }
  }

  void showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  // ============================================================
  // BÌNH LUẬN (COMMENT)
  // ============================================================

  /// Định dạng ngày giờ bình luận ngắn gọn: dd/MM/yyyy HH:mm.
  String _formatCommentDate(String created) {
    if (created.isEmpty) return '';
    try {
      String datePart, timePart;
      final tIndex = created.indexOf('T');
      if (tIndex >= 0) {
        datePart = created.substring(0, tIndex);
        final rest = created.substring(tIndex + 1);
        final dotIndex = rest.indexOf('.');
        final plusIndex = rest.indexOf('+');
        final endIndex = dotIndex >= 0
            ? dotIndex
            : (plusIndex >= 0 ? plusIndex : rest.length);
        timePart = rest.substring(0, endIndex);
      } else {
        final spaceIndex = created.indexOf(' ');
        if (spaceIndex >= 0) {
          datePart = created.substring(0, spaceIndex);
          timePart = created.substring(spaceIndex + 1);
        } else {
          datePart = created;
          timePart = '';
        }
      }
      final dParts = datePart.split('-');
      if (dParts.length == 3) {
        final day = dParts[2];
        final month = dParts[1];
        final year = dParts[0];
        final tParts = timePart.split(':');
        if (tParts.length >= 2) {
          return '$day/$month/$year ${tParts[0]}:${tParts[1]}';
        }
        return '$day/$month/$year';
      }
      return created;
    } catch (e) {
      return created;
    }
  }

  /// Lấy hint text hiển thị tên comment cha khi đang trả lời.
  String _getParentHint(
      int? replyingToId,
      List<Map<String, dynamic>> comments,
      ) {
    if (replyingToId == null) return 'Viết bình luận...';
    for (final c in comments) {
      final id = (c['id'] as num).toInt();
      if (id == replyingToId) {
        final name = c['username'] ?? c['displayName'] ?? 'Người dùng';
        return 'Trả lời $name...';
      }
    }
    return 'Viết trả lời...';
  }

  Widget _buildCommentList(
      List<Map<String, dynamic>> comments,
      BuildContext context,
      void Function(void Function()) setDialog,
      int? Function() currentLoggedInUserId,
      Future<void> Function(int, String) editComment,
      Future<void> Function(int) deleteComment,
      void Function(int) onSetReplyingToId,
      Set<int> expandedParentIds,
      void Function(int) onToggleParent,
      ) {
    // Bản tra cứu comment theo id và username của comment theo id.
    final Map<int, Map<String, dynamic>> byId = {};
    final Map<int, String> parentUsernameById = {};
    for (final comment in comments) {
      final id = (comment['id'] as num).toInt();
      byId[id] = comment;
      final name =
          comment['username'] ?? comment['displayName'] ?? 'Người dùng';
      parentUsernameById[id] = name;
    }

    // Tìm comment cha nhất trên (root) của một comment bằng cách đi ngược
    // chuỗi parentId. Trả lời của trả lời sẽ được gộp về cùng cấp dưới root.
    int findRootId(Map<String, dynamic> c) {
      var current = c;
      while (true) {
        final pid = current['parentId'];
        if (pid == null) {
          return (current['id'] as num).toInt();
        }
        final parentIdInt = (pid as num).toInt();
        final parent = byId[parentIdInt];
        if (parent == null) {
          return parentIdInt;
        }
        current = parent;
      }
    }

    // Phân loại bình luận cha (parentId == null) và trả lời. Tất cả các trả
    // lời (bao gồm trả lời của trả lời) đều được gom dưới comment cha nhất trên.
    final List<Map<String, dynamic>> roots = [];
    final Map<int, List<Map<String, dynamic>>> repliesByRoot = {};
    for (final comment in comments) {
      final parentId = comment['parentId'] != null
          ? (comment['parentId'] as num).toInt()
          : null;
      if (parentId == null) {
        roots.add(comment);
      } else {
        final rootId = findRootId(comment);
        repliesByRoot.putIfAbsent(rootId, () => []).add(comment);
      }
    }

    // Sắp xếp bình luận cha theo thời gian (cũ nhất trên cùng, mới nhất dưới cùng).
    roots.sort((a, b) {
      final da = (a['createdAt'] ?? '').toString();
      final db = (b['createdAt'] ?? '').toString();
      return da.compareTo(db);
    });

    // Sắp xếp các trả lời của cùng một cha theo thời gian (cũ nhất trên cùng, mới nhất dưới cùng).
    repliesByRoot.forEach((_, list) {
      list.sort((a, b) {
        final da = (a['createdAt'] ?? '').toString();
        final db = (b['createdAt'] ?? '').toString();
        return da.compareTo(db);
      });
    });

    String buildReplyLabel(int parentId) {
      final parent = byId[parentId];
      if (parent == null) {
        return 'Trả lời Người dùng';
      }
      final name = parent['username'] ?? parent['displayName'] ?? 'Người dùng';
      final content = (parent['content'] as String?) ?? '';
      final shortContent = content.length > 50
          ? '${content.substring(0, 50)}...'
          : content;
      return 'Trả lời $name: "$shortContent"';
    }

    Widget buildCommentRow(Map<String, dynamic> c, {int indentLevel = 0}) {
      final cid = (c['id'] as num).toInt();
      final parentId = c['parentId'] != null
          ? (c['parentId'] as num).toInt()
          : null;
      final ownerId = (c['userId'] as num?)?.toInt();
      final isOwner = ownerId != null && ownerId == currentLoggedInUserId();
      final username = c['username'] ?? c['displayName'] ?? 'Người dùng';
      final content = c['content'] ?? '';
      final created = c['createdAt'] ?? '';
      final formattedDate = _formatCommentDate(created);

      final replyLabel = parentId != null ? buildReplyLabel(parentId) : null;

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(left: indentLevel * 16.0),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: CircleAvatar(
                radius: 20,
                backgroundImage:
                c['avatarUrl'] != null &&
                    c['avatarUrl'].toString().isNotEmpty
                    ? NetworkImage('${ApiConfig.avatarImage}/${c['avatarUrl']}')
                    : null,
                child:
                c['avatarUrl'] == null || c['avatarUrl'].toString().isEmpty
                    ? const Icon(Icons.person, size: 20)
                    : null,
              ),
              title: Text(
                username,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (replyLabel != null) ...[
                    Text(
                      replyLabel,
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.grey.shade500,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                    const SizedBox(height: 4),
                  ],
                  Text(content),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        formattedDate,
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.grey.shade600,
                        ),
                      ),
                      if (!isOwner) ...[
                        const SizedBox(width: 8),
                        InkWell(
                          onTap: () {
                            onSetReplyingToId(cid);
                          },
                          child: Text(
                            'Trả lời',
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.blue.shade700,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (parentId == null &&
                      (repliesByRoot[cid]?.isNotEmpty ?? false)) ...[
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.blue.shade100,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '${repliesByRoot[cid]!.length}',
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.blue.shade800,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          icon: Icon(
                            expandedParentIds.contains(cid)
                                ? Icons.expand_less
                                : Icons.expand_more,
                            size: 20,
                            color: Colors.blue,
                          ),
                          onPressed: () => onToggleParent(cid),
                        ),
                      ],
                    ),
                  ],
                  if (isOwner) ...[
                    IconButton(
                      icon: const Icon(
                        Icons.edit,
                        size: 20,
                        color: Colors.blue,
                      ),
                      onPressed: () => editComment(cid, content),
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.delete,
                        size: 20,
                        color: Colors.red,
                      ),
                      onPressed: () => deleteComment(cid),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      );
    }

    return ListView.builder(
      itemCount: roots.length,
      itemBuilder: (context, index) {
        final root = roots[index];
        final cid = (root['id'] as num).toInt();
        final isExpanded = expandedParentIds.contains(cid);
        final replies = repliesByRoot[cid] ?? const <Map<String, dynamic>>[];

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            buildCommentRow(root, indentLevel: 0),
            if (isExpanded && replies.isNotEmpty)
              ...replies.map((reply) => buildCommentRow(reply, indentLevel: 1)),
          ],
        );
      },
    );
  }

  Future<void> _showCommentDialog() async {
    List<Map<String, dynamic>> dialogComments = [];
    bool dialogLoading = false;
    bool loadStarted = false;
    bool posting = false;
    final TextEditingController dialogController = TextEditingController();
    int? dialogReplyingToId;
    final Set<int> expandedParentIds = {};
    final messenger = ScaffoldMessenger.of(context);
    showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          void setDialog(void Function() fn) {
            if (!dialogContext.mounted) return;
            setDialogState(fn);
          }

          void showDialogMessage(String message) {
            if (!mounted) return;
            messenger.showSnackBar(SnackBar(content: Text(message)));
          }

          void toggleParent(int parentId) {
            setDialog(() {
              if (expandedParentIds.contains(parentId)) {
                expandedParentIds.remove(parentId);
              } else {
                expandedParentIds.add(parentId);
              }
            });
          }

          Future<void> loadComments() async {
            if (dialogLoading || !dialogContext.mounted) return;
            setDialog(() => dialogLoading = true);
            try {
              final data = await CommentService().getComments(
                chapterId: currentChapterId,
                page: 0,
                limit: 50,
              );
              if (!dialogContext.mounted) return;
              setDialog(() {
                dialogComments = data;
                dialogLoading = false;
              });
            } catch (e) {
              if (!dialogContext.mounted) return;
              setDialog(() => dialogLoading = false);
              showDialogMessage('Không thể tải bình luận: $e');
            }
          }

          Future<void> postComment(String text, {int? parentId}) async {
            if (text.trim().isEmpty || posting || !dialogContext.mounted) {
              return;
            }
            if (!mounted) return;
            FocusManager.instance.primaryFocus?.unfocus();
            setDialog(() => posting = true);
            try {
              // Kiểm tra đăng nhập trước khi gửi bình luận.
              final prefs = await AppPreferences.getInstance();
              final userString = prefs.getString('user');
              if (!dialogContext.mounted) return;
              if (userString == null || userString.isEmpty) {
                // Đóng dialog trước khi hiển thị thông báo.
                Navigator.of(dialogContext).pop();
                showDialogMessage('Vui lòng đăng nhập để bình luận.');
                return;
              }
              await CommentService().createComment(
                chapterId: currentChapterId,
                content: text,
                parentId: parentId,
              );
              if (!dialogContext.mounted) return;
              dialogController.clear();
              setDialog(() {
                dialogReplyingToId = null;
                posting = false;
              });
              await loadComments();
              _loadCommentCount();
            } catch (e) {
              if (!dialogContext.mounted) return;
              setDialog(() => posting = false);
              showDialogMessage('$e');
            } finally {
              if (dialogContext.mounted) {
                setDialog(() => posting = false);
              }
            }
          }

          Future<void> editComment(int commentId, String oldContent) async {
            final controller = TextEditingController(text: oldContent);
            try {
              final confirmed = await showDialog<bool>(
                context: dialogContext,
                builder: (dc) => AlertDialog(
                  title: const Text('Chỉnh sửa bình luận'),
                  content: TextField(
                    controller: controller,
                    maxLines: 3,
                    autofocus: true,
                    decoration: const InputDecoration(
                      hintText: 'Nội dung bình luận',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dc, false),
                      child: const Text('Hủy'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(dc, true),
                      child: const Text('Lưu'),
                    ),
                  ],
                ),
              );
              if (confirmed != true || !dialogContext.mounted) return;
              await CommentService().updateComment(
                commentId: commentId,
                newContent: controller.text,
              );
              if (!dialogContext.mounted) return;
              await loadComments();
            } catch (e) {
              if (!dialogContext.mounted) return;
              showDialogMessage('$e');
            } finally {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                controller.dispose();
              });
            }
          }

          Future<void> deleteComment(int commentId) async {
            try {
              final confirmed = await showDialog<bool>(
                context: dialogContext,
                builder: (dc) => AlertDialog(
                  title: const Text('Xóa bình luận'),
                  content: const Text('Bạn có chắc muốn xóa bình luận này?'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dc, false),
                      child: const Text('Hủy'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(dc, true),
                      child: const Text('Xóa'),
                    ),
                  ],
                ),
              );
              if (confirmed != true || !dialogContext.mounted) return;
              await CommentService().deleteComment(commentId);
              if (!dialogContext.mounted) return;
              await loadComments();
              _loadCommentCount();
            } catch (e) {
              if (!dialogContext.mounted) return;
              showDialogMessage('$e');
            }
          }

          int? currentLoggedInUserId() {
            return null; // Sử dụng null để tránh kiểm tra quyền sở hữu phức tạp
          }

          if (!loadStarted) {
            loadStarted = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (dialogContext.mounted) {
                loadComments();
              }
            });
          }
          return FocusScope(
            child: AlertDialog(
              title: const Text('Bình luận'),
              content: SizedBox(
                width: 750,
                height: 650,
                child: Column(
                  children: [
                    Expanded(
                      child: dialogLoading && dialogComments.isEmpty
                          ? const Center(child: CircularProgressIndicator())
                          : dialogComments.isEmpty
                          ? const Center(child: Text('Chưa có bình luận nào'))
                          : _buildCommentList(
                        dialogComments,
                        context,
                        setDialog,
                        currentLoggedInUserId,
                        editComment,
                        deleteComment,
                            (id) => setDialog(() => dialogReplyingToId = id),
                        expandedParentIds,
                        toggleParent,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: RawKeyboardListener(
                            focusNode: FocusNode(),
                            onKey: (RawKeyEvent event) {
                              if (event is RawKeyDownEvent &&
                                  event.logicalKey ==
                                      LogicalKeyboardKey.enter) {
                                if (!event.isShiftPressed) {
                                  postComment(
                                    dialogController.text,
                                    parentId: dialogReplyingToId,
                                  );
                                } else {
                                  final text = dialogController.text;
                                  final sel = dialogController.selection;
                                  dialogController.text = text.replaceRange(
                                    sel.start,
                                    sel.end,
                                    '\n',
                                  );
                                  dialogController.selection =
                                      TextSelection.collapsed(
                                        offset: sel.start + 1,
                                      );
                                }
                              }
                            },
                            child: TextField(
                              controller: dialogController,
                              maxLines: null,
                              minLines: 1,
                              enabled: !posting,
                              decoration: InputDecoration(
                                hintText: dialogReplyingToId != null
                                    ? _getParentHint(
                                  dialogReplyingToId,
                                  dialogComments,
                                )
                                    : 'Viết bình luận...',
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(24),
                                ),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 10,
                                ),
                                suffixIcon: IconButton(
                                  icon: posting
                                      ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                      : const Icon(Icons.send, size: 20),
                                  onPressed: posting
                                      ? null
                                      : () => postComment(
                                    dialogController.text,
                                    parentId: dialogReplyingToId,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              actions: [
                if (dialogReplyingToId != null)
                  TextButton(
                    onPressed: () {
                      FocusManager.instance.primaryFocus?.unfocus();
                      setDialog(() {
                        dialogReplyingToId = null;
                      });
                    },
                    child: const Text('Hủy trả lời'),
                  ),
                TextButton(
                  onPressed: () {
                    FocusManager.instance.primaryFocus?.unfocus();
                    Navigator.of(dialogContext).pop();
                  },
                  child: const Text('Đóng'),
                ),
              ],
            ),
          );
        },
      ),
    ).whenComplete(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        FocusManager.instance.primaryFocus?.unfocus();
        dialogController.dispose();
      });
    });
  }

  // ============================================================
  // ON INITIAL IMAGE FINISHED
  // ============================================================
  void onInitialImageFinished(int chapterId, int imageIndex) {
    if (!mounted || chapterId != currentChapterId) return;
    if (imageIndex >= initialImageCount) return;
    if (!_finishedInitialImageIndexes.add(imageIndex)) {
      return;
    }
    if (_finishedInitialImageIndexes.length >= initialImageCount) {
      setState(() {
        allowRemainingImages = true;
      });
    }
  }

  // ============================================================
  // TIẾN ĐỘ ĐỌC
  // ============================================================
  /// Giải mã sẵn vài trang quanh trang hiện tại vào bộ nhớ để chuyển
  /// trang tức thì. Chỉ giữ tối đa 5 ảnh (trang hiện tại ±2) nhằm tránh
  /// tốn RAM.
  void _precachePageWindow(int centerPage) {
    if (!mounted || !usePageMode || totalPages == 0) return;
    if (useOfflineImages) return;
    final int start = math.max(1, centerPage - 2);
    final int end = math.min(totalPages, centerPage + 2);
    for (int page = start; page <= end; page++) {
      final int blockIndex = _imageBlockIndexes[page - 1];
      if (blockIndex < 0 || blockIndex >= blocks.length) continue;
      final block = blocks[blockIndex];
      if (block is! Map) continue;
      final imageName = block['data']?.toString() ?? '';
      if (imageName.isEmpty) continue;
      final imageUrl = '${ApiConfig.chapterImage}/$imageName';
      precacheImage(
        CachedNetworkImageProvider(
          imageUrl,
          cacheManager: ChapterCacheManager.instance,
        ),
        context,
      ).then<void>(
            (_) {},
        onError: (Object error, StackTrace stackTrace) {
          debugPrint('Lỗi preload ảnh $imageName: $error');
        },
      );
    }
  }

  void updateReadingProgress() {
    if (_isJumpingToInitialPage || usePageMode || totalPages == 0) return;

    RenderBox? viewportObject;
    if (isWindows) {
      final object = _readerViewportKey.currentContext?.findRenderObject();
      if (object is RenderBox && object.hasSize) {
        viewportObject = object;
      }
    } else {
      if (!scrollController.hasClients) return;
      final object = _listViewKey.currentContext?.findRenderObject();
      if (object is RenderBox && object.hasSize) {
        viewportObject = object;
      }
    }
    if (viewportObject == null) return;

    // Nếu đang ở đầu chương (scroll offset ~0), luôn là trang 1
    if (scrollController.hasClients && scrollController.offset <= 1.0) {
      if (currentPage != 1 && mounted) {
        setState(() => currentPage = 1);
        _savePageProgressDebounced(1);
      }
      return;
    }

    // Xác định trang bằng một điểm cố định cách mép trái viewport 5 px
    // và cách mép trên 5 px. Không thay đổi thuật toán căn mép trên khi nhảy trang.
    final viewportTopLeft = viewportObject.localToGlobal(Offset.zero);
    final progressPoint = Offset(
      viewportTopLeft.dx + 5.0,
      viewportTopLeft.dy + 5.0,
    );

    int? pageAtProgressPoint;
    int? nearestFollowingPage;
    double nearestFollowingDistance = double.infinity;
    int? nearestPage;
    double nearestPageDistance = double.infinity;

    for (int i = 0; i < _imageKeys.length; i++) {
      final imageObject = _imageKeys[i].currentContext?.findRenderObject();
      if (imageObject is! RenderBox || !imageObject.hasSize) continue;

      final imageTopLeft = imageObject.localToGlobal(Offset.zero);
      final imageRect = imageTopLeft & imageObject.size;

      // Trang chứa đúng điểm kiểm tra 5 px là trang đang đọc.
      if (imageRect.contains(progressPoint)) {
        pageAtProgressPoint = i + 1;
        break;
      }

      // Dự phòng khi điểm kiểm tra rơi vào khe hở giữa hai ảnh.
      final imageBottom = imageTopLeft.dy + imageObject.size.height;
      final distance = progressPoint.dy < imageTopLeft.dy
          ? imageTopLeft.dy - progressPoint.dy
          : progressPoint.dy > imageBottom
          ? progressPoint.dy - imageBottom
          : 0.0;

      if (imageTopLeft.dy > progressPoint.dy &&
          imageTopLeft.dy - progressPoint.dy < nearestFollowingDistance) {
        nearestFollowingDistance = imageTopLeft.dy - progressPoint.dy;
        nearestFollowingPage = i + 1;
      }

      if (distance < nearestPageDistance) {
        nearestPageDistance = distance;
        nearestPage = i + 1;
      }
    }

    final newPage =
        pageAtProgressPoint ?? nearestFollowingPage ?? nearestPage ?? 1;

    if (newPage != currentPage && mounted) {
      setState(() => currentPage = newPage);
      _savePageProgressDebounced(newPage);
    }
  }

  void _scheduleReadingProgressUpdate() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || usePageMode || _isCtrlZooming) return;
      updateReadingProgress();
    });
  }

  void onPageChanged(int page) {
    if (!mounted || isWnChapter) return;
    final newPage = page + 1;
    if (newPage == currentPage) return;
    setState(() {
      currentPage = newPage;
    });
    _savePageProgressDebounced(newPage);
    _precachePageWindow(newPage);
  }

  @override
  void dispose() {
    _prefetchGeneration++;
    _jumpToImageRequestId++;
    _clearScrollAnchor();
    // Hủy debounce và lưu ngay trang đang đọc trước khi thoát chương.
    _pageSaveDebounceTimer?.cancel();
    _pageSaveDebounceTimer = null;
    // Lưu trang đang đọc trước khi thoát chương để đọc tiếp được nhảy đúng trang.
    if (currentChapterId > 0 && currentPage >= 1) {
      _savePageProgress(currentPage);
    }
    scrollController.removeListener(updateReadingProgress);
    transformController.removeListener(onTransformChanged);
    scrollController.dispose();
    _horizontalScrollController.dispose();
    _pageController.dispose();
    _keyboardFocusNode.dispose();
    transformController.dispose();
    _windowsCanvasController.dispose();
    super.dispose();
  }

  // ============================================================
  // ĐIỀU HƯỚNG CHƯƠNG
  // ============================================================
  void updateNextPrev() {
    index = chapters.indexWhere(
          (item) => chapterIdOf(item) == currentChapterId,
    );
    if (index == -1) {
      nextId = null;
      prevId = null;
      return;
    }
    final currentNumber = _getChapterNumber(chapters[index]);

    // Find previous chapter with different chapter number
    int? prevChapterId;
    for (int i = index - 1; i >= 0; i--) {
      if (_getChapterNumber(chapters[i]) != currentNumber) {
        prevChapterId = chapterIdOf(chapters[i]);
        break;
      }
    }
    prevId = prevChapterId;

    // Find next chapter with different chapter number
    int? nextChapterId;
    for (int i = index + 1; i < chapters.length; i++) {
      if (_getChapterNumber(chapters[i]) != currentNumber) {
        nextChapterId = chapterIdOf(chapters[i]);
        break;
      }
    }
    nextId = nextChapterId;
  }

  Future<void> saveLastRead(int chapterId) async {
    final prefs = await AppPreferences.getInstance();
    await prefs.setInt('lastStoryId', storyId);
    await prefs.setInt('lastChapterId', chapterId);
    await prefs.setString('lastReadCreatedById', currentSource);
  }

  /// Lưu trang hiện tại đang đọc của chương (theo storyId + chapterId)
  /// để khi đọc tiếp có thể nhảy đúng trang đó. Gọi trực tiếp (không debounce).
  Future<void> _savePageProgress(int page) async {
    if (page < 1 || storyId <= 0 || currentChapterId <= 0) return;
    try {
      final prefs = await AppPreferences.getInstance();
      await prefs.setInt('lastReadPage_${storyId}_$currentChapterId', page);
      // Đồng bộ lên backend nếu đã đăng nhập.
      final userString = prefs.getString('user');
      if (userString != null) {
        final user = User.fromJson(jsonDecode(userString));
        await LastRead().updateLastRead(
          user.id,
          storyId,
          currentChapterId,
          currentSource,
          page: page,
        );
      }
    } catch (e) {
      debugPrint('Không thể lưu tiến độ trang: $e');
    }
  }

  /// Gọi lưu tiến độ trang với debounce (mặc định 600ms) để tránh gửi quá
  /// nhiều request khi người đọc vuốt trang liên tiếp.
  void _savePageProgressDebounced(
      int page, {
        Duration delay = const Duration(milliseconds: 500),
      }) {
    if (page < 1 || storyId <= 0 || currentChapterId <= 0) return;
    _pageSaveDebounceTimer?.cancel();
    _pageSaveDebounceTimer = Timer(delay, () {
      _pageSaveDebounceTimer = null;
      if (!mounted) return;
      _savePageProgress(page);
    });
  }

  /// Đọc trang đã lưu của chương (nếu có), trả về null nếu chưa có.
  Future<int?> _loadSavedPage(int chapterId) async {
    if (storyId <= 0) return null;
    try {
      final prefs = await AppPreferences.getInstance();
      final page = prefs.getInt('lastReadPage_${storyId}_$chapterId');
      if (page == null || page < 1) return null;
      return page;
    } catch (e) {
      debugPrint('Không thể đọc tiến độ trang: $e');
      return null;
    }
  }

  /// Nút điều hướng chương luôn chuyển chương, không phụ thuộc chế độ đọc.
  void goNext() {
    if (loading) return;
    if (nextId != null) {
      fetchChapter(nextId!);
    } else {
      showDialog<void>(
        context: context,
        builder: (_) => const AlertDialog(
          title: Text('Thông báo'),
          content: Text('Đây là chương cuối rồi'),
        ),
      );
    }
  }

  /// Chuyển về chương trước và mở tại ảnh cuối của chương đó.
  void goPrev() {
    if (loading) return;
    if (prevId != null) {
      fetchChapter(prevId!, openAtLastPage: true);
    }
  }

  /// Nhảy một trang/ảnh trong chương. Chỉ khi đã ở biên mới chuyển chương.
  void goNextPage() {
    if (isWnChapter || loading || totalPages <= 0) return;
    if (currentPage < totalPages) {
      final targetIndex = currentPage; // currentPage là 1-based.
      if (usePageMode) {
        if (_pageController.hasClients) {
          _pageController.animateToPage(
            targetIndex,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
          );
        }
      } else {
        _jumpToImage(targetIndex, animate: true);
      }
      return;
    }
    goNext();
  }

  void goPrevPage() {
    if (isWnChapter || loading || totalPages <= 0) return;
    if (currentPage > 1) {
      final targetIndex = currentPage - 2; // 0-based.
      if (usePageMode) {
        if (_pageController.hasClients) {
          _pageController.animateToPage(
            targetIndex,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
          );
        }
      } else {
        _jumpToImage(targetIndex, animate: true);
      }
      return;
    }
    goPrev();
  }

  void handleReaderTap(TapUpDetails details, double width, {double? tapY}) {
    if (isWnChapter || loading || width <= 0) return;
    if (!tapNavigationEnabled) return;
    if (!usePageMode) {
      if (isMobile && _mobileZoomed) return;
      final tapX = details.localPosition.dx;
      final zoneWidth = width / 3;
      int targetPage = currentPage;
      if (tapY != null) {
        targetPage = _getPageAtVerticalPosition(tapY) ?? currentPage;
      }
      if (tapX < zoneWidth) {
        if (targetPage > 1) {
          final targetIndex = targetPage - 2;
          _jumpToImage(targetIndex, animate: true);
        } else {
          goPrev();
        }
        return;
      }
      if (tapX > width - zoneWidth) {
        if (targetPage < totalPages) {
          final targetIndex = targetPage;
          _jumpToImage(targetIndex, animate: true);
        } else {
          goNext();
        }
        return;
      }
    } else {
      final tapX = details.localPosition.dx;
      final zoneWidth = width / 3;
      if (tapX < zoneWidth) {
        goPrevPage();
        return;
      }
      if (tapX > width - zoneWidth) {
        goNextPage();
        return;
      }
    }
  }

  int? _getPageAtVerticalPosition(double tapY) {
    if (_imageKeys.isEmpty || !scrollController.hasClients) return null;

    int? nearestPage;
    double minDistance = double.infinity;

    // tapY và vị trí ảnh đều được đo trong hệ tọa độ global.
    // Không cộng/trừ scroll offset ở đây vì localToGlobal đã phản ánh
    // chính xác vị trí hiện tại sau khi cuộn.
    for (int i = 0; i < _imageKeys.length; i++) {
      final imageObject = _imageKeys[i].currentContext?.findRenderObject();
      if (imageObject is! RenderBox || !imageObject.hasSize) continue;

      final imageTop = imageObject.localToGlobal(Offset.zero).dy;
      final imageBottom = imageTop + imageObject.size.height;

      if (tapY >= imageTop && tapY <= imageBottom) {
        return i + 1;
      }

      final centerY = (imageTop + imageBottom) / 2;
      final distance = (tapY - centerY).abs();
      if (distance < minDistance) {
        minDistance = distance;
        nearestPage = i + 1;
      }
    }

    return nearestPage;
  }

  /// Hủy neo khi người đọc chủ động cuộn hoặc bắt đầu một lần nhảy mới.
  void _clearScrollAnchor() {
    _scrollAnchorImageIndex = null;
    _scrollAnchorChapterId = 0;
    _scrollAnchorViewportOffset = 0.0;
    _scrollAnchorAlignBottom = false;
    _scrollAnchorCorrectionScheduled = false;
  }

  /// Bật neo sau khi trang đích đã được căn vào viewport.
  void _activateScrollAnchor(int imageIndex, {bool alignBottom = false}) {
    if (!mounted || isWindows || usePageMode) return;
    if (imageIndex < 0 || imageIndex >= _imageKeys.length) return;

    final imageObject = _imageKeys[imageIndex].currentContext
        ?.findRenderObject();
    final viewportObject = _listViewKey.currentContext?.findRenderObject();
    if (imageObject is! RenderBox ||
        !imageObject.hasSize ||
        viewportObject is! RenderBox ||
        !viewportObject.hasSize) {
      return;
    }

    final imageTop = imageObject.localToGlobal(Offset.zero).dy;
    final imageBottom = imageTop + imageObject.size.height;
    final viewportTop = viewportObject.localToGlobal(Offset.zero).dy;
    final viewportBottom = viewportTop + viewportObject.size.height;
    _scrollAnchorImageIndex = imageIndex;
    _scrollAnchorChapterId = currentChapterId;
    _scrollAnchorAlignBottom = alignBottom;
    _scrollAnchorViewportOffset = alignBottom
        ? imageBottom - viewportBottom
        : imageTop - viewportTop;
  }

  /// Ảnh phía trước trang neo vừa thay đổi chiều cao. Đo lại vị trí trang neo
  /// sau layout rồi bù scroll offset đúng bằng độ lệch đó.
  void _scheduleScrollAnchorCorrection() {
    final anchorIndex = _scrollAnchorImageIndex;
    final chapterId = _scrollAnchorChapterId;
    if (anchorIndex == null ||
        chapterId != currentChapterId ||
        !scrollController.hasClients ||
        isWindows ||
        usePageMode ||
        _scrollAnchorCorrectionScheduled) {
      return;
    }

    _scrollAnchorCorrectionScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollAnchorCorrectionScheduled = false;
      if (!mounted ||
          chapterId != currentChapterId ||
          anchorIndex != _scrollAnchorImageIndex ||
          !scrollController.hasClients) {
        return;
      }

      if (anchorIndex < 0 || anchorIndex >= _imageKeys.length) return;
      final anchorObject = _imageKeys[anchorIndex].currentContext
          ?.findRenderObject();
      final viewportObject = _listViewKey.currentContext?.findRenderObject();
      if (anchorObject is! RenderBox ||
          !anchorObject.hasSize ||
          viewportObject is! RenderBox ||
          !viewportObject.hasSize) {
        return;
      }

      final anchorTop = anchorObject.localToGlobal(Offset.zero).dy;
      final anchorBottom = anchorTop + anchorObject.size.height;
      final viewportTop = viewportObject.localToGlobal(Offset.zero).dy;
      final viewportBottom = viewportTop + viewportObject.size.height;
      final actualOffset = _scrollAnchorAlignBottom
          ? anchorBottom - viewportBottom
          : anchorTop - viewportTop;
      final correction = actualOffset - _scrollAnchorViewportOffset;
      if (correction.abs() < 0.5) return;

      final position = scrollController.position;
      final correctedPixels = (position.pixels + correction)
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      if ((correctedPixels - position.pixels).abs() >= 0.5) {
        // jumpTo không tạo animation nên trang neo được giữ ổn định ngay ở frame này.
        scrollController.jumpTo(correctedPixels);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Callback khi ảnh đã tải xong. Không chờ ảnh phía trước; nếu ảnh nằm trước
  /// trang neo hoặc chính trang neo thì bù scroll offset để giữ nguyên vị trí trang neo.
  void _onReaderImageLoadFinished(int imageIndex, int chapterIdAtBuild) {
    if (!mounted || chapterIdAtBuild != currentChapterId) return;

    final anchorIndex = _scrollAnchorImageIndex;
    if (anchorIndex != null && imageIndex <= anchorIndex) {
      _scheduleScrollAnchorCorrection();
    }
  }

  /// Trang đích đã được dựng: căn ngay lập tức, không đợi các ảnh phía trước.
  /// alignBottom=true dùng khi lùi chương để cố định mép dưới trang cuối.
  void _waitForPreviousImagesAndAlign(
      int imageIndex, {
        required int requestId,
        required bool animate,
        bool alignBottom = false,
        VoidCallback? onCompleted,
      }) {
    if (!mounted || requestId != _jumpToImageRequestId) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || requestId != _jumpToImageRequestId) return;
      if (imageIndex < 0 || imageIndex >= _imageKeys.length) {
        onCompleted?.call();
        return;
      }

      final imageContext = _imageKeys[imageIndex].currentContext;
      if (imageContext == null) {
        final direction = imageIndex + 1 >= currentPage ? 1.0 : -1.0;
        _tryBuildAndJumpToImage(
          imageIndex,
          requestId: requestId,
          direction: direction,
          animate: animate,
          alignBottom: alignBottom,
          onCompleted: onCompleted,
        );
        return;
      }

      _alignImageTopToViewport(
        imageContext,
        anchorImageIndex: imageIndex,
        animate: animate,
        alignBottom: alignBottom,
        onCompleted: () {
          if (!mounted || requestId != _jumpToImageRequestId) return;
          onCompleted?.call();
        },
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _jumpToImage(
      int imageIndex, {
        bool animate = false,
        bool alignBottom = false,
        VoidCallback? onCompleted,
      }) {
    if (imageIndex < 0 || imageIndex >= _imageKeys.length) {
      onCompleted?.call();
      return;
    }

    final requestId = ++_jumpToImageRequestId;
    _clearScrollAnchor();

    if (isWindows && !usePageMode) {
      final imageObject = _imageKeys[imageIndex].currentContext
          ?.findRenderObject();
      final viewportObject = _readerViewportKey.currentContext
          ?.findRenderObject();

      if (imageObject is RenderBox &&
          imageObject.hasSize &&
          viewportObject is RenderBox &&
          viewportObject.hasSize) {
        final imageTop = imageObject.localToGlobal(Offset.zero).dy;
        final imageBottom = imageTop + imageObject.size.height;
        final viewportTop = viewportObject.localToGlobal(Offset.zero).dy;
        final viewportBottom = viewportTop + viewportObject.size.height;
        final verticalDelta = alignBottom
            ? viewportBottom - imageBottom
            : viewportTop - imageTop;

        final matrix = _windowsCanvasController.value.clone();
        final translation = matrix.getTranslation();
        matrix.setTranslationRaw(
          translation.x,
          translation.y + verticalDelta,
          0,
        );
        _applyWindowsCanvasMatrix(matrix, updateScale: false);
      }
      onCompleted?.call();
      return;
    }

    if (!scrollController.hasClients) {
      onCompleted?.call();
      return;
    }

    final direction = imageIndex + 1 >= currentPage ? 1.0 : -1.0;
    _tryBuildAndJumpToImage(
      imageIndex,
      requestId: requestId,
      direction: direction,
      animate: animate,
      alignBottom: alignBottom,
      onCompleted: onCompleted,
    );
  }

  /// Tìm trang đích trong ListView.builder và căn ảnh vào viewport.
  /// Ảnh phía trước tải muộn sẽ được xử lý bằng scroll anchoring.
  void _tryBuildAndJumpToImage(
      int imageIndex, {
        required int requestId,
        required double direction,
        required bool animate,
        bool alignBottom = false,
        VoidCallback? onCompleted,
      }) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || requestId != _jumpToImageRequestId) return;
      if (imageIndex < 0 || imageIndex >= _imageKeys.length) {
        onCompleted?.call();
        return;
      }

      final imageContext = _imageKeys[imageIndex].currentContext;
      if (imageContext != null) {
        _waitForPreviousImagesAndAlign(
          imageIndex,
          requestId: requestId,
          animate: animate,
          alignBottom: alignBottom,
          onCompleted: onCompleted,
        );
        return;
      }

      if (!scrollController.hasClients) {
        onCompleted?.call();
        return;
      }

      final position = scrollController.position;
      if (!position.hasContentDimensions) {
        _tryBuildAndJumpToImage(
          imageIndex,
          requestId: requestId,
          direction: direction,
          animate: animate,
          alignBottom: alignBottom,
          onCompleted: onCompleted,
        );
        return;
      }

      final step = math.max(position.viewportDimension * 0.8, 200.0);
      final targetOffset = (position.pixels + direction * step)
          .clamp(0.0, position.maxScrollExtent)
          .toDouble();

      if ((targetOffset - position.pixels).abs() < 0.5) {
        // Không tìm thấy item ở biên: kết thúc an toàn thay vì giữ cờ khóa
        // tiến độ đọc mãi mãi.
        onCompleted?.call();
        return;
      }

      scrollController.jumpTo(targetOffset);
      _tryBuildAndJumpToImage(
        imageIndex,
        requestId: requestId,
        direction: direction,
        animate: animate,
        alignBottom: alignBottom,
        onCompleted: onCompleted,
      );
    });

    // addPostFrameCallback không tự tạo frame tiếp theo.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Căn mép trên hoặc mép dưới của ảnh vào cạnh tương ứng của viewport.
  /// Lùi chương dùng mép dưới để trang cuối nằm sát đáy vùng đọc.
  void _alignImageTopToViewport(
      BuildContext imageContext, {
        required int anchorImageIndex,
        required bool animate,
        bool alignBottom = false,
        VoidCallback? onCompleted,
      }) {
    if (!mounted || !scrollController.hasClients) {
      onCompleted?.call();
      return;
    }

    final imageObject = imageContext.findRenderObject();
    final viewportObject = _listViewKey.currentContext?.findRenderObject();

    if (imageObject is! RenderBox ||
        !imageObject.hasSize ||
        viewportObject is! RenderBox ||
        !viewportObject.hasSize) {
      onCompleted?.call();
      return;
    }

    final imageTop = imageObject.localToGlobal(Offset.zero).dy;
    final imageBottom = imageTop + imageObject.size.height;
    final viewportTop = viewportObject.localToGlobal(Offset.zero).dy;
    final viewportBottom = viewportTop + viewportObject.size.height;
    final position = scrollController.position;

    final alignmentDelta = alignBottom
        ? imageBottom - viewportBottom
        : imageTop - viewportTop;
    final targetOffset = (position.pixels + alignmentDelta)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();

    if ((targetOffset - position.pixels).abs() < 0.5) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _activateScrollAnchor(anchorImageIndex, alignBottom: alignBottom);
        updateReadingProgress();
        onCompleted?.call();
      });
      WidgetsBinding.instance.ensureVisualUpdate();
      return;
    }

    if (animate) {
      scrollController
          .animateTo(
        targetOffset,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      )
          .whenComplete(() {
        if (!mounted) return;
        _activateScrollAnchor(anchorImageIndex, alignBottom: alignBottom);
        updateReadingProgress();
        onCompleted?.call();
      });
    } else {
      scrollController.jumpTo(targetOffset);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _activateScrollAnchor(anchorImageIndex, alignBottom: alignBottom);
        updateReadingProgress();
        onCompleted?.call();
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
  }

  // ============================================================
  // CUỘN VÀ ZOOM WINDOWS
  // ============================================================
  // ============================================================
  // WINDOWS CANVAS: CUỘN VÀ ZOOM TOÀN BỘ CHƯƠNG
  // ============================================================
  Size _windowsCanvasViewportSize() {
    final object = _readerViewportKey.currentContext?.findRenderObject();
    return object is RenderBox && object.hasSize ? object.size : Size.zero;
  }

  Size _windowsCanvasContentSize() {
    final object = _windowsCanvasKey.currentContext?.findRenderObject();
    return object is RenderBox && object.hasSize ? object.size : Size.zero;
  }

  Matrix4 _clampWindowsCanvasMatrix(Matrix4 source) {
    final viewport = _windowsCanvasViewportSize();
    final content = _windowsCanvasContentSize();
    if (viewport.isEmpty || content.isEmpty) return source;
    final matrix = source.clone();
    final scale = matrix
        .getMaxScaleOnAxis()
        .clamp(minZoomScale, maxZoomLimit)
        .toDouble();
    final scaledWidth = content.width * scale;
    final scaledHeight = content.height * scale;
    final translation = matrix.getTranslation();
    final minX = scaledWidth <= viewport.width
        ? (viewport.width - scaledWidth) / 2
        : viewport.width - scaledWidth;
    final maxX = scaledWidth <= viewport.width ? minX : 0.0;
    final minY = scaledHeight <= viewport.height
        ? (viewport.height - scaledHeight) / 2
        : viewport.height - scaledHeight;
    final maxY = scaledHeight <= viewport.height ? minY : 0.0;
    matrix.setTranslationRaw(
      translation.x.clamp(minX, maxX).toDouble(),
      translation.y.clamp(minY, maxY).toDouble(),
      0,
    );
    return matrix;
  }

  void _applyWindowsCanvasMatrix(Matrix4 matrix, {bool updateScale = true}) {
    if (!isWindows || !mounted) return;
    final clamped = _clampWindowsCanvasMatrix(matrix);
    _windowsCanvasController.value = clamped;
    if (updateScale) {
      final nextScale = clamped
          .getMaxScaleOnAxis()
          .clamp(minZoomScale, maxZoomLimit)
          .toDouble();
      if ((nextScale - zoomScale).abs() > 0.0001) {
        setState(() => zoomScale = nextScale);
      }
    }
    _scheduleReadingProgressUpdate();
  }

  void _translateWindowsCanvas(double dx, double dy) {
    if (!isWindows || usePageMode) return;
    final matrix = _windowsCanvasController.value.clone();
    final translation = matrix.getTranslation();
    matrix.setTranslationRaw(translation.x + dx, translation.y + dy, 0);
    _applyWindowsCanvasMatrix(matrix, updateScale: false);
  }

  void scrollBy(double offset) {
    _clearScrollAnchor();
    if (isWindows && !usePageMode) {
      _translateWindowsCanvas(0, -offset * scrollSensitivity);
      return;
    }
    if (!scrollController.hasClients) return;
    if (usePageMode && totalPages > 0) return;
    final position = scrollController.position;
    final adjustedOffset = isWindows ? offset * scrollSensitivity : offset;
    final target = (scrollController.offset + adjustedOffset)
        .clamp(0.0, position.maxScrollExtent)
        .toDouble();
    scrollController.animateTo(
      target,
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
    );
  }

  void scrollByWheel(double delta) {
    _clearScrollAnchor();
    if (!isWindows) return;
    if (!usePageMode) {
      _translateWindowsCanvas(0, -delta * scrollSensitivity);
      return;
    }
    if (!scrollController.hasClients) return;
    final position = scrollController.position;
    final target = (position.pixels + delta * scrollSensitivity)
        .clamp(0.0, position.maxScrollExtent)
        .toDouble();
    if ((target - position.pixels).abs() > 0.1) {
      scrollController.jumpTo(target);
    }
  }

  void scrollHorizontallyByWheel(double delta) {
    if (!isWindows) return;
    if (!usePageMode) {
      _translateWindowsCanvas(-delta * scrollSensitivity, 0);
      return;
    }
    if (!_horizontalScrollController.hasClients) return;
    final position = _horizontalScrollController.position;
    final target = (position.pixels + delta * scrollSensitivity)
        .clamp(0.0, position.maxScrollExtent)
        .toDouble();
    if ((target - position.pixels).abs() > 0.1) {
      _horizontalScrollController.jumpTo(target);
    }
  }

  void handlePointerSignal(PointerSignalEvent event) {
    if (!isWindows || event is! PointerScrollEvent) return;
    final delta = event.scrollDelta.dy;
    final horizontalDelta = event.scrollDelta.dx;
    final ctrlPressed = HardwareKeyboard.instance.isControlPressed;
    if (!ctrlPressed) {
      if (_isCtrlZooming && mounted) {
        setState(() => _isCtrlZooming = false);
        _scheduleReadingProgressUpdate();
      }
      final useHorizontalScroll =
          HardwareKeyboard.instance.isShiftPressed ||
              horizontalDelta.abs() > 0.0;
      if (useHorizontalScroll) {
        scrollHorizontallyByWheel(
          horizontalDelta.abs() > 0.0 ? horizontalDelta : delta,
        );
      } else {
        scrollByWheel(delta);
      }
      return;
    }
    if (!_isCtrlZooming && mounted) {
      setState(() => _isCtrlZooming = true);
    }
    final viewport = _windowsCanvasViewportSize();
    if (viewport.isEmpty) return;
    if (usePageMode) {
      // Chế độ từng trang vẫn giữ cơ chế zoom theo chiều rộng cũ.
      final oldScale = zoomScale;
      final nextScale = (oldScale * math.exp(-delta * 0.0008))
          .clamp(minZoomScale, maxZoomLimit)
          .toDouble();
      if ((nextScale - oldScale).abs() < 0.0001) return;
      final center = viewport.center(Offset.zero);
      final ratio = nextScale / oldScale;
      if (_horizontalScrollController.hasClients) {
        final position = _horizontalScrollController.position;
        final target = (position.pixels + center.dx) * ratio - center.dx;
        _horizontalScrollController.jumpTo(
          target.clamp(0.0, position.maxScrollExtent).toDouble(),
        );
      }
      setState(() => zoomScale = nextScale);
      return;
    }
    final oldMatrix = _windowsCanvasController.value.clone();
    final oldScale = oldMatrix.getMaxScaleOnAxis();
    final nextScale = (oldScale * math.exp(-delta * 0.0008))
        .clamp(minZoomScale, maxZoomLimit)
        .toDouble();
    if ((nextScale - oldScale).abs() < 0.0001) return;
    // Zoom toàn bộ canvas quanh tâm viewport, không theo từng ảnh và
    // không phụ thuộc vị trí con trỏ chuột.
    final center = viewport.center(Offset.zero);
    final ratio = nextScale / oldScale;
    final nextMatrix = Matrix4.identity()
      ..translate(center.dx, center.dy)
      ..scale(ratio)
      ..translate(-center.dx, -center.dy)
      ..multiply(oldMatrix);
    _applyWindowsCanvasMatrix(nextMatrix);
  }

  // ============================================================
  // ZOOM MOBILE
  // ============================================================
  void onTransformChanged() {
    final zoomed = transformController.value.getMaxScaleOnAxis() > 1.01;
    if (zoomed != _mobileZoomed && mounted) {
      setState(() {
        _mobileZoomed = zoomed;
      });
    }
  }

  void handleMobilePointerMove(PointerMoveEvent event) {
    if (!isMobile || !_mobileZoomed || _activePointers.length != 1) {
      return;
    }
    final size = _mobileViewport;
    if (size.isEmpty) return;
    final matrix = transformController.value.clone();
    final scale = matrix.getMaxScaleOnAxis();
    final translation = matrix.getTranslation();
    final minX = size.width - size.width * scale;
    final minY = size.height - size.height * scale;
    final newX = (translation.x + event.delta.dx).clamp(minX, 0.0).toDouble();
    final dy = event.delta.dy;
    final desiredY = translation.y + dy;
    final newY = desiredY.clamp(minY, 0.0).toDouble();
    final leftover = desiredY - newY;
    if (leftover != 0 && scrollController.hasClients) {
      final pos = scrollController.position;
      final target = (scrollController.offset - leftover / scale)
          .clamp(0.0, pos.maxScrollExtent)
          .toDouble();
      scrollController.jumpTo(target);
    }
    matrix.setTranslationRaw(newX, newY, 0);
    transformController.value = matrix;
  }

  // ============================================================
  // BÀN PHÍM
  // ============================================================
  KeyEventResult handleKeyboardEvent(FocusNode node, KeyEvent event) {
    if (isWindows &&
        (event.logicalKey == LogicalKeyboardKey.controlLeft ||
            event.logicalKey == LogicalKeyboardKey.controlRight)) {
      final isPressed = event is KeyDownEvent || event is KeyRepeatEvent;
      if (_isCtrlZooming != isPressed && mounted) {
        setState(() {
          _isCtrlZooming = isPressed;
        });
        if (!isPressed) {
          _scheduleReadingProgressUpdate();
        }
      }
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowUp:
        scrollBy(-100);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowDown:
        scrollBy(100);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowLeft:
        if (event is KeyDownEvent) goPrev();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowRight:
        if (event is KeyDownEvent) goNext();
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
  }

  void handleFocusChange(bool hasFocus) {
    if (hasFocus) return;
    if (_isCtrlZooming && mounted) {
      setState(() {
        _isCtrlZooming = false;
      });
      _scheduleReadingProgressUpdate();
    }
  }

  // ============================================================
  // SIDEBAR WINDOWS
  // ============================================================
  Widget buildWindowsSidebar() {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: 64,
      color: colorScheme.surfaceContainer,
      child: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 8),
            IconButton(
              tooltip: 'Chương trước (←)',
              onPressed: loading ? null : goPrev,
              icon: const Icon(Icons.skip_previous),
            ),
            IconButton(
              tooltip: 'Về trang chủ',
              onPressed: () {
                Navigator.popUntil(context, (route) => route.isFirst);
              },
              icon: const Icon(Icons.home),
            ),
            IconButton(
              tooltip: 'Danh sách chương',
              onPressed: () => _scaffoldKey.currentState?.openDrawer(),
              icon: const Icon(Icons.menu_book),
            ),
            const Divider(),
            const Spacer(),
            const SizedBox(height: 12),
            IconButton(
              tooltip: 'Chương tiếp theo (→)',
              onPressed: loading ? null : goNext,
              icon: const Icon(Icons.skip_next),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  // ============================================================
  // ẢNH BÌA
  // ============================================================
  Widget buildCoverImage() {
    if (isOffline) {
      return FutureBuilder<File?>(
        future: OfflineEntryService.instance.getImage(
          storyId,
          'cover/$coverUrl',
        ),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const SizedBox(
              width: 80,
              height: 110,
              child: Center(child: CircularProgressIndicator()),
            );
          }
          final file = snapshot.data;
          if (file == null) return coverPlaceholder();
          return Image.file(
            file,
            width: 80,
            height: 110,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => coverPlaceholder(),
          );
        },
      );
    }
    return CachedNetworkImage(
      imageUrl: '${ApiConfig.coverImage}/$coverUrl',
      width: 80,
      height: 110,
      fit: BoxFit.cover,
      errorWidget: (_, __, ___) => coverPlaceholder(),
    );
  }

  Widget coverPlaceholder() {
    return const SizedBox(width: 80, height: 110, child: Icon(Icons.book));
  }

  // ============================================================
  // NỘI DUNG BLOCK
  // ============================================================
  Widget buildBlock(
      dynamic block,
      int blockIndex,
      double effectiveZoom,
      double contentWidth, {
        bool pageMode = false,
        double pageHeight = 0,
      }) {
    if (block is! Map) {
      return const SizedBox.shrink();
    }
    if (block['type'] == 'text') {
      return Padding(
        padding: EdgeInsets.symmetric(
          vertical: 8,
          horizontal: 16 * effectiveZoom,
        ),
        child: Text(
          block['data']?.toString() ?? '',
          style: TextStyle(
            fontFamily: 'NotoSerif',
            fontSize: 18 * effectiveZoom,
            height: 1.5,
          ),
        ),
      );
    }
    if (block['type'] == 'image') {
      final imageIndex = _imageIndexByBlockIndex[blockIndex];
      if (imageIndex < 0 || imageIndex >= _imageKeys.length) {
        return const SizedBox.shrink();
      }
      final imageName = block['data']?.toString() ?? '';
      // Không trì hoãn tải ảnh theo vị trí cuộn/trang hiện tại.
      const shouldLoad = true;
      final imageChapterId = currentChapterId;
      final imageAspectRatio = imageIndex >= 0 &&
              imageIndex < _imageDimensions.length
          ? _imageDimensions[imageIndex]
          : null;
      return _ReaderChapterImage(
        key: _imageKeys[imageIndex],
        storyId: storyId,
        imageName: imageName,
        imageUrl: '${ApiConfig.chapterImage}/$imageName',
        offline: useOfflineImages,
        shouldLoad: shouldLoad,
        width: contentWidth,
        pageMode: pageMode,
        fitToPage: effectiveZoom <= 1.0001,
        pageHeight: pageHeight,
        aspectRatio: imageAspectRatio,
        onLoadFinished: () =>
            _onReaderImageLoadFinished(imageIndex, imageChapterId),
      );
    }
    return const SizedBox.shrink();
  }

  // ============================================================
  // CHẾ ĐỘ CUỘN LIÊN TỤC
  // ============================================================
  Widget buildScrollContent(
      double availableWidth,
      double availableHeight,
      double contentWidth,
      double effectiveZoom,
      ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTapUp: isWnChapter
              ? null
              : (details) => handleReaderTap(
            details,
            constraints.maxWidth,
            tapY: details.globalPosition.dy,
          ),
          child: SizedBox.expand(
            child: Center(
              child: SizedBox(
                width: contentWidth,
                height: availableHeight,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: AbsorbPointer(
                    absorbing:
                    (isWindows && _isCtrlZooming) ||
                        (isMobile &&
                            (_mobileZoomed || _activePointers.length >= 2)),
                    child: NotificationListener<ScrollStartNotification>(
                      onNotification: (notification) {
                        // Người đọc tự kéo danh sách: không tiếp tục neo trang cũ.
                        if (notification.dragDetails != null) {
                          _clearScrollAnchor();
                        }
                        return false;
                      },
                      child: ListView.builder(
                        key: _listViewKey,
                        controller: scrollController,
                        physics:
                        (isWindows ||
                            (isMobile &&
                                (_mobileZoomed ||
                                    _activePointers.length >= 2)))
                            ? const NeverScrollableScrollPhysics()
                            : const AlwaysScrollableScrollPhysics(),
                        padding: EdgeInsets.zero,
                        cacheExtent: 1200,
                        itemCount: blocks.length,
                        itemBuilder: (context, i) {
                          return SizedBox(
                            width: contentWidth,
                            child: buildBlock(
                              blocks[i],
                              i,
                              effectiveZoom,
                              contentWidth,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  // ============================================================
  // CHẾ ĐỘ ĐỌC TỪNG TRANG
  // ============================================================
  Widget buildSinglePageContent(
      double contentWidth,
      double effectiveZoom,
      double availableHeight,
      ) {
    if (totalPages == 0) {
      return const Center(child: Text('Chương này không có ảnh.'));
    }
    return SizedBox.expand(
      child: PageView.builder(
        controller: _pageController,
        scrollDirection: Axis.horizontal,
        physics: _mobileZoomed
            ? const NeverScrollableScrollPhysics()
            : const PageScrollPhysics(),
        itemCount: totalPages,
        onPageChanged: onPageChanged,
        itemBuilder: (context, pageIndex) {
          final blockIndex = _imageBlockIndexes[pageIndex];
          return LayoutBuilder(
            builder: (context, constraints) {
              return GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTapUp: (details) =>
                    handleReaderTap(details, constraints.maxWidth),
                child: SizedBox.expand(
                  child: Center(
                    child: buildBlock(
                      blocks[blockIndex],
                      blockIndex,
                      effectiveZoom,
                      contentWidth,
                      pageMode: true,
                      pageHeight: availableHeight,
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  // ============================================================
  // DỰNG NỘI DUNG CHƯƠNG
  // ============================================================
  Widget buildWindowsCanvas(
      double availableWidth,
      double availableHeight,
      double baseContentWidth,
      ) {
    return InteractiveViewer(
      transformationController: _windowsCanvasController,
      constrained: false,
      panEnabled: true,
      scaleEnabled: false,
      minScale: minZoomScale,
      maxScale: maxZoomLimit,
      boundaryMargin: EdgeInsets.zero,
      clipBehavior: Clip.hardEdge,
      onInteractionUpdate: (_) => _scheduleReadingProgressUpdate(),
      child: SizedBox(
        key: _windowsCanvasKey,
        width: availableWidth,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: List<Widget>.generate(blocks.length, (blockIndex) {
            return SizedBox(
              width: availableWidth,
              child: Center(
                child: SizedBox(
                  width: baseContentWidth,
                  child: buildBlock(
                    blocks[blockIndex],
                    blockIndex,
                    1.0,
                    baseContentWidth,
                  ),
                ),
              ),
            );
          }),
        ),
      ),
    );
  }

  Widget buildChapterContent() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth;
        final availableHeight = constraints.maxHeight;
        final desiredWidth = (availableHeight * 0.7)
            .clamp(320.0, 900.0)
            .toDouble();
        final baseContentWidth = desiredWidth < availableWidth
            ? desiredWidth
            : availableWidth;
        lastAvailableWidth = availableWidth;
        lastBaseContentWidth = baseContentWidth;
        final effectiveZoom = isWindows ? zoomScale : 1.0;
        if (isWindows) {
          // Không giới hạn zoom theo kích thước fit của cửa sổ.
          // Người đọc có thể phóng to đến maxZoomLimit trên mọi màn hình.
          maxAllowedZoomScale = maxZoomLimit;
        }
        if (isWindows && !usePageMode) {
          return SizedBox(
            width: availableWidth,
            height: availableHeight,
            child: buildWindowsCanvas(
              availableWidth,
              availableHeight,
              baseContentWidth,
            ),
          );
        }
        final contentWidth = (baseContentWidth * effectiveZoom)
            .clamp(1.0, 5000.0)
            .toDouble();
        return SizedBox(
          width: availableWidth,
          height: availableHeight,
          child: Center(
            child: SingleChildScrollView(
              controller: _horizontalScrollController,
              scrollDirection: Axis.horizontal,
              physics: const NeverScrollableScrollPhysics(),
              child: SizedBox(
                width: contentWidth,
                height: availableHeight,
                child: usePageMode
                    ? buildSinglePageContent(
                  contentWidth,
                  effectiveZoom,
                  availableHeight,
                )
                    : buildScrollContent(
                  availableWidth,
                  availableHeight,
                  contentWidth,
                  effectiveZoom,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  // ============================================================
  // VÙNG ĐỌC THEO NỀN TẢNG
  // ============================================================
  Widget buildReaderBody() {
    final content = buildChapterContent();
    if (isWindows) {
      return Listener(
        key: _readerViewportKey,
        behavior: HitTestBehavior.translucent,
        onPointerSignal: handlePointerSignal,
        child: Stack(children: [content, _buildScrollToTopButton()]),
      );
    }
    if (isMobile) {
      return LayoutBuilder(
        builder: (context, constraints) {
          _mobileViewport = Size(constraints.maxWidth, constraints.maxHeight);
          return Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) {
              final wasMultiTouch = _activePointers.length >= 2;
              _activePointers.add(e.pointer);
              if (!wasMultiTouch && _activePointers.length >= 2) {
                if (scrollController.hasClients) {
                  scrollController.position.hold(() {});
                }
                if (mounted) setState(() {});
              }
            },
            onPointerUp: (e) {
              final wasMultiTouch = _activePointers.length >= 2;
              _activePointers.remove(e.pointer);
              if (wasMultiTouch && _activePointers.length < 2 && mounted) {
                setState(() {});
              }
            },
            onPointerCancel: (e) {
              final wasMultiTouch = _activePointers.length >= 2;
              _activePointers.remove(e.pointer);
              if (wasMultiTouch && _activePointers.length < 2 && mounted) {
                setState(() {});
              }
            },
            onPointerMove: handleMobilePointerMove,
            child: Stack(
              children: [
                InteractiveViewer(
                  key: ValueKey('mobile-reader-$currentChapterId'),
                  transformationController: transformController,
                  minScale: 1.0,
                  maxScale: maxZoomLimit,
                  scaleEnabled: true,
                  panEnabled: _activePointers.length >= 2,
                  constrained: true,
                  clipBehavior: Clip.hardEdge,
                  boundaryMargin: EdgeInsets.zero,
                  child: SizedBox(
                    width: constraints.maxWidth,
                    height: constraints.maxHeight,
                    child: content,
                  ),
                ),
                _buildScrollToTopButton(),
              ],
            ),
          );
        },
      );
    }
    return content;
  }

  Widget _buildScrollToTopButton() {
    return Positioned(
      right: 16,
      bottom: 16,
      child: AnimatedOpacity(
        opacity: _showScrollToTopButton ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
        child: AnimatedScale(
          scale: _showScrollToTopButton ? 1.0 : 0.0,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutBack,
          child: FloatingActionButton(
            mini: true,
            onPressed: _showScrollToTopButton ? scrollToTop : null,
            tooltip: 'Nhảy lên đầu',
            backgroundColor: const Color(0xFF211A16),
            foregroundColor: Colors.white,
            elevation: 4,
            child: const Icon(Icons.keyboard_arrow_up, size: 28),
          ),
        ),
      ),
    );
  }

  // ============================================================
  // THANH ĐIỀU HƯỚNG DƯỚI
  // ============================================================
  Widget buildBottomNavigationBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      color: const Color(0xFF211A16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                onPressed: loading ? null : goPrev,
                icon: const Icon(Icons.arrow_back, color: Colors.white),
                tooltip: 'Chương trước',
              ),
              IconButton(
                onPressed: _showCommentDialog,
                icon: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    const Icon(Icons.comment, color: Colors.white),
                    if (commentCount > 0)
                      Positioned(
                        right: -4,
                        top: -4,
                        child: Container(
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            color: Colors.red,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          constraints: const BoxConstraints(
                            minWidth: 16,
                            minHeight: 16,
                          ),
                          child: Text(
                            commentCount > 99 ? '99+' : commentCount.toString(),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                  ],
                ),
                tooltip: 'Bình luận ($commentCount)',
              ),
              IconButton(
                onPressed: () {
                  Navigator.popUntil(context, (route) => route.isFirst);
                },
                icon: const Icon(Icons.home, color: Colors.white),
                tooltip: 'Về trang chủ',
              ),
            ],
          ),
          if (!isWnChapter && totalPages > 0)
            InkWell(
              onTap: _showPageJumpDialog,
              borderRadius: BorderRadius.circular(20),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$currentPage / $totalPages',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                onPressed: () => _scaffoldKey.currentState?.openDrawer(),
                icon: const Icon(Icons.menu, color: Colors.white),
                tooltip: 'Danh sách chương',
              ),
              IconButton(
                onPressed: loading ? null : goNext,
                icon: const Icon(Icons.arrow_forward, color: Colors.white),
                tooltip: 'Chương tiếp theo',
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ============================================================
  // CHỌN SOURCE
  // ============================================================
  Widget buildSourceSelector() {
    if (sources.isEmpty) {
      return const SizedBox.shrink();
    }
    final selectedSource = sources.contains(currentSource)
        ? currentSource
        : sources.first;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Nguồn truyện', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            key: ValueKey(selectedSource),
            initialValue: selectedSource,
            isExpanded: true,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              contentPadding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
            ),
            items: sources.map((source) {
              final count = getChaptersBySource(source).length;
              return DropdownMenuItem<String>(
                value: source,
                child: Text(
                  '$source ($count chương)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              );
            }).toList(),
            onChanged: loading
                ? null
                : (source) {
              if (source != null) {
                changeSource(source);
              }
            },
          ),
        ],
      ),
    );
  }

  // ============================================================
  // GIAO DIỆN
  // ============================================================
  @override
  Widget build(BuildContext context) {
    if (chapter == null) {
      return Scaffold(
        body: Center(
          child: loading
              ? const CircularProgressIndicator()
              : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 42),
              const SizedBox(height: 12),
              const Text('Không thể mở chương truyện.'),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: initData,
                child: const Text('Thử lại'),
              ),
            ],
          ),
        ),
      );
    }
    return Scaffold(
      key: _scaffoldKey,
      drawer: Drawer(
        child: SafeArea(
          child: ListView(
            padding: EdgeInsets.zero,
            children: [
              DrawerHeader(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: buildCoverImage(),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: GestureDetector(
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) =>
                                  StoryDetailScreen(storyId: storyId),
                            ),
                          );
                        },
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              lastStoryTitle,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 6),
                            Text('Ch. $lastChapterNumber'),
                            const SizedBox(height: 4),
                            Text(
                              'Nguồn: $currentSource',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            if (isOffline)
                              const Padding(
                                padding: EdgeInsets.only(top: 4),
                                child: Text(
                                  'Đang đọc Offline',
                                  style: TextStyle(fontSize: 11),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              buildSourceSelector(),
              if (loading)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator()),
                ),
              if (!loading && chapters.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Source này chưa có chapter.'),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                    childAspectRatio: 2.2,
                  ),
                  itemCount: chapters.length,
                  itemBuilder: (context, chapterIndex) {
                    final c = chapters[chapterIndex];
                    final selectedChapterId = chapterIdOf(c);
                    final isCurrent = selectedChapterId == currentChapterId;
                    return Material(
                      color: isCurrent
                          ? Theme.of(context).colorScheme.primary
                          : Theme.of(context).cardColor,
                      borderRadius: BorderRadius.circular(8),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: loading || selectedChapterId == null
                            ? null
                            : () {
                          Navigator.pop(context);
                          fetchChapter(selectedChapterId);
                        },
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Text(
                              'Ch. ${c['chapterNumber']}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: isCurrent
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                                color: isCurrent
                                    ? Theme.of(context).colorScheme.onPrimary
                                    : Theme.of(
                                  context,
                                ).textTheme.bodyMedium?.color,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
        centerTitle: true,
        title: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${chapter!['title']}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16),
            ),
            Text(
              currentSource,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
        actions: [
          if (!isWnChapter)
            IconButton(
              tooltip: 'Cài đặt đọc',
              onPressed: showReaderSettingsDialog,
              icon: const Icon(Icons.settings),
            ),
        ],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : Focus(
        focusNode: _keyboardFocusNode,
        autofocus: true,
        onKeyEvent: handleKeyboardEvent,
        onFocusChange: handleFocusChange,
        child: Row(
          children: [
            if (isWindows) buildWindowsSidebar(),
            Expanded(child: buildReaderBody()),
          ],
        ),
      ),
      bottomNavigationBar: isWindows ? null : buildBottomNavigationBar(),
    );
  }
}

// ============================================================
// WIDGET ẢNH CHƯƠNG HỖ TRỢ OFFLINE
// ============================================================
class _ReaderChapterImage extends StatefulWidget {
  final int storyId;
  final String imageName;
  final String imageUrl;
  final bool offline;
  final bool shouldLoad;
  final double width;

  // Chỉ bật khi đọc từng trang.
  final bool pageMode;

  // Chỉ fit vào trang ở mức zoom gốc; khi phóng to phải giữ nguyên tỷ lệ pixel.
  final bool fitToPage;

  // Tỷ lệ height/width của ảnh từ backend (w/h). Nếu null dùng tỷ lệ mặc định.
  final double? aspectRatio;

  // Chiều cao vùng hiển thị một trang.
  final double pageHeight;
  final VoidCallback? onLoadFinished;

  const _ReaderChapterImage({
    super.key,
    required this.storyId,
    required this.imageName,
    required this.imageUrl,
    required this.offline,
    required this.shouldLoad,
    required this.width,
    this.pageMode = false,
    this.fitToPage = true,
    this.aspectRatio,
    this.pageHeight = 0,
    this.onLoadFinished,
  });

  @override
  State<_ReaderChapterImage> createState() => _ReaderChapterImageState();
}

class _ReaderChapterImageState extends State<_ReaderChapterImage> {
  File? _localFile;
  bool _loadingLocalFile = false;
  bool _localLoadStarted = false;
  bool _notifiedFinished = false;
  double? _imageWidth;
  double? _imageHeight;

  @override
  void didUpdateWidget(covariant _ReaderChapterImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageName != widget.imageName ||
        oldWidget.storyId != widget.storyId ||
        oldWidget.offline != widget.offline) {
      _localFile = null;
      _localLoadStarted = false;
      _loadingLocalFile = false;
      _notifiedFinished = false;
    }
  }

  void _notifyFinished() {
    if (_notifiedFinished) return;
    _notifiedFinished = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.onLoadFinished?.call();
      }
    });
  }

  void _onDimensionsLoaded(double width, double height) {
    if (!mounted) return;
    setState(() {
      _imageWidth = width;
      _imageHeight = height;
    });
  }

  double get _effectiveAspectRatio {
    if (widget.aspectRatio != null && widget.aspectRatio! > 0) {
      return widget.aspectRatio!;
    }
    if (_imageWidth != null && _imageHeight != null && _imageWidth! > 0) {
      return _imageHeight! / _imageWidth!;
    }
    return defaultImageAspectRatio;
  }

  Future<void> _loadLocalFile() async {
    if (_localLoadStarted || !widget.shouldLoad) {
      return;
    }
    _localLoadStarted = true;
    _loadingLocalFile = true;
    try {
      final filename = widget.imageName.replaceAll('\\', '/').split('/').last;
      final file = await OfflineEntryService.instance.getImage(
        widget.storyId,
        'chapter/$filename',
      );
      if (!mounted) return;
      setState(() {
        _localFile = file;
        _loadingLocalFile = false;
      });
      _notifyFinished();
    } catch (e) {
      debugPrint('Lỗi đọc ảnh Offline: $e');
      if (!mounted) return;
      setState(() {
        _loadingLocalFile = false;
      });
      _notifyFinished();
    }
  }

  Widget _placeholder() {
    final double width = widget.width;
    if (!width.isFinite) {
      return const SizedBox(
        width: double.infinity,
        height: 220,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    return SizedBox(
      width: width,
      height: width * _effectiveAspectRatio,
      child: const Center(child: CircularProgressIndicator()),
    );
  }

  Widget _errorWidget() {
    final double width = widget.width;
    if (!width.isFinite) {
      return SizedBox(
        width: double.infinity,
        height: 160,
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.broken_image_outlined,
                size: 36,
                color: Colors.grey,
              ),
              const SizedBox(height: 8),
              Text(
                widget.offline
                    ? 'Ảnh chưa có trong package Offline'
                    : 'Không thể tải ảnh',
                style: const TextStyle(color: Colors.grey),
              ),
              if (!widget.offline)
                TextButton(
                  onPressed: () {
                    setState(() {
                      _notifiedFinished = false;
                    });
                  },
                  child: const Text('Thử tải lại'),
                ),
            ],
          ),
        ),
      );
    }
    return SizedBox(
      width: width,
      height: width * _effectiveAspectRatio,
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.broken_image_outlined,
              size: 36,
              color: Colors.grey,
            ),
            Text(
              widget.offline
                  ? 'Ảnh chưa có trong package Offline'
                  : 'Không thể tải ảnh',
              style: const TextStyle(color: Colors.grey),
            ),
            if (!widget.offline)
              TextButton(
                onPressed: () {
                  setState(() {
                    _notifiedFinished = false;
                  });
                },
                child: const Text('Thử tải lại'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildImageContent() {
    if (!widget.shouldLoad) {
      return _placeholder();
    }
    if (!widget.offline) {
      return SequentialChapterImage(
        imageUrl: widget.imageUrl,
        shouldLoad: true,
        width: widget.width,
        aspectRatio: widget.aspectRatio,
        onLoadFinished: widget.onLoadFinished,
        onDimensionsLoaded: _onDimensionsLoaded,
      );
    }
    if (!_localLoadStarted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _loadLocalFile();
        }
      });
    }
    if (_loadingLocalFile || !_localLoadStarted) {
      return _placeholder();
    }
    final file = _localFile;
    if (file == null) {
      return _errorWidget();
    }
    return Image.file(
      file,
      width: widget.width,
      fit: BoxFit.fitWidth,
      errorBuilder: (_, __, ___) => _errorWidget(),
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (frame != null || wasSynchronouslyLoaded) {
          _notifyFinished();
        }
        return child;
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final image = _buildImageContent();
    // Chế độ cuộn: giữ nguyên cách hiển thị ảnh theo chiều rộng.
    if (!widget.pageMode) {
      return image;
    }
    // Ở zoom gốc, giữ hành vi fit ảnh vào khung trang như trước.
    if (widget.fitToPage) {
      return SizedBox(
        width: widget.width,
        height: widget.pageHeight,
        child: Center(
          child: ClipRect(
            child: FittedBox(
              fit: BoxFit.contain,
              alignment: Alignment.center,
              child: SizedBox(width: widget.width, child: image),
            ),
          ),
        ),
      );
    }
    // Khi zoom > 100%, tuyệt đối không dùng FittedBox/contain vì chúng sẽ
    // thu ảnh trở lại vừa khung. Cho ảnh giữ nguyên kích thước theo widget.width
    // và chỉ cắt phần nằm ngoài viewport; người đọc pan bằng thanh cuộn ngang.
    return SizedBox(
      width: widget.width,
      height: widget.pageHeight,
      child: ClipRect(
        child: Align(
          alignment: Alignment.center,
          child: OverflowBox(
            alignment: Alignment.center,
            minWidth: widget.width,
            maxWidth: widget.width,
            minHeight: 0,
            maxHeight: double.infinity,
            child: SizedBox(width: widget.width, child: image),
          ),
        ),
      ),
    );
  }
}


/// Dialog nhập số trang tự quản lý vòng đời của controller và focus node.
/// Khi đóng dialog, Flutter dispose widget trước khi giải phóng các tài nguyên này.
class _PageJumpDialog extends StatefulWidget {
  const _PageJumpDialog({
    required this.initialPage,
    required this.totalPages,
  });

  final int initialPage;
  final int totalPages;

  @override
  State<_PageJumpDialog> createState() => _PageJumpDialogState();
}

class _PageJumpDialogState extends State<_PageJumpDialog> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: widget.initialPage.toString(),
    );
    _focusNode = FocusNode(debugLabel: 'page-jump-input');
  }

  String? _getErrorText() {
    final value = _controller.text.trim();
    if (value.isEmpty) return 'Vui lòng nhập số trang';

    final page = int.tryParse(value);
    if (page == null) return 'Số trang không hợp lệ';
    if (page < 1 || page > widget.totalPages) {
      return 'Trang phải từ 1 đến ${widget.totalPages}';
    }
    return null;
  }

  void _submit() {
    final page = int.tryParse(_controller.text.trim());
    if (page == null || page < 1 || page > widget.totalPages) {
      setState(() {});
      return;
    }

    // Không gọi unfocus thủ công. Route dialog sẽ xử lý focus khi pop.
    Navigator.of(context).pop(page);
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Nhảy tới trang'),
      content: SizedBox(
        width: 360,
        child: TextField(
          controller: _controller,
          focusNode: _focusNode,
          autofocus: true,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.done,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(
            labelText: 'Số trang (1 - ${widget.totalPages})',
            border: const OutlineInputBorder(),
            errorText: _getErrorText(),
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _submit(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Hủy'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Đồng ý'),
        ),
      ],
    );
  }
}

