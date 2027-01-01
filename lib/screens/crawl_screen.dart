import 'dart:async';
import 'dart:convert';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../models/metadata_provider.dart';
import '../services/crawl_service.dart';
import '../widget/language_flag.dart';

class CrawlScreen extends StatefulWidget {
  final int userId;

  const CrawlScreen({super.key, required this.userId});

  @override
  State<CrawlScreen> createState() => _CrawlScreenState();
}

class _CrawlScreenState extends State<CrawlScreen> with TickerProviderStateMixin {
  final TextEditingController searchController = TextEditingController();
  final TextEditingController chapterRangeController = TextEditingController();

  final CrawlService crawlService = CrawlService();

  Map<String, dynamic>? data;

  // NEW: Separate storage for Comick metadata and source info
  Map<String, dynamic>? comickMetadata;
  Map<String, dynamic>? sourceInfo;

  List<Map<String, dynamic>> searchResults = [];
  List<Map<String, dynamic>> websites = [];

  String selectedChapterType = 'man';
  String? selectedWebsite;

  // Search pagination state
  String? _searchCursor;
  int _searchCurrentPage = 1;
  int _searchTotalPages = 1;
  int _searchTotalResults = 0;
  bool _searchHasNextPage = false;
  bool _searchLoadingMore = false;

  List<Map<String, dynamic>> get websitesForSelectedType {
    return websites.where((website) {
      return website['chapterType']?.toString().toLowerCase() ==
          selectedChapterType;
    }).toList();
  }

  int? _selectedStoryId;

  bool _createNewStory = true;
  bool loading = false;
  bool searching = false;
  bool importing = false;
  bool loadingWebsites = false;
  bool _hasSearched = false;

  /// Lọc chapter theo ngôn ngữ: null = tất cả, "en", "vi", ...
  String? _languageFilter;

  // Animation cho slide header (source <-> comick)
  late final AnimationController _slideController;
  late final Animation<double> _slideAnimation;

  @override
  void initState() {
    super.initState();
    loadWebsites();

    _slideController = AnimationController(
      duration: const Duration(milliseconds: 300),
      vsync: this,
    );
    _slideAnimation = CurvedAnimation(
      parent: _slideController,
      curve: Curves.easeInOut,
    );
  }

  @override
  void dispose() {
    searchController.dispose();
    chapterRangeController.dispose();
    _slideController.dispose();
    super.dispose();
  }

  // =========================================================
  // HELPERS
  // =========================================================

  int _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  bool _isCrawled(Map chapter) {
    return chapter['crawled'] == true ||
        chapter['crawled']?.toString().toLowerCase() == 'true' ||
        chapter['isCrawled'] == true ||
        chapter['isCrawled']?.toString().toLowerCase() == 'true';
  }

  bool _isTaskDone(String message) {
    final lower = message.toLowerCase();

    return message.contains('Hoàn thành') ||
        message.contains('Lỗi') ||
        lower.contains('hủy') ||
        lower.contains('huỷ');
  }

  List<dynamic> get chapters {
    return data?['chapters'] as List? ?? [];
  }

  /// Chapters sau khi áp dụng bộ lọc ngôn ngữ (nếu có).
  List<Map<String, dynamic>> get _filteredChapters {
    if (_languageFilter == null || _languageFilter!.isEmpty) {
      return chapters.cast<Map<String, dynamic>>().toList();
    }
    return chapters
        .whereType<Map<String, dynamic>>()
        .where((chapter) {
      final lang = chapter['language']?.toString();
      return lang == _languageFilter;
    })
        .toList();
  }

  List<Map<String, dynamic>> get selectedChapters {
    return _filteredChapters
        .where((chapter) {
      final map = chapter as Map;
      return !_isCrawled(map) && map['choosen'] == true;
    })
        .map<Map<String, dynamic>>((chapter) {
      return Map<String, dynamic>.from(chapter as Map);
    })
        .toList();
  }

  String _getWebsiteReferer(String? url) {
    if (url == null || url.trim().isEmpty) {
      return 'https://www.mangahere.cc/';
    }

    final uri = Uri.tryParse(url.trim());

    if (uri == null ||
        !uri.hasAuthority ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      return 'https://www.mangahere.cc/';
    }

    return '${uri.scheme}://${uri.authority}/';
  }

  Map<String, String> _imageHeaders(String? storyUrl) {
    return {
      'Referer': _getWebsiteReferer(storyUrl),
      'User-Agent':
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
          'AppleWebKit/537.36 (KHTML, like Gecko) '
          'Chrome/146.0.0.0 Safari/537.36',
    };
  }

  String _getResultUrl(Map<String, dynamic> result) {
    return result['url']?.toString().trim() ??
        result['storyUrl']?.toString().trim() ??
        '';
  }

  int? _readStoryId(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '');
  }

  Map<String, List<String>> _parseAllTitlesByLocale(dynamic value) {
    final result = <String, List<String>>{};
    if (value == null) return result;
    if (value is Map) {
      value.forEach((k, v) {
        final locale = k.toString();
        if (v is List) {
          result[locale] = v.whereType<String>().toList();
        } else if (v is String) {
          result[locale] = [v];
        }
      });
    }
    if (value is String) {
      if (value.isEmpty) return result;
      try {
        final decoded = jsonDecode(value);
        if (decoded is Map) {
          decoded.forEach((k, v) {
            final locale = k.toString();
            if (v is List) {
              result[locale] = v.whereType<String>().toList();
            } else if (v is String) {
              result[locale] = [v];
            }
          });
        }
      } catch (_) {}
    }
    return result;
  }

  String _localeLabel(String locale) {
    switch (locale) {
      case 'vi':
        return 'Tên (vi)';
      case 'en':
        return 'Tên (en)';
      case 'ja':
        return 'Tên (ja)';
      case 'ja-ro':
        return 'Tên (ja-ro)';
      case 'zh':
        return 'Tên (zh)';
      case 'zh-ro':
        return 'Tên (zh-ro)';
      case 'ko':
        return 'Tên (ko)';
      default:
        return 'Tên ($locale)';
    }
  }

  // =========================================================
  // CHAPTER RANGE SELECTION
  // =========================================================

  /// Phân tích khoảng theo số thứ tự trong danh sách.
  ///
  /// Ví dụ:
  /// 1-20
  /// 1-20,30-50
  /// 1-10,15,20-25
  /// 30-10
  ///
  /// Không đọc số chương từ title hoặc chapterNumber.
  /// Số thứ tự được xác định bằng vị trí trong danh sách,
  /// bắt đầu từ 1.
  ///
  /// Dấu phẩy và dấu chấm phẩy đều được hỗ trợ.
  List<(int, int)>? _parseChapterRanges(String input) {
    final text = input.trim();

    if (text.isEmpty) return null;

    final parts = text.split(RegExp(r'[,;，；]'));
    final ranges = <(int, int)>[];

    for (final rawPart in parts) {
      final part = rawPart.trim();

      if (part.isEmpty) {
        throw FormatException(
          'Có khoảng chương bị bỏ trống. '
              'Ví dụ hợp lệ: 1-20,30-50',
        );
      }

      final match = RegExp(r'^(\d+)\s*(?:-\s*(\d+))?$').firstMatch(part);

      if (match == null) {
        throw FormatException(
          'Khoảng "$part" không hợp lệ. '
              'Ví dụ: 1-20,30-50,60',
        );
      }

      final start = int.parse(match.group(1)!);
      final end = match.group(2) == null ? start : int.parse(match.group(2)!);

      if (start < 1 || end < 1) {
        throw FormatException('Số thứ tự chương phải bắt đầu từ 1: "$part"');
      }

      ranges.add((start <= end ? start : end, start <= end ? end : start));
    }

    return ranges.isEmpty ? null : ranges;
  }

  /// Áp dụng khoảng theo vị trí của chương trong danh sách.
  ///
  /// Chương đã crawl luôn bị bỏ chọn.
  void applyChapterRanges() {
    if (data == null) return;

    try {
      final ranges = _parseChapterRanges(chapterRangeController.text);

      if (ranges == null) {
        _showSnackBar('Vui lòng nhập khoảng chương, ví dụ: 1-20,30-50');
        return;
      }

      int selectedCount = 0;
      int crawledCount = 0;

      setState(() {
        for (int i = 0; i < chapters.length; i++) {
          final chapter = chapters[i] as Map;
          final chapterOrder = i + 1;

          if (_isCrawled(chapter)) {
            chapter['choosen'] = false;
            crawledCount++;
            continue;
          }

          final matched = ranges.any(
                (range) => chapterOrder >= range.$1 && chapterOrder <= range.$2,
          );

          chapter['choosen'] = matched;

          if (matched) {
            selectedCount++;
          }
        }
      });

      var message = 'Đã chọn $selectedCount chương theo số thứ tự';

      if (crawledCount > 0) {
        message += ', bỏ qua $crawledCount chương đã crawl';
      }

      _showSnackBar(message);
    } on FormatException catch (e) {
      _showSnackBar(e.message);
    } catch (e) {
      _showSnackBar('Lỗi xử lý khoảng chương: $e');
    }
  }

  void _clearChapterRanges() {
    chapterRangeController.clear();

    if (mounted) {
      setState(() {});
    }
  }

  // =========================================================
  // CHAPTER TYPE
  // =========================================================

  void _changeChapterType(String chapterType) {
    final normalizedType = chapterType.toLowerCase();

    if (normalizedType != 'man' && normalizedType != 'wn') {
      return;
    }

    if (normalizedType == selectedChapterType) {
      return;
    }

    final availableWebsites = websites.where((website) {
      return website['chapterType']?.toString().toLowerCase() == normalizedType;
    }).toList();

    setState(() {
      selectedChapterType = normalizedType;
      selectedWebsite = availableWebsites.isNotEmpty
          ? availableWebsites.first['name']?.toString()
          : null;

      searchResults = [];
      data = null;
      _selectedStoryId = null;
      _createNewStory = true;
      chapterRangeController.clear();
    });
  }

  // =========================================================
  // LOAD WEBSITES
  // =========================================================

  Future<void> loadWebsites() async {
    setState(() {
      loadingWebsites = true;
    });

    try {
      final results = await crawlService.getSupportedWebsites();

      if (!mounted) return;

      setState(() {
        websites = results;

        final availableWebsites = websitesForSelectedType;
        final selectedWebsiteExists = availableWebsites.any(
              (website) => website['name']?.toString() == selectedWebsite,
        );

        if (!selectedWebsiteExists) {
          selectedWebsite = availableWebsites.isNotEmpty
              ? availableWebsites.first['name']?.toString()
              : null;
        }
      });

      if (websites.isEmpty) {
        _showSnackBar('Backend chưa đăng ký website cào nào');
      } else if (websitesForSelectedType.isEmpty) {
        _showSnackBar(
          'Backend chưa đăng ký crawler loại ${selectedChapterType.toUpperCase()}',
        );
      }
    } catch (e) {
      if (!mounted) return;
      _showSnackBar('Lỗi tải danh sách website');
    } finally {
      if (mounted) {
        setState(() {
          loadingWebsites = false;
        });
      }
    }
  }

  // =========================================================
  // SEARCH
  // =========================================================

  Future<void> searchStories() async {
    final keyword = searchController.text.trim();
    final website = selectedWebsite;

    if (website == null || website.isEmpty) {
      _showSnackBar('Vui lòng chọn website');
      return;
    }

    if (keyword.isEmpty) {
      _showSnackBar('Vui lòng nhập tên truyện');
      return;
    }

    if (searching) return;

    FocusScope.of(context).unfocus();

    setState(() {
      searching = true;
      searchResults = [];
      data = null;
      _selectedStoryId = null;
      _createNewStory = true;
      chapterRangeController.clear();
      _hasSearched = true;
      // Reset pagination state
      _searchCursor = null;
      _searchCurrentPage = 1;
      _searchTotalPages = 1;
      _searchTotalResults = 0;
      _searchHasNextPage = false;
    });

    try {
      final response = await crawlService.searchStoriesPage(
        website,
        keyword,
        limit: 20,
      );

      if (!mounted) return;

      final results = (response['results'] as List? ?? [])
          .whereType<Map<String, dynamic>>()
          .toList();

      setState(() {
        searchResults = results;
        _searchCursor = response['nextCursor']?.toString();
        _searchCurrentPage = response['currentPage'] as int? ?? 1;
        _searchTotalPages = response['totalPages'] as int? ?? 1;
        _searchTotalResults = response['totalResults'] as int? ?? 0;
        _searchHasNextPage = response['hasNextPage'] as bool? ?? false;
      });
    } catch (e) {
      if (!mounted) return;
      _showSnackBar('Lỗi tìm truyện');
    } finally {
      if (mounted) {
        setState(() {
          searching = false;
        });
      }
    }
  }

  Future<void> loadMoreSearchResults() async {
    final keyword = searchController.text.trim();
    final website = selectedWebsite;

    if (website == null || website.isEmpty) return;
    if (keyword.isEmpty) return;
    if (_searchLoadingMore) return;
    if (!_searchHasNextPage) return;
    if (_searchCursor == null || _searchCursor!.isEmpty) return;

    setState(() {
      _searchLoadingMore = true;
    });

    try {
      final response = await crawlService.searchStoriesPage(
        website,
        keyword,
        limit: 20,
        cursor: _searchCursor,
      );

      if (!mounted) return;

      final newResults = (response['results'] as List? ?? [])
          .whereType<Map<String, dynamic>>()
          .toList();

      setState(() {
        searchResults.addAll(newResults);
        _searchCursor = response['nextCursor']?.toString();
        _searchCurrentPage =
            response['currentPage'] as int? ?? _searchCurrentPage + 1;
        _searchTotalPages = response['totalPages'] as int? ?? _searchTotalPages;
        _searchTotalResults =
            response['totalResults'] as int? ?? _searchTotalResults;
        _searchHasNextPage = response['hasNextPage'] as bool? ?? false;
        _searchLoadingMore = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _searchLoadingMore = false;
      });
      _showSnackBar('Lỗi tải thêm kết quả');
    }
  }

  // =========================================================
  // SELECT SEARCH RESULT
  // =========================================================

  Future<void> selectSearchResult(Map<String, dynamic> result) async {
    final url = _getResultUrl(result);

    if (url.isEmpty) {
      print('[CrawlScreen][selectSearchResult] Khong co URL truyen');
      _showSnackBar('Khong co URL truyen');
      return;
    }

    print(
      '[CrawlScreen][selectSearchResult] url=$url title=${result['title']}',
    );

    if (loading) return;

    FocusScope.of(context).unfocus();

    setState(() {
      loading = true;
      data = null;
      comickMetadata = null;
      sourceInfo = null;
      _slideController.reset();
      _selectedStoryId = null;
      _createNewStory = true;
      chapterRangeController.clear();
    });

    try {
      final resultTitle = result['title']?.toString().trim() ?? '';

      // SONG SONG: Crawl source (chapters + source title/cover) + Search Comick metadata
      print('[CrawlScreen][selectSearchResult] Bat dau song song crawl source + search Comick');

      final crawlFuture = crawlService.crawlStory(url);
      final metadataFuture = crawlService.searchMetadata(
        title: resultTitle,
        alternativeTitles: [],
      );

      // Đợi cả hai hoàn thành
      final results = await Future.wait([
        crawlFuture,
        metadataFuture,
      ]);

      if (!mounted) return;

      final sourceData = results[0] as Map<String, dynamic>;
      final metadataResult = results[1] as Map<String, dynamic>;

      // DEBUG: log full sourceData từ backend
      print('[CrawlScreen][selectSearchResult] Full sourceData: $sourceData');

      // Lưu source info (tên + cover từ source)
      final sourceTitle = sourceData['title']?.toString().trim() ?? resultTitle;
      final sourceCover = sourceData['cover']?.toString().trim() ??
          sourceData['coverUrl']?.toString().trim() ?? '';
      final sourceAuthor = sourceData['author']?.toString().trim() ?? '';
      final sourceDescription = sourceData['description']?.toString().trim() ?? '';

      setState(() {
        sourceInfo = {
          'title': sourceTitle,
          'cover': sourceCover,
          'author': sourceAuthor,
          'description': sourceDescription,
          'url': url,
        };
      });

      print(
        '[CrawlScreen][selectSearchResult] Source: title="$sourceTitle" cover="${sourceCover.isNotEmpty ? 'yes' : 'no'}"',
      );

      // Xử lý Comick metadata
      final status = metadataResult['status']?.toString() ?? '';
      print(
        '[CrawlScreen][selectSearchResult] Comick status=$status provider=${metadataResult['metadataProvider']} metadataId=${metadataResult['metadataId']} resultsCount=${(metadataResult['results'] as List?)?.length ?? 0}',
      );

      if (status == 'DIRECT_MATCH') {
        final provider = MetadataProviderDisplay.fromValue(
          metadataResult['metadataProvider']?.toString() ??
              metadataResult['provider']?.toString(),
        );
        final metadataId =
            metadataResult['metadataId']?.toString() ??
                metadataResult['providerId']?.toString();
        final metadataInfo = metadataResult['metadataInfo'];

        if (provider != null &&
            metadataId != null &&
            metadataId.isNotEmpty &&
            metadataInfo is Map) {

          // Lưu Comick metadata
          setState(() {
            comickMetadata = Map<String, dynamic>.from(metadataInfo);
            comickMetadata!['provider'] = provider.value;
            comickMetadata!['metadataId'] = metadataId;
          });

          print('[CrawlScreen][selectSearchResult] Comick DIRECT_MATCH: ${comickMetadata!['title']}');

          // Fetch chapters với Comick metadata + source info
          await _fetchChaptersWithSource(
            url,
            sourceData: sourceData,
            metadataProvider: provider,
            metadataId: metadataId,
            metadataInfo: Map<String, dynamic>.from(metadataInfo),
          );
          if (!mounted) return;
          return;
        }
      } else if (status == 'MULTIPLE_RESULTS') {
        print(
          '[CrawlScreen][selectSearchResult] Comick MULTIPLE_RESULTS -> hien thi danh sach de nguoi dung chon',
        );
        // Có thể hiển thị dialog chọn, hiện tại bỏ qua
      } else if (status == 'NOT_FOUND') {
        print('[CrawlScreen][selectSearchResult] Comick NOT_FOUND -> chi dung source info');
      }

      // Không có Comick metadata hợp lệ -> chỉ dùng source info
      await _fetchChaptersWithSource(
        url,
        sourceData: sourceData,
      );
    } catch (e) {
      if (!mounted) return;
      print('[CrawlScreen][selectSearchResult] Loi: $e');
      _showSnackBar('Lỗi tìm: $e');

      // Fallback: crawl source để lấy chapters
      try {
        final sourceData = await crawlService.crawlStory(url);
        if (!mounted) return;

        print('[CrawlScreen][selectSearchResult][fallback] sourceData: $sourceData');

        setState(() {
          sourceInfo = {
            'title': sourceData['title']?.toString().trim() ?? '',
            'cover': sourceData['cover']?.toString().trim() ??
                sourceData['coverUrl']?.toString().trim() ?? '',
            'author': sourceData['author']?.toString().trim() ?? '',
            'description': sourceData['description']?.toString().trim() ?? '',
            'url': url,
          };
        });

        print(
          '[CrawlScreen][selectSearchResult][fallback] sourceInfo set: title="${sourceInfo!['title']}" cover="${sourceInfo!['cover'].isNotEmpty ? 'yes' : 'no'}"',
        );

        await _fetchChaptersWithSource(url, sourceData: sourceData);
      } catch (e2) {
        if (!mounted) return;
        _showSnackBar('Lỗi crawl source: $e2');
      }
    } finally {
      if (mounted) {
        setState(() {
          loading = false;
        });
      }
    }
  }

  /// Fetch chapters using source data, keeping Comick metadata separate
  /// KHÔNG gộp/ghi đè Comick data vào source data
  Future<void> _fetchChaptersWithSource(
      String url, {
        required Map<String, dynamic> sourceData,
        MetadataProvider? metadataProvider,
        String? metadataId,
        Map<String, dynamic>? metadataInfo,
      }) async {
    print(
      '[CrawlScreen][_fetchChaptersWithSource] bat dau url=$url sourceTitle=${sourceData['title']} hasMetadata=${metadataInfo != null}',
    );
    try {
      Map<String, dynamic> normalizedData = Map<String, dynamic>.from(sourceData);

      normalizedData['url'] ??= url;
      final rawCover = normalizedData['cover']?.toString().trim();
      if (rawCover == null || rawCover.isEmpty) {
        normalizedData['cover'] =
            normalizedData['coverUrl']?.toString().trim() ?? '';
      }

      // Chuẩn bị chapters
      normalizedData['chapters'] = (normalizedData['chapters'] as List? ?? [])
          .map((rawChapter) {
        final chapter = Map<String, dynamic>.from(rawChapter as Map);
        final isCrawled = _isCrawled(chapter);
        chapter['crawled'] = isCrawled;
        chapter['choosen'] = !isCrawled;
        return chapter;
      })
          .toList();

      final initialStoryId = _readStoryId(normalizedData['selectedStoryId']);

      // CHỈ thêm metadataId/provider vào payload import
      // KHÔNG gộp title/cover/author/description từ Comick vào normalizedData
      if (metadataInfo != null) {
        normalizedData['metadataProvider'] = metadataProvider?.value ?? '';
        normalizedData['metadataId'] = metadataId ?? '';
        normalizedData['metadataInfo'] = Map<String, dynamic>.from(metadataInfo);

      }

      if (!mounted) return;
      setState(() {
        data = normalizedData;
        _selectedStoryId = initialStoryId;
        _createNewStory = initialStoryId == null;
      });
    } catch (e) {
      if (!mounted) return;
      print('[CrawlScreen][_fetchChaptersWithSource] Loi: $e');
      _showSnackBar('Lỗi lấy chương');
    }
  }

  /// Trich xuat tat ca ten khac tu thong tin website da crawl.
  List<String> _extractAlternativeNames(Map<String, dynamic> data) {
    final result = <String>{};
    final originalTitle = data['title']?.toString().trim().toLowerCase() ?? '';

    void addValue(dynamic value) {
      if (value is List) {
        for (final item in value) {
          addValue(item);
        }
        return;
      }
      final text = value?.toString().trim() ?? '';
      if (text.isEmpty) return;
      for (final part in text.split(RegExp(r'\s*[|;\n]\s*'))) {
        final alias = part.trim();
        if (alias.isEmpty) continue;
        if (alias.toLowerCase() == originalTitle) continue;
        result.add(alias);
      }
    }

    final information = data['information'];
    if (information is List) {
      for (final item in information) {
        if (item is! Map) continue;
        final label = item['label']?.toString().trim() ?? '';
        if (_isAlternativeLabel(label)) {
          addValue(item['value']);
        }
      }
    }

    for (final key in const [
      'alternativeTitles',
      'alternativeNames',
      'otherNames',
      'synonyms',
    ]) {
      addValue(data[key]);
    }

    return result.toList();
  }

  bool _isAlternativeLabel(String label) {
    final lower = label.toLowerCase().trim();
    return lower.contains('alternative') ||
        lower.contains('other name') ||
        lower.contains('othername') ||
        lower.contains('synonym') ||
        lower == 'aka' ||
        lower.contains('also known as') ||
        lower.contains('tên khác') ||
        lower.contains('ten khac');
  }

  void backToSearch() {
    setState(() {
      data = null;
      comickMetadata = null;
      sourceInfo = null;
      searchResults = [];
      _selectedStoryId = null;
      _createNewStory = true;
      chapterRangeController.clear();
    });
  }

  // =========================================================
  // HEALTH CHECK DIALOG
  // =========================================================

  Future<void> _showHealthCheckDialog() async {
    Map<String, dynamic> healthResult;
    try {
      healthResult = await crawlService.healthCheck();
    } catch (e) {
      if (!mounted) return;
      _showSnackBar('Lỗi kiểm tra sức khỏe');
      return;
    }

    final crawlers = (healthResult['crawlers'] as List? ?? [])
        .whereType<Map<String, dynamic>>()
        .toList();

    if (!mounted) return;

    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Heo chếch (Health check)'),
              content: SizedBox(
                width: double.maxFinite,
                child: crawlers.isEmpty
                    ? const Center(child: Text('Không có crawler nào'))
                    : ListView.builder(
                  shrinkWrap: true,
                  itemCount: crawlers.length,
                  itemBuilder: (_, index) {
                    final c = crawlers[index];
                    final website = c['website']?.toString() ?? '';
                    final status = c['status'];
                    final isOk = status == 200;
                    final is403 = status == 403;

                    final Color codeColor = isOk
                        ? Colors.green[700]!
                        : (is403 ? Colors.red[700]! : Colors.grey[700]!);
                    final String codeText = isOk
                        ? 'OK (200)'
                        : (is403 ? 'Lỗi (403)' : 'Lỗi');

                    return Card(
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      child: ListTile(
                        title: Text(
                          website,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        trailing: Wrap(
                          spacing: 8,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: codeColor.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                codeText,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: codeColor,
                                ),
                              ),
                            ),
                            if (is403)
                              IconButton(
                                icon: const Icon(Icons.refresh, size: 18),
                                tooltip: 'Refresh cookie',
                                onPressed: () async {
                                  try {
                                    await crawlService
                                        .refreshCookie(website);
                                    final refreshed =
                                    await crawlService.healthCheck();
                                    final newCrawlers =
                                    (refreshed['crawlers']
                                    as List? ?? [])
                                        .whereType<
                                        Map<String, dynamic>
                                    >()
                                        .toList();
                                    if (!context.mounted) return;
                                    setDialogState(() {
                                      crawlers.clear();
                                      crawlers.addAll(newCrawlers);
                                    });
                                  } catch (e) {
                                    if (!context.mounted) return;
                                    ScaffoldMessenger.of(context)
                                        .showSnackBar(
                                      SnackBar(
                                          content:
                                          Text(
                                              'Lỗi refresh cookie')),
                                    );
                                  }
                                },
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              actions: [
                TextButton.icon(
                  onPressed: () async {
                    try {
                      final refreshed = await crawlService.healthCheck();
                      final newCrawlers =
                      (refreshed['crawlers'] as List? ?? [])
                          .whereType<Map<String, dynamic>>()
                          .toList();
                      if (!dialogContext.mounted) return;
                      setDialogState(() {
                        crawlers.clear();
                        crawlers.addAll(newCrawlers);
                      });
                    } catch (e) {
                      if (!dialogContext.mounted) return;
                      ScaffoldMessenger.of(dialogContext).showSnackBar(
                        SnackBar(content: Text('Lỗi refresh')),
                      );
                    }
                  },
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Refresh tất cả'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Đóng'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  // =========================================================
  // CHAPTER SELECTION
  // =========================================================

  void selectAll(bool value) {
    if (data == null) return;

    setState(() {
      for (final rawChapter in chapters) {
        final chapter = rawChapter as Map;

        if (_isCrawled(chapter)) {
          chapter['choosen'] = false;
        } else {
          chapter['choosen'] = value;
        }
      }
    });
  }

  void toggle(Map chapter, bool value) {
    if (_isCrawled(chapter)) return;

    final index = chapter['_index'];
    if (index != null && data != null) {
      final originals = data!['chapters'] as List?;
      if (originals != null &&
          index is int &&
          index >= 0 &&
          index < originals.length) {
        setState(() {
          originals[index]['choosen'] = value;
        });
        return;
      }
    }

    setState(() {
      chapter['choosen'] = value;
    });
  }

  // =========================================================
  // IMPORT
  // =========================================================

  Future<void> submit() async {
    if (data == null || selectedChapters.isEmpty) {
      _showSnackBar('Vui lòng chọn ít nhất 1 chương chưa crawl');
      return;
    }

    if (!_createNewStory && _selectedStoryId == null) {
      _showSnackBar('Vui lòng chọn truyện cần gộp hoặc tạo truyện mới');
      return;
    }

    if (importing) return;

    setState(() {
      importing = true;
    });

    try {
      final payload = Map<String, dynamic>.from(data!);

      // Chỉ giữ một cấu trúc metadata chuẩn để tránh gửi cùng một
      // metadata hai lần qua metadataInfo và mangaDexInfo.
      Map<String, dynamic>? metadataInfo;
      String? metadataProvider;
      String? metadataId;

      if (comickMetadata != null) {
        metadataInfo = Map<String, dynamic>.from(comickMetadata!);
        final provider = MetadataProviderDisplay.fromValue(
          metadataInfo['provider']?.toString() ??
              metadataInfo['metadataProvider']?.toString(),
        ) ?? MetadataProvider.comick;

        metadataProvider = provider.value;
        metadataId = (metadataInfo['metadataId'] ??
            metadataInfo['providerId'] ??
            metadataInfo['id'])
            ?.toString()
            .trim();
      } else {
        final rawMetadataInfo = payload['metadataInfo'] ?? payload['mangaDexInfo'];
        if (rawMetadataInfo is Map) {
          metadataInfo = Map<String, dynamic>.from(rawMetadataInfo);
          final provider = MetadataProviderDisplay.fromValue(
            payload['metadataProvider']?.toString() ??
                metadataInfo['metadataProvider']?.toString() ??
                metadataInfo['provider']?.toString(),
          ) ??
              (payload['mangaDexInfo'] != null
                  ? MetadataProvider.mangaDex
                  : null);

          metadataProvider = provider?.value;
          metadataId = (metadataInfo['metadataId'] ??
              metadataInfo['providerId'] ??
              metadataInfo['mangaDexId'] ??
              metadataInfo['id'] ??
              payload['metadataId'] ??
              payload['mangaDexId'])
              ?.toString()
              .trim();
        }
      }

      // Xóa các alias cũ, sau đó chỉ thêm metadata đúng một lần.
      payload.remove('metadataInfo');
      payload.remove('metadataProvider');
      payload.remove('metadataId');
      payload.remove('mangaDexInfo');
      payload.remove('mangaDexId');

      if (metadataInfo != null &&
          metadataProvider != null &&
          metadataProvider.isNotEmpty &&
          metadataId != null &&
          metadataId.isNotEmpty &&
          metadataId.toLowerCase() != 'null') {
        metadataInfo.remove('metadataProvider');
        metadataInfo.remove('mangaDexId');
        metadataInfo.remove('providerId');
        metadataInfo.remove('metadataId');

        payload['metadataProvider'] = metadataProvider;
        payload['metadataId'] = metadataId;
        payload['metadataInfo'] = metadataInfo;
      }

      // Story giữ dữ liệu riêng của website nguồn; Metadata không ghi đè Story.
      if (sourceInfo != null) {
        final srcTitle = sourceInfo!['title']?.toString().trim() ?? '';
        final srcCover = sourceInfo!['cover']?.toString().trim() ?? '';
        final srcAuthor = sourceInfo!['author']?.toString().trim() ?? '';
        final srcDescription =
            sourceInfo!['description']?.toString().trim() ?? '';
        final srcUrl = sourceInfo!['url']?.toString().trim() ?? '';

        if (srcTitle.isNotEmpty) payload['title'] = srcTitle;
        if (srcCover.isNotEmpty) {
          payload['cover'] = srcCover;
          payload['coverUrl'] = srcCover;
        }
        if (srcAuthor.isNotEmpty) payload['author'] = srcAuthor;
        if (srcDescription.isNotEmpty) {
          payload['description'] = srcDescription;
        }
        if (srcUrl.isNotEmpty) payload['sourceUrl'] = srcUrl;
      }

      payload['chapters'] = selectedChapters;
      payload['selectedStoryId'] = _createNewStory ? null : _selectedStoryId;

      debugPrint(
        '[CrawlScreen][Import] metadataProvider=${payload['metadataProvider']} '
            'metadataId=${payload['metadataId']} '
            'hasMetadata=${payload['metadataInfo'] != null} '
            'hasSourceInfo=${sourceInfo != null}',
      );

      final res = await crawlService.importStory(payload, widget.userId);
      final taskId = res['taskId']?.toString();

      if (taskId == null || taskId.isEmpty || taskId == 'null') {
        _showSnackBar('Không nhận được taskId từ server');
        return;
      }

      if (!mounted) return;
      _showProgressSheet(taskId);
    } catch (e) {
      if (mounted) {
        _showSnackBar('Lỗi import: $e');
      }
    } finally {
      if (mounted) {
        setState(() {
          importing = false;
        });
      }
    }
  }

  // =========================================================
  // SNACKBAR
  // =========================================================

  void _showSnackBar(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  // =========================================================
  // TASK LIST
  // =========================================================

  void _showAllTasksSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return SizedBox(
          height: MediaQuery.of(sheetContext).size.height * 0.75,
          child: _AllTasksSheetContent(
            crawlService: crawlService,
            asInt: _asInt,
            isTaskDone: _isTaskDone,
          ),
        );
      },
    );
  }

  // =========================================================
  // PROGRESS
  // =========================================================

  void _showProgressSheet(String taskId) {
    showModalBottomSheet<void>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return _ProgressSheetContent(
          taskId: taskId,
          crawlService: crawlService,
          onCancel: () async {
            try {
              await crawlService.cancelTask(taskId);

              if (!sheetContext.mounted) return;

              Navigator.pop(sheetContext);
              _showSnackBar('Đã gửi yêu cầu dừng.');
            } catch (e) {
              _showSnackBar('Lỗi hủy task');
            }
          },
          onClose: () {
            if (sheetContext.mounted) {
              Navigator.pop(sheetContext);
            }
          },
        );
      },
    );
  }

  // =========================================================
  // SEARCH RESULTS
  // =========================================================

  Widget _buildSearchResults() {
    if (searching || loadingWebsites) {
      return const Expanded(child: Center(child: CircularProgressIndicator()));
    }

    if (websites.isEmpty) {
      return const Expanded(
        child: Center(child: Text('Không có website được hỗ trợ')),
      );
    }

    if (websitesForSelectedType.isEmpty) {
      return Expanded(
        child: Center(
          child: Text(
            'Không có crawler loại ${selectedChapterType.toUpperCase()}',
          ),
        ),
      );
    }

    if (searchResults.isEmpty) {
      return Expanded(
        child: Center(
          child: Text(
            _hasSearched ? 'Không tìm thấy truyện' : 'Nhập tên truyện để tìm kiếm',
          ),
        ),
      );
    }
    return Expanded(
      child: Column(
        children: [
          if (_searchTotalResults > 0)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Trang $_searchCurrentPage/$_searchTotalPages  •  $_searchTotalResults kết quả',
                    style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                  ),
                  if (_searchHasNextPage)
                    TextButton.icon(
                      onPressed: _searchLoadingMore
                          ? null
                          : loadMoreSearchResults,
                      icon: _searchLoadingMore
                          ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                          : const Icon(Icons.keyboard_arrow_down, size: 18),
                      label: Text(
                        _searchLoadingMore ? 'Đang tải...' : 'Tải thêm',
                      ),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.all(12),
              itemCount: searchResults.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final result = searchResults[index];

                final title = result['title']?.toString() ?? '';
                final cover = result['cover']?.toString() ?? '';
                final storyUrl = _getResultUrl(result);

                return Card(
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    contentPadding: const EdgeInsets.all(8),
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: cover.isNotEmpty
                          ? Image.network(
                        cover,
                        headers: _imageHeaders(storyUrl),
                        width: 60,
                        height: 85,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) {
                          return _searchCoverPlaceholder();
                        },
                      )
                          : _searchCoverPlaceholder(),
                    ),
                    title: Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(selectedWebsite ?? 'Chưa chọn website'),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: loading ? null : () => selectSearchResult(result),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _searchCoverPlaceholder() {
    return Container(
      width: 60,
      height: 85,
      color: Colors.grey[300],
      child: const Icon(Icons.image_not_supported, color: Colors.grey),
    );
  }

  // =========================================================
  // LỌC THEO NGÔN NGỮ
  // =========================================================

  /// Lấy danh sách ngôn ngữ có trong chapter hiện tại.
  List<String> _getAvailableLanguages() {
    final langs = <String>{};
    for (final chapter in chapters) {
      if (chapter is! Map) continue;
      final lang = chapter['language']?.toString();
      if (lang != null && lang.isNotEmpty) {
        langs.add(lang);
      }
    }
    return langs.toList()..sort();
  }

  Widget _buildLanguageFilter() {
    final langs = _getAvailableLanguages();
    if (langs.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.translate),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Lọc chương theo ngôn ngữ',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilterChip(
                    label: const Text('Tất cả'),
                    selected: _languageFilter == null,
                    onSelected: loading || importing
                        ? null
                        : (selected) {
                      setState(() {
                        _languageFilter = null;
                      });
                    },
                  ),
                  for (final lang in langs)
                    FilterChip(
                      label: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          languageFlagIcon(lang, size: 14),
                          const SizedBox(width: 6),
                          Text(languageLabel(lang)),
                        ],
                      ),
                      selected: _languageFilter == lang,
                      onSelected: loading || importing
                          ? null
                          : (selected) {
                        setState(() {
                          _languageFilter =
                          selected ? lang : null;
                        });
                      },
                    ),
                ],
              ),
              if (_languageFilter != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      languageFlagIcon(_languageFilter, size: 14),
                      const SizedBox(width: 6),
                      Text(
                        'Đang hiển thị: ${languageLabel(_languageFilter)}',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey[700],
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // =========================================================
  // CHAPTER RANGE UI
  // =========================================================

  Widget _buildChapterRangeSelector() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.filter_list),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Chọn chương theo khoảng',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: chapterRangeController,
                enabled: !importing,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) {
                  if (!importing && !loading) {
                    applyChapterRanges();
                  }
                },
                decoration: InputDecoration(
                  hintText: 'Ví dụ: 1-20,30-50,60',
                  helperText: 'Khoảng được tính theo số thứ tự trong danh sách',
                  prefixIcon: const Icon(Icons.format_list_numbered),
                  suffixIcon: IconButton(
                    tooltip: 'Xóa nội dung',
                    onPressed: importing ? null : _clearChapterRanges,
                    icon: const Icon(Icons.clear),
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: importing || loading ? null : applyChapterRanges,
                  icon: const Icon(Icons.checklist),
                  label: const Text('Áp dụng khoảng chương'),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Đã chọn ${selectedChapters.length}/${chapters.length} chương',
                style: TextStyle(color: Colors.grey[700], fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // =========================================================
  // BUILD
  // =========================================================

  @override
  Widget build(BuildContext context) {
    print(
      '[CrawlScreen][build] data null=${data == null} loading=$loading searching=$searching',
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Cào truyện'),
        actions: [
          IconButton(
            icon: const Icon(Icons.assignment_outlined),
            tooltip: 'Tiến độ cào',
            onPressed: _showAllTasksSheet,
          ),
          if (data != null)
            IconButton(
              icon: const Icon(Icons.search),
              tooltip: 'Tìm truyện khác',
              onPressed: loading ? null : backToSearch,
            ),
          IconButton(
            icon: const Icon(Icons.health_and_safety),
            tooltip: 'Kiểm tra sức khỏe crawler',
            onPressed: loading || importing ? null : _showHealthCheckDialog,
          ),
        ],
      ),
      floatingActionButton: data == null
          ? null
          : FloatingActionButton.extended(
        onPressed: importing ? null : submit,
        icon: importing
            ? const SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        )
            : const Icon(Icons.cloud_download),
        label: Text(
          importing
              ? 'Đang import...'
              : 'Import (${selectedChapters.length})',
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<String>(
                segments: const [
                  ButtonSegment<String>(value: 'man', label: Text('MAN')),
                  ButtonSegment<String>(value: 'wn', label: Text('WN')),
                ],
                selected: {selectedChapterType},
                onSelectionChanged:
                loadingWebsites || loading || searching || importing
                    ? null
                    : (selection) {
                  if (selection.isNotEmpty) {
                    _changeChapterType(selection.first);
                  }
                },
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: DropdownButtonFormField<String>(
              initialValue: selectedWebsite,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: 'Website cần cào',
                prefixIcon: const Icon(Icons.language),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              hint: const Text('Chọn website'),
              items: websitesForSelectedType.map((website) {
                final name = website['name']?.toString() ?? '';

                return DropdownMenuItem<String>(value: name, child: Text(name));
              }).toList(),
              onChanged: loadingWebsites || loading || importing
                  ? null
                  : (value) {
                setState(() {
                  selectedWebsite = value;
                  searchResults = [];
                  data = null;
                  _selectedStoryId = null;
                  _createNewStory = true;
                  chapterRangeController.clear();
                });
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              controller: searchController,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Nhập tên truyện',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.search),
                  onPressed:
                  searching ||
                      loadingWebsites ||
                      loading ||
                      importing ||
                      selectedWebsite == null
                      ? null
                      : searchStories,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onSubmitted: (_) {
                if (!searching &&
                    !loadingWebsites &&
                    !loading &&
                    !importing &&
                    selectedWebsite != null) {
                  searchStories();
                }
              },
            ),
          ),
          if (loading) const LinearProgressIndicator(),
          if (data == null) _buildSearchResults(),
          if (data != null)
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(bottom: 90),
                children: [
                  _buildStoryHeader(),
                  _buildInformation(),
                  _buildLanguageFilter(),
                  _buildChapterRangeSelector(),
                  _buildActionButtons(),
                  _buildChapterList(_filteredChapters),
                ],
              ),
            ),
        ],
      ),
    );
  }


  Widget _buildMalInfo() {
    // Metadata Comick chi dung de hien thi thong tin bo sung.
    // Tuyet doi khong dung cac gia tri nay de ghi de Story/source info.
    final metadataInfo = comickMetadata;
    if (metadataInfo == null) return const SizedBox.shrink();

    final authors = metadataInfo['authors']?.toString() ?? '';
    final type = metadataInfo['type']?.toString() ?? '';
    final status = metadataInfo['status']?.toString() ?? '';
    final genresRaw = metadataInfo['genres'];
    final genres = genresRaw is List
        ? genresRaw.whereType<String>().toList()
        : (genresRaw?.toString() ?? '')
        .split(',')
        .where((s) => s.trim().isNotEmpty)
        .toList();
    final provider = MetadataProviderDisplay.fromValue(
      metadataInfo['metadataProvider']?.toString() ??
          metadataInfo['provider']?.toString() ??
          metadataInfo['providerLabel']?.toString(),
    ) ??
        MetadataProvider.mangaDex;
    final providerLabel = provider.label;
    final metadataId = (metadataInfo['metadataId'] ??
        metadataInfo['providerId'] ??
        metadataInfo['mangaDexId'] ??
        metadataInfo['id'])
        ?.toString() ?? '';
    final allTitlesByLocale =
    _parseAllTitlesByLocale(metadataInfo['allTitles']);

    return Padding(
      // Card metadata cần thụt vào so với mép màn hình giống card tên/ảnh bìa.
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 14),
              const Divider(height: 1),
              if ((metadataInfo['japaneseTitle']?.toString() ?? '').isNotEmpty) ...[
                const SizedBox(height: 12),
                _buildMalMetadataRow(
                  icon: Icons.translate,
                  label: 'Japanese Title',
                  value: metadataInfo['japaneseTitle'].toString(),
                ),
              ],
              if (authors.isNotEmpty) ...[
                const SizedBox(height: 10),
                _buildMalMetadataRow(
                  icon: Icons.person_outline,
                  label: 'Authors',
                  value: authors,
                ),
              ],
              if (type.isNotEmpty || status.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (type.isNotEmpty)
                      _buildMalBadge(icon: Icons.category_outlined, text: type),
                    if (status.isNotEmpty)
                      _buildMalBadge(
                        icon: Icons.check_circle_outline,
                        text: status,
                        color: status.toLowerCase() == 'finished'
                            ? Colors.green
                            : null,
                      ),
                  ],
                ),
              ],
              if (genres.isNotEmpty) ...[
                const SizedBox(height: 14),
                _buildMalSectionTitle(
                  icon: Icons.local_offer_outlined,
                  title: 'Genres',
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 7,
                  runSpacing: 7,
                  children: genres.map((genre) {
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.secondaryContainer,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        genre,
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).colorScheme.onSecondaryContainer,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
              if (metadataId.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  '$providerLabel ID: $metadataId',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: Colors.grey[600]),
                ),
              ],
              if (allTitlesByLocale.isNotEmpty) ...[
                const SizedBox(height: 8),
                ExpansionTile(
                  initiallyExpanded: false,
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: EdgeInsets.zero,
                  title: _buildMalSectionTitle(
                    icon: Icons.title,
                    title: 'Tất cả tên',
                  ),
                  children: [
                    ...allTitlesByLocale.entries.expand((entry) {
                      final label = _localeLabel(entry.key);
                      return entry.value.map(
                            (value) => Padding(
                          padding: const EdgeInsets.only(left: 4, bottom: 4),
                          child: _buildMalMetadataRow(
                            icon: Icons.title,
                            label: label,
                            value: value,
                          ),
                        ),
                      );
                    }),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // =========================================================
  // STORY HEADER (WEBSITE FALLBACK)
  // =========================================================

  /// Hien thi thong tin Story tu website nguon va metadata bo sung trong cung mot card.
  /// Metadata chi mang tinh tham khao, khong thay the du lieu cua Story.
  /// Card phía trên chỉ chứa tên, ảnh bìa và mô tả.
  /// Card thông tin chi tiết của Metadata luôn được hiển thị riêng bên dưới.
  Widget _buildStoryHeader() {
    if (sourceInfo != null && comickMetadata != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildSlidingHeader(),
          _buildMalInfo(),
        ],
      );
    }

    if (sourceInfo != null) {
      return _buildSourceInfoCard();
    }

    if (comickMetadata != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: _buildComickCard(),
          ),
          _buildMalInfo(),
        ],
      );
    }

    return _buildSourceFallbackHeader();
  }
  Widget _buildSlidingHeader() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: AnimatedBuilder(
        animation: _slideController,
        builder: (context, child) {
          final showComick = _slideAnimation.value >= 0.5;
          final width = MediaQuery.of(context).size.width;

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Card tên, cover và mô tả.
              // Hai card trượt ngang để chuyển đổi giữa Source và Comick.
              ClipRect(
                child: Stack(
                  children: [
                    Transform.translate(
                      offset: Offset(-_slideAnimation.value * width, 0),
                      child: Opacity(
                        opacity: 1.0 - _slideAnimation.value,
                        child: IgnorePointer(
                          ignoring: showComick,
                          child: _buildSourceCard(),
                        ),
                      ),
                    ),
                    Transform.translate(
                      offset: Offset(
                        (1.0 - _slideAnimation.value) * width,
                        0,
                      ),
                      child: Opacity(
                        opacity: _slideAnimation.value,
                        child: IgnorePointer(
                          ignoring: !showComick,
                          child: _buildComickCard(),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Nút chuyển đổi nằm bên dưới card, không còn nổi đè nội dung.
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () {
                    if (_slideController.isAnimating) return;

                    if (showComick) {
                      _slideController.reverse();
                    } else {
                      _slideController.forward();
                    }
                  },
                  icon: Icon(
                    showComick
                        ? Icons.chevron_left
                        : Icons.chevron_right,
                    size: 18,
                  ),
                  label: Text(
                    showComick ? 'Source' : 'Comick',
                    style: const TextStyle(fontSize: 12),
                  ),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
  Widget _buildSourceCard() {
    if (sourceInfo == null) return const SizedBox.shrink();
    return _buildSourceInfoCard();
  }

  /// Card tóm tắt Metadata Comick: tên, cover và mô tả.
  /// Không đưa genres/authors/status vào đây vì chúng nằm ở card bên dưới.
  Widget _buildComickCard() {
    final metadata = comickMetadata;
    if (metadata == null) return const SizedBox.shrink();

    final title = (metadata['title'] ?? metadata['name'] ?? '')
        .toString()
        .trim();
    final cover = (metadata['cover'] ??
        metadata['coverUrl'] ??
        metadata['image'] ??
        metadata['thumbnail'] ??
        '')
        .toString()
        .trim();
    final description = (metadata['description'] ??
        metadata['desc'] ??
        metadata['synopsis'] ??
        '')
        .toString()
        .trim();

    return Card(
      clipBehavior: Clip.antiAlias,
      color: Colors.deepPurple[50],
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: cover.isNotEmpty
                  ? Image.network(
                cover,
                width: 90,
                height: 130,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => _storyCoverPlaceholder(),
              )
                  : _storyCoverPlaceholder(),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title.isEmpty ? 'Không có tiêu đề' : title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      height: 1.25,
                    ),
                  ),
                  if (description.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      description,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.grey[800],
                        height: 1.4,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSourceFallbackHeader() {
    final title = data?['title']?.toString().trim() ?? '';
    final coverFromData = data?['cover']?.toString().trim() ?? '';
    final coverFromUrl = data?['coverUrl']?.toString().trim() ?? '';
    final cover = coverFromData.isNotEmpty ? coverFromData : coverFromUrl;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: cover.isNotEmpty
                        ? Image.network(
                      cover,
                      headers: _imageHeaders(data?['url']),
                      width: 90,
                      height: 130,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) {
                        return _storyCoverPlaceholder();
                      },
                    )
                        : _storyCoverPlaceholder(),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      title.isEmpty ? 'Không có tiêu đề' : title,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                        height: 1.25,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSourceInfoCard() {
    if (sourceInfo == null) return const SizedBox.shrink();

    final String sourceTitle = sourceInfo!['title']?.toString().trim() ?? '';
    final String sourceCover = sourceInfo!['cover']?.toString().trim() ?? '';
    final String sourceAuthor = sourceInfo!['author']?.toString().trim() ?? '';
    final String sourceDescription =
        sourceInfo!['description']?.toString().trim() ?? '';
    final String srcUrl = sourceInfo!['url']?.toString().trim() ?? '';

    print(
      '[CrawlScreen][_buildSourceInfoCard] Reading: title="$sourceTitle" cover="${sourceCover.isNotEmpty ? 'yes' : 'no'}" author="$sourceAuthor"',
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Card(
        clipBehavior: Clip.antiAlias,
        color: Colors.blue[50],
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: sourceCover.isNotEmpty
                        ? Image.network(
                      sourceCover,
                      headers: _imageHeaders(srcUrl),
                      width: 90,
                      height: 130,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) =>
                          _storyCoverPlaceholder(),
                    )
                        : _storyCoverPlaceholder(),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          sourceTitle.isEmpty
                              ? 'Không có tiêu đề'
                              : sourceTitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            height: 1.25,
                          ),
                        ),
                        if (sourceAuthor.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            'Tác giả (source): $sourceAuthor',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.grey[600],
                            ),
                          ),
                        ],
                        if (sourceDescription.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text(
                            'Mô tả (source):',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Colors.grey[700],
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            sourceDescription,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: Colors.grey[800],
                              height: 1.4,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _storyCoverPlaceholder() {
    return Container(
      width: 90,
      height: 130,
      color: Colors.grey[300],
      child: const Icon(
        Icons.image_not_supported,
        color: Colors.grey,
        size: 30,
      ),
    );
  }

  Widget _buildMalMetadataRow({
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 17, color: Colors.grey[600]),
        const SizedBox(width: 8),
        SizedBox(
          width: 105,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: Colors.grey[600],
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              height: 1.35,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMalBadge({
    required IconData icon,
    required String text,
    Color? color,
  }) {
    final badgeColor = color ?? Colors.grey[700]!;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: badgeColor.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: badgeColor),
          const SizedBox(width: 5),
          Text(
            text,
            style: TextStyle(
              color: badgeColor,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMalSectionTitle({
    required IconData icon,
    required String title,
  }) {
    return Row(
      children: [
        Icon(icon, size: 16, color: Colors.grey[700]),
        const SizedBox(width: 6),
        Text(
          title,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
        ),
      ],
    );
  }

  // =========================================================
  // DESCRIPTION
  // =========================================================

  // =========================================================
  // INFORMATION
  // =========================================================

  String _formatMalValue(dynamic value) {
    if (value == null) return '';

    if (value is String) {
      return value.trim();
    }

    if (value is num || value is bool) {
      return value.toString();
    }

    if (value is List) {
      return value
          .map((item) => _formatMalValue(item))
          .where((item) => item.isNotEmpty)
          .join(', ');
    }

    if (value is Map) {
      return value.entries
          .map((entry) {
        final key = entry.key.toString().trim();
        final content = _formatMalValue(entry.value);

        if (key.isEmpty || content.isEmpty) return '';

        return '$key: $content';
      })
          .where((item) => item.isNotEmpty)
          .join('\n');
    }

    return value.toString();
  }

  Widget _buildInformation() {
    // Khi đã có metadata provider, không hiển thị thêm thông tin từ website source.
    if ((data?['metadataInfo'] ?? data?['mangaDexInfo']) != null) {
      return const SizedBox.shrink();
    }

    final rawWebsiteInfo = data?['information'];
    final Map<String, String> infoMap = {};

    if (rawWebsiteInfo is List) {
      for (final item in rawWebsiteInfo) {
        if (item is Map) {
          final label = item['label']?.toString().trim();
          final value = _formatMalValue(item['value']);
          if (label != null && label.isNotEmpty && value.isNotEmpty) {
            infoMap[label] = value;
          }
        }
      }
    } else if (rawWebsiteInfo is Map) {
      for (final entry in rawWebsiteInfo.entries) {
        final label = entry.key.toString().trim();
        final value = _formatMalValue(entry.value);
        if (label.isNotEmpty && value.isNotEmpty) {
          infoMap[label] = value;
        }
      }
    }

    final genres = infoMap['Genres'];

    // Tìm tác giả theo key chứa "author" (không phân biệt hoa thường).
    String? authors;
    for (final entry in infoMap.entries) {
      if (entry.key.toLowerCase().contains('author')) {
        authors = entry.value.trim();
        break;
      }
    }

    // TruyenGGVN dùng "Đang Cập Nhật" làm placeholder cho tác giả → bỏ qua.
    final showAuthors =
        authors != null &&
            authors.isNotEmpty &&
            authors.toLowerCase() != 'đang cập nhật';

    // Các label vô nghĩa, bỏ hoàn toàn (Views, Likes, Follows, Status).
    final skippedLabels = {'Views', 'Likes', 'Follows', 'Status'};

    // Các field đã được đưa ra ngoài (genre, author) thì không còn hiển thị trong dropdown.
    final remainingKeys = infoMap.keys
        .where(
          (k) =>
      !skippedLabels.contains(k) &&
          k != 'Genres' &&
          !k.toLowerCase().contains('author'),
    )
        .toList();

    if ((genres == null || genres.isEmpty) &&
        !showAuthors &&
        remainingKeys.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 16),
                _buildMalSectionTitle(
                  icon: Icons.info_outline,
                  title: 'Thông tin từ website',
                ),
                const SizedBox(height: 10),
                Text(
                  'Không có thông tin thêm từ website nguồn.',
                  style: TextStyle(
                    fontSize: 13,
                    color: Colors.grey[600],
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Genres hiển thị thành chip (giống MAL).
              if (genres != null && genres.isNotEmpty) ...[
                const SizedBox(height: 16),
                _buildMalSectionTitle(
                  icon: Icons.local_offer_outlined,
                  title: 'Thể loại',
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 7,
                  runSpacing: 7,
                  children: genres.split(RegExp(r'[,;，；]')).map((g) {
                    final trimmed = g.trim();
                    if (trimmed.isEmpty) return const SizedBox.shrink();
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.secondaryContainer,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        trimmed,
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(
                            context,
                          ).colorScheme.onSecondaryContainer,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],

              // Tác giả (bỏ qua nếu là "Đang Cập Nhật").
              if (showAuthors) ...[
                const SizedBox(height: 16),
                _buildMalSectionTitle(
                  icon: Icons.info_outline,
                  title: 'Thông tin từ website',
                ),
                const SizedBox(height: 10),
                _buildMalMetadataRow(
                  icon: Icons.person_outline,
                  label: 'Tác giả',
                  value: authors,
                ),
              ],

              // Các field còn lại giữ trong dropdown.
              if (remainingKeys.isNotEmpty) ...[
                const SizedBox(height: 16),
                Card(
                  elevation: 0,
                  child: ExpansionTile(
                    initiallyExpanded: false,
                    title: Text(
                      'Thông tin từ website (${remainingKeys.length})',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: Column(
                          children: remainingKeys.map<Widget>((label) {
                            return _buildInfoRow(label, infoMap[label]!);
                          }).toList(),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInfoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 105,
            child: Text(
              label,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(value)),
        ],
      ),
    );
  }

  // =========================================================
  // CHAPTER ACTIONS
  // =========================================================

  Widget _buildActionButtons() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          TextButton.icon(
            onPressed: importing ? null : () => selectAll(true),
            icon: const Icon(Icons.check_box),
            label: const Text('Tất cả'),
          ),
          TextButton.icon(
            onPressed: importing ? null : () => selectAll(false),
            icon: const Icon(Icons.check_box_outline_blank),
            label: const Text('Bỏ chọn'),
          ),
        ],
      ),
    );
  }

  // =========================================================
  // CHAPTER LIST
  // =========================================================

  Widget _buildChapterList(List chapterList) {
    if (chapterList.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: Text('Truyện chưa có chương nào')),
      );
    }

    // Group chapters by chapter number (extracted from title or order)
    // For versions with same chapter number, use the first one as primary
    final groupedChapters = <String, List<Map>>{};
    for (int i = 0; i < chapterList.length; i++) {
      final chapter = chapterList[i] as Map;
      final order = i + 1;
      String key = _extractChapterKey(chapter);
      if (key.isEmpty) {
        key = 'ch_$order';
      }
      groupedChapters.putIfAbsent(key, () => []).add({
        ...chapter,
        '_order': order,
        '_index': i,
      });
    }

    final sortedKeys = groupedChapters.keys.toList()
      ..sort((a, b) {
        final aOrder = groupedChapters[a]!.first['_order'] as int;
        final bOrder = groupedChapters[b]!.first['_order'] as int;
        return aOrder.compareTo(bOrder);
      });

    return Column(
      children: sortedKeys.map((key) {
        final versions = groupedChapters[key]!;
        final primary = versions.first;
        final isCrawled = _isCrawled(primary);
        final hasMultipleVersions = versions.length > 1;

        if (!hasMultipleVersions) {
          // Single version - show as normal list tile
          return _buildChapterTile(primary, isCrawled);
        }

        // Multiple versions - show as ExpansionTile
        return Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            initiallyExpanded: false,
            tilePadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 4,
            ),
            leading: SizedBox(
              width: 40,
              height: 48,
              child: Center(
                child: isCrawled
                    ? const Icon(
                  Icons.check_circle,
                  color: Colors.green,
                  size: 24,
                )
                    : Checkbox(
                  value: versions.any((v) => v['choosen'] == true),
                  activeColor: Colors.blue,
                  onChanged: importing
                      ? null
                      : (value) {
                    final newVal = value ?? false;
                    for (final v in versions) {
                      toggle(v, newVal);
                    }
                  },
                ),
              ),
            ),
            title: Text(
              'Ch. ${_getDisplayChapterNumber(primary)}. ${primary['title']?.toString() ?? ''}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: isCrawled ? Colors.grey[600] : null,
                fontWeight: FontWeight.w500,
              ),
            ),
            subtitle: Text(
              isCrawled
                  ? 'Đã crawl'
                  : 'Ch. ${_getDisplayChapterNumber(primary)}  •  ${versions.length} phiên bản',
              style: TextStyle(
                color: isCrawled ? Colors.green : Colors.grey[600],
                fontSize: 12,
              ),
            ),
            children: [
              ...versions.map((version) {
                final vOrder = _getDisplayChapterNumber(version);
                final vCrawled = _isCrawled(version);
                return _buildVersionTile(version, vOrder, vCrawled);
              }),
            ],
          ),
        );
      }).toList(),
    );
  }

  Widget _buildChapterTile(Map chapter, bool isCrawled) {
    return ListTile(
      dense: true,
      leading: SizedBox(
        width: 40,
        height: 48,
        child: Center(
          child: isCrawled
              ? const Icon(Icons.check_circle, color: Colors.green, size: 24)
              : Checkbox(
            value: chapter['choosen'] == true,
            activeColor: Colors.blue,
            onChanged: importing
                ? null
                : (value) {
              toggle(chapter, value ?? false);
            },
          ),
        ),
      ),
      title: Text(
        'Ch. ${_getDisplayChapterNumber(chapter)}. ${chapter['title']?.toString() ?? ''}',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: isCrawled ? Colors.grey[600] : null),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            isCrawled ? 'Đã crawl' : 'Ch. ${_getDisplayChapterNumber(chapter)}',
            style: TextStyle(
              color: isCrawled ? Colors.green : Colors.grey[600],
              fontSize: 12,
            ),
          ),
          if (chapter['language']?.toString().isNotEmpty == true)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                languageFlagIcon(chapter['language'], size: 12),
                const SizedBox(width: 4),
                Text(
                  languageLabel(chapter['language']),
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.grey[500],
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ],
            ),
        ],
      ),
      onTap: isCrawled || importing
          ? null
          : () {
        toggle(chapter, chapter['choosen'] != true);
      },
    );
  }

  Widget _buildVersionTile(Map version, String order, bool isCrawled) {
    final author = version['author']?.toString() ?? '';
    final title = version['title']?.toString() ?? '';
    final language = version['language']?.toString() ?? '';

    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.only(
        left: 72,
        right: 16,
        top: 4,
        bottom: 4,
      ),
      leading: SizedBox(
        width: 40,
        height: 48,
        child: Center(
          child: isCrawled
              ? const Icon(Icons.check_circle, color: Colors.green, size: 20)
              : Checkbox(
            value: version['choosen'] == true,
            activeColor: Colors.blue,
            onChanged: importing
                ? null
                : (value) {
              toggle(version, value ?? false);
            },
          ),
        ),
      ),
      title: Text(
        'Ch. $order. $title',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: isCrawled ? Colors.grey[600] : null,
          fontSize: 14,
        ),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (author.isNotEmpty)
            Text(
              'Nhóm: $author',
              style: TextStyle(
                color: Colors.grey[600],
                fontSize: 11,
                fontStyle: FontStyle.italic,
              ),
            ),
          if (language.isNotEmpty)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                languageFlagIcon(language, size: 12),
                const SizedBox(width: 4),
                Text(
                  languageLabel(language),
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.grey[500],
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ],
            ),
        ],
      ),
      onTap: isCrawled || importing
          ? null
          : () {
        toggle(version, version['choosen'] != true);
      },
    );
  }

  String _extractChapterKey(Map chapter) {
    final title = chapter['title']?.toString() ?? '';
    // Check both camelCase and snake_case field names, handle both String and num
    final chapterNumberRaw =
        chapter['chapterNumber'] ?? chapter['chapter_number'];
    String chapterNumber = '';
    if (chapterNumberRaw != null) {
      chapterNumber = chapterNumberRaw.toString();
    }

    // Try to extract chapter number from title or chapterNumber field
    if (chapterNumber.isNotEmpty && chapterNumber != 'null') {
      return 'ch_$chapterNumber';
    }

    // Try to extract from title like "Ch. 52", "Chapter 52", "Ch. 11.5"
    final regExp = RegExp(
      r'(?:Ch\.?|Chapter|Chap)\.?\s*(\d+(?:\.\d+)?)',
      caseSensitive: false,
    );
    final match = regExp.firstMatch(title);
    if (match != null) {
      return 'ch_${match.group(1)}';
    }

    return '';
  }

  String _getDisplayChapterNumber(Map chapter) {
    final chapterNumberRaw =
        chapter['chapterNumber'] ?? chapter['chapter_number'];
    if (chapterNumberRaw != null) {
      return chapterNumberRaw.toString();
    }
    // Fallback to extracting from title
    final title = chapter['title']?.toString() ?? '';
    final regExp = RegExp(
      r'(?:Ch\.?|Chapter|Chap)\.?\s*(\d+(?:\.\d+)?)',
      caseSensitive: false,
    );
    final match = regExp.firstMatch(title);
    if (match != null) {
      return match.group(1)!;
    }
    return chapter['_order']?.toString() ?? '';
  }
}

// =============================================================
// ALL TASKS SHEET
// =============================================================

class _AllTasksSheetContent extends StatefulWidget {
  final CrawlService crawlService;
  final int Function(dynamic) asInt;
  final bool Function(String) isTaskDone;

  const _AllTasksSheetContent({
    required this.crawlService,
    required this.asInt,
    required this.isTaskDone,
  });

  @override
  State<_AllTasksSheetContent> createState() => _AllTasksSheetContentState();
}

class _AllTasksSheetContentState extends State<_AllTasksSheetContent> {
  Timer? _timer;

  Map<String, dynamic> _tasks = {};

  bool _loading = true;
  bool _refreshing = false;

  // Đánh dấu cần refresh lại sau khi request hiện tại hoàn tất.
  // Tránh bỏ lỡ refresh khi người dùng hủy task đúng lúc đang tải danh sách.
  bool _refreshQueued = false;

  Object? _error;

  @override
  void initState() {
    super.initState();

    // Tải ngay khi mở bảng.
    _refreshTasks();

    // Tiếp tục polling mỗi 3 giây, kể cả khi tất cả task đã hoàn thành.
    // Mục đích là phát hiện các task mới được tạo bởi người dùng khác.
    _timer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (mounted) {
        _refreshTasks();
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refreshTasks() async {
    if (!mounted) return;

    // Nếu đang có request, ghi nhận yêu cầu refresh tiếp theo.
    if (_refreshing) {
      _refreshQueued = true;
      return;
    }

    _refreshing = true;

    try {
      final result = await widget.crawlService.getAllTasks();

      if (!mounted) return;

      final tasks = <String, dynamic>{};

      result.forEach((key, value) {
        if (value is Map) {
          tasks[key.toString()] = Map<String, dynamic>.from(value);
        }
      });

      setState(() {
        _tasks = tasks;
        _error = null;
        _loading = false;
      });

      // Không dừng timer khi tất cả task hoàn thành.
      // Timer vẫn tiếp tục để nhận diện task mới.
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _error = e;
        _loading = false;
      });
    } finally {
      _refreshing = false;

      // Nếu có yêu cầu refresh trong lúc request trước đang chạy,
      // thực hiện thêm một lần ngay sau khi request trước kết thúc.
      if (mounted && _refreshQueued) {
        _refreshQueued = false;
        unawaited(_refreshTasks());
      }
    }
  }

  Future<void> _cancelTask(String taskId) async {
    try {
      await widget.crawlService.cancelTask(taskId);

      if (!mounted) return;

      // Nếu đang refresh, _refreshTasks sẽ tự xếp hàng lần refresh tiếp theo.
      await _refreshTasks();
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Lỗi hủy task')));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _tasks.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null && _tasks.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Lỗi tải tiến độ'),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: _refreshTasks,
              child: const Text('Thử lại'),
            ),
          ],
        ),
      );
    }

    if (_tasks.isEmpty) {
      return Column(
        children: [
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'Danh sách tiến độ',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ),
          const Expanded(child: Center(child: Text('Không có tiến trình nào'))),
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Đóng'),
            ),
          ),
        ],
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  'Danh sách tiến độ',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
              if (_refreshing)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: _tasks.length,
            itemBuilder: (context, index) {
              final taskId = _tasks.keys.elementAt(index);
              final task = _tasks[taskId] as Map<String, dynamic>;

              final processed = widget.asInt(task['processed']);
              final total = widget.asInt(task['total']);

              final double progress = total > 0
                  ? (processed / total).clamp(0.0, 1.0)
                  : 0.0;

              final message = task['message']?.toString() ?? '';
              final isDone = widget.isTaskDone(message);

              final rateLimitMode = task['rateLimitMode']?.toString();

              return ListTile(
                title: Row(
                  children: [
                    Expanded(
                      child: Text(
                        task['title']?.toString() ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    _buildRateLimitBadge(rateLimitMode),
                  ],
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 6),
                    LinearProgressIndicator(value: progress),
                    const SizedBox(height: 4),
                    Text('$processed/$total - $message'),
                  ],
                ),
                trailing: isDone
                    ? const Icon(Icons.check_circle, color: Colors.green)
                    : IconButton(
                  icon: const Icon(
                    Icons.stop_circle_outlined,
                    color: Colors.red,
                  ),
                  tooltip: 'Hủy task',
                  onPressed: () => _cancelTask(taskId),
                ),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Đóng'),
          ),
        ),
      ],
    );
  }
}

// =============================================================
// MANGADEX IMAGE CACHE + RATE LIMIT GUARD
// =============================================================

/// Chặn request lặp lại khi MangaDex trả HTTP 429.
/// Cache thành công do CachedNetworkImage quản lý; cooldown này chỉ quản lý lỗi.
class _MangaDexCachedImage extends StatefulWidget {
  final String imageUrl;
  final double width;
  final double height;
  final BoxFit fit;

  const _MangaDexCachedImage({
    super.key,
    required this.imageUrl,
    required this.width,
    required this.height,
    this.fit = BoxFit.cover,
  });

  @override
  State<_MangaDexCachedImage> createState() => _MangaDexCachedImageState();
}

class _MangaDexCachedImageState extends State<_MangaDexCachedImage> {
  // MangaDex rate limit thường áp dụng theo host/IP, không chỉ từng URL.
  static final Map<String, DateTime> _hostBlockedUntil = {};

  // Lỗi mạng thông thường chỉ cooldown riêng URL để không ảnh hưởng ảnh khác.
  static final Map<String, DateTime> _urlFailedUntil = {};

  static const Duration _rateLimitCooldown = Duration(minutes: 10);
  static const Duration _networkErrorCooldown = Duration(minutes: 2);

  int _retryCount = 0;
  static const int _maxRetries = 3;
  late Key _imageKey;

  @override
  void initState() {
    super.initState();
    _imageKey = ValueKey('${widget.imageUrl}_$_retryCount');
  }

  String get _host {
    return Uri.tryParse(widget.imageUrl)?.host.toLowerCase() ?? '';
  }

  bool get _isCoolingDown {
    final now = DateTime.now();
    final hostUntil = _hostBlockedUntil[_host];
    final urlUntil = _urlFailedUntil[widget.imageUrl];

    if (hostUntil != null && now.isBefore(hostUntil)) return true;
    if (urlUntil != null && now.isBefore(urlUntil)) return true;

    if (hostUntil != null && !now.isBefore(hostUntil)) {
      _hostBlockedUntil.remove(_host);
    }
    if (urlUntil != null && !now.isBefore(urlUntil)) {
      _urlFailedUntil.remove(widget.imageUrl);
    }

    return false;
  }

  void _handleImageError(Object error) {
    final message = error.toString().toLowerCase();
    final isNetworkError =
        message.contains('socket') ||
            message.contains('connection') ||
            message.contains('reset') ||
            message.contains('timeout');
    final isRateLimited =
        message.contains('429') || message.contains('too many requests');

    final now = DateTime.now();

    if (isRateLimited) {
      final current = _hostBlockedUntil[_host];
      if (current == null || !now.isBefore(current)) {
        _hostBlockedUntil[_host] = now.add(_rateLimitCooldown);
        debugPrint(
          '[MangaDexImage] HTTP 429: block host=$_host '
              'for ${_rateLimitCooldown.inMinutes} minutes',
        );
      }
    } else if (isNetworkError && _retryCount < _maxRetries) {
      _retryCount++;
      debugPrint(
        '[MangaDexImage] Retry $_retryCount/$_maxRetries after network error: '
            '${widget.imageUrl}; error=$error',
      );
      Future.delayed(Duration(seconds: _retryCount * 2), () {
        if (!mounted) return;
        setState(() {
          _imageKey = ValueKey('${widget.imageUrl}_$_retryCount');
        });
      });
    } else {
      final current = _urlFailedUntil[widget.imageUrl];
      if (current == null || !now.isBefore(current)) {
        _urlFailedUntil[widget.imageUrl] = now.add(_networkErrorCooldown);
        debugPrint(
          '[MangaDexImage] Image failed; cooldown URL for '
              '${_networkErrorCooldown.inMinutes} minutes: ${widget.imageUrl}; '
              'error=$error',
        );
      }
    }
  }

  static Widget _coverLoading(double width, double height) {
    return Container(
      width: width,
      height: height,
      color: Colors.grey[200],
      alignment: Alignment.center,
      child: const SizedBox(
        width: 24,
        height: 24,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    );
  }

  static Widget _coverErrorPlaceholder(double width, double height) {
    return Container(
      width: width,
      height: height,
      color: Colors.grey[300],
      alignment: Alignment.center,
      child: const Icon(
        Icons.image_not_supported,
        color: Colors.grey,
        size: 24,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.imageUrl.isEmpty || _isCoolingDown) {
      return _coverErrorPlaceholder(widget.width, widget.height);
    }

    return CachedNetworkImage(
      key: _imageKey,
      imageUrl: widget.imageUrl,
      cacheKey: widget.imageUrl,
      width: widget.width,
      height: widget.height,
      fit: widget.fit,
      fadeInDuration: Duration.zero,
      fadeOutDuration: Duration.zero,
      placeholder: (_, __) => _coverLoading(widget.width, widget.height),
      errorWidget: (_, __, error) {
        _handleImageError(error);
        return _coverErrorPlaceholder(widget.width, widget.height);
      },
    );
  }
}

// =============================================================
// STORY COVER WIDGET
// =============================================================

class _StoryCoverWidget extends StatefulWidget {
  final String coverUrl;
  final bool isMangaDex;
  final String storyUrl;

  _StoryCoverWidget({
    required this.coverUrl,
    required this.isMangaDex,
    required this.storyUrl,
  }) : super(key: ValueKey(coverUrl));

  @override
  State<_StoryCoverWidget> createState() => _StoryCoverWidgetState();
}

class _StoryCoverWidgetState extends State<_StoryCoverWidget> {
  String _coverUrl = ''; // bắt đầu rỗng → hiển thị placeholder, load chậm sau
  bool _coverLoaded = false;

  @override
  void initState() {
    super.initState();
    debugPrint(
      '[CrawlScreen][_StoryCoverWidget] initState coverUrl=${widget.coverUrl}',
    );
    // Comick: load ngay vì cover từ Comick không bị rate limit như MangaDex.
    // MangaDex: đợi render xong nội dung khác mới load cover để tránh rate limit.
    if (widget.isMangaDex) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Future.delayed(const Duration(milliseconds: 500), () {
          if (!mounted) return;
          setState(() {
            _coverUrl = widget.coverUrl;
            _coverLoaded = true;
          });
        });
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {
          _coverUrl = widget.coverUrl;
          _coverLoaded = true;
        });
      });
    }
  }

  @override
  void didUpdateWidget(covariant _StoryCoverWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    debugPrint(
      '[CrawlScreen][_StoryCoverWidget] didUpdateWidget '
          'old=${oldWidget.coverUrl} new=${widget.coverUrl}',
    );
    // Nếu coverUrl thay đổi (user chọn truyện khác), reset để load lại sau delay
    if (oldWidget.coverUrl != widget.coverUrl && _coverLoaded) {
      setState(() {
        _coverUrl = '';
        _coverLoaded = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Future.delayed(const Duration(milliseconds: 500), () {
          if (!mounted) return;
          setState(() {
            _coverUrl = widget.coverUrl;
            _coverLoaded = true;
          });
        });
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final displayUrl = _coverUrl;
    if (displayUrl.isEmpty) {
      return _coverLoading(90, 130);
    }

    if (widget.isMangaDex) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: _MangaDexCachedImage(
          imageUrl: displayUrl,
          width: 90,
          height: 130,
        ),
      );
    }

    final coverUri = Uri.tryParse(displayUrl);
    final referer = coverUri != null && coverUri.host.isNotEmpty
        ? '${coverUri.scheme}://${coverUri.authority}/'
        : 'https://www.mangahere.com/';

    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: CachedNetworkImage(
        imageUrl: displayUrl,
        cacheKey: displayUrl,
        httpHeaders: {
          'Referer': referer,
          'User-Agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
              'AppleWebKit/537.36 (KHTML, like Gecko) '
              'Chrome/146.0.0.0 Safari/537.36',
        },
        width: 90,
        height: 130,
        fit: BoxFit.cover,
        fadeInDuration: Duration.zero,
        placeholder: (_, __) => _coverLoading(90, 130),
        errorWidget: (_, __, error) {
          debugPrint(
            '[CrawlScreen][_StoryCoverWidget] ERROR '
                'url=$displayUrl error=$error',
          );
          return _coverErrorPlaceholder(90, 130);
        },
      ),
    );
  }

  static Widget _coverLoading(double width, double height) {
    return Container(
      width: width,
      height: height,
      color: Colors.grey[200],
      alignment: Alignment.center,
      child: const SizedBox(
        width: 24,
        height: 24,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    );
  }

  static Widget _coverErrorPlaceholder(double width, double height) {
    return Container(
      width: width,
      height: height,
      color: Colors.grey[300],
      alignment: Alignment.center,
      child: const Icon(
        Icons.image_not_supported,
        color: Colors.grey,
        size: 30,
      ),
    );
  }
}

// =============================================================
// PROGRESS SHEET
// =============================================================

Widget _buildRateLimitBadge(String? mode) {
  if (mode == null || mode.isEmpty) {
    return const SizedBox.shrink();
  }
  final isRateLimited = mode == 'RATE_LIMITED';
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: isRateLimited
          ? Colors.orange.withValues(alpha: 0.15)
          : Colors.green.withValues(alpha: 0.15),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(
        color: isRateLimited ? Colors.orange : Colors.green,
        width: 1,
      ),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          isRateLimited ? Icons.warning_amber_rounded : Icons.check_circle,
          size: 14,
          color: isRateLimited ? Colors.orange : Colors.green,
        ),
        const SizedBox(width: 4),
        Text(
          isRateLimited ? 'Rate Limited' : 'Unlimited',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: isRateLimited ? Colors.orange[800] : Colors.green[800],
          ),
        ),
      ],
    ),
  );
}

class _ProgressSheetContent extends StatefulWidget {
  final String taskId;
  final CrawlService crawlService;
  final Future<void> Function() onCancel;
  final VoidCallback onClose;

  const _ProgressSheetContent({
    required this.taskId,
    required this.crawlService,
    required this.onCancel,
    required this.onClose,
  });

  @override
  State<_ProgressSheetContent> createState() => _ProgressSheetContentState();
}

class _ProgressSheetContentState extends State<_ProgressSheetContent> {
  Timer? _timer;

  Map<String, dynamic>? _task;
  Object? _error;

  bool _loading = true;
  bool _canceling = false;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();

    // Gọi API ngay khi mở bảng tiến độ.
    _refreshTask();

    // Sau đó polling task này mỗi 3 giây.
    _timer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (mounted) {
        _refreshTask();
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  int _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();

    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  bool _isDone(String message) {
    final lower = message.toLowerCase();

    return message.contains('Hoàn thành') ||
        message.contains('Lỗi') ||
        lower.contains('hủy') ||
        lower.contains('huỷ');
  }

  Future<void> _refreshTask() async {
    // Tránh request chồng lấn.
    if (_refreshing || !mounted) return;

    _refreshing = true;

    try {
      final allTasks = await widget.crawlService.getAllTasks();

      if (!mounted) return;

      final rawTask = allTasks[widget.taskId];

      setState(() {
        _task = rawTask == null
            ? null
            : Map<String, dynamic>.from(rawTask as Map);

        _error = null;
        _loading = false;
      });

      final message = _task?['message']?.toString() ?? '';

      // Chỉ dừng polling task này khi task đã kết thúc.
      if (_isDone(message)) {
        _timer?.cancel();
        _timer = null;
      }
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _error = e;
        _loading = false;
      });
    } finally {
      _refreshing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _task == null) {
      return const SizedBox(
        height: 220,
        child: Center(child: CircularProgressIndicator()),
      );
    }

    if (_error != null && _task == null) {
      return SizedBox(
        height: 220,
        child: Center(child: Text('Lỗi tải tiến độ')),
      );
    }

    if (_task == null) {
      return const SizedBox(
        height: 220,
        child: Center(child: Text('Không tìm thấy task')),
      );
    }

    final processed = _asInt(_task!['processed']);
    final total = _asInt(_task!['total']);
    final successCount = _asInt(_task!['successCount']);
    final failureCount = _asInt(_task!['failureCount']);
    final skippedCount = _asInt(_task!['skippedCount']);

    final double progress = total > 0
        ? (processed / total).clamp(0.0, 1.0)
        : 0.0;

    final message = _task!['message']?.toString() ?? '';
    final isDone = _isDone(message);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Expanded(
                  child: Text(
                    _task!['title']?.toString() ?? '',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                _buildRateLimitBadge(_task!['rateLimitMode']?.toString()),
              ],
            ),
            const SizedBox(height: 20),
            LinearProgressIndicator(
              value: progress,
              minHeight: 10,
              borderRadius: BorderRadius.circular(5),
            ),
            const SizedBox(height: 15),
            Text('Tiến độ: $processed / $total chương'),
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (successCount > 0)
                  Text(
                    '✓ $successCount',
                    style: const TextStyle(color: Colors.green, fontWeight: FontWeight.w500),
                  ),
                if (failureCount > 0)
                  Text(
                    ' ✗ $failureCount',
                    style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w500),
                  ),
                if (skippedCount > 0)
                  Text(
                    ' − $skippedCount',
                    style: const TextStyle(color: Colors.orange, fontWeight: FontWeight.w500),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Trạng thái: $message',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: isDone
                    ? (message.contains('Hoàn thành')
                    ? Colors.green
                    : Colors.red)
                    : Colors.blue,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 25),
            Row(
              children: [
                if (!isDone)
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _canceling
                          ? null
                          : () async {
                        setState(() {
                          _canceling = true;
                        });

                        try {
                          await widget.onCancel();
                        } finally {
                          if (mounted) {
                            setState(() {
                              _canceling = false;
                            });
                          }
                        }
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.red,
                      ),
                      child: Text(_canceling ? 'Đang hủy...' : 'Hủy cào'),
                    ),
                  ),
                if (!isDone) const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton(
                    onPressed: widget.onClose,
                    child: Text(isDone ? 'Xong' : 'Chạy ngầm'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
