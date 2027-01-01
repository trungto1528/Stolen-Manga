import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:novel_app/config/api_config.dart';
import 'package:novel_app/models/User.dart';
import 'package:novel_app/models/metadata_provider.dart';
import 'package:novel_app/models/Metadata.dart';
import 'package:novel_app/offline/service/offline_entry_service.dart';
import 'package:novel_app/offline/service/offline_mode_service.dart';
import 'package:novel_app/offline/service/story_download_service.dart';
import 'package:novel_app/screens/chapter_reader_screen.dart';
import 'package:novel_app/screens/chapter_reader_windows.dart';
import 'package:novel_app/services/app_preference.dart';
import 'package:novel_app/services/story_fetcher.dart';
import 'package:novel_app/widget/expand_text.dart';
import 'package:novel_app/widget/language_flag.dart';
import 'package:path_provider/path_provider.dart';

class StoryDetailScreen extends StatefulWidget {
  final int storyId;

  const StoryDetailScreen({super.key, required this.storyId});

  @override
  State<StoryDetailScreen> createState() => _StoryDetailScreenState();
}

class _StoryDetailScreenState extends State<StoryDetailScreen> {
  Map<String, dynamic> story = {};
  bool storyLoading = true;
  bool downloadLoading = false;
  bool isDownloaded = false;
  bool downloadActionLoading = false;
  double downloadProgress = 0;
  String downloadStatus = '';
  File? _offlineCover;
  late final ValueNotifier<StoryDownloadProgress> _downloadNotifier;
  List<dynamic> chapters = [];
  String? _selectedChapterSource;
  String? _selectedChapterLanguage;
  String _selectedChapterType = 'man'; // 'man' or 'wn'
  bool _sortDescending = false;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  Timer? _searchDebounce;
  String _searchQuery = '';
  bool _searchExpanded = false;
  static const int _pageSize = 20;
  int _currentPage = 0;
  final Map<int, int> _chapterCommentCounts = {};

  bool get _isOffline => OfflineModeService.isOffline.value;

  bool get _isDownloadPaused {
    final progress = _downloadNotifier.value;
    return progress.isPaused ||
        StoryDownloadService.instance.isPaused(widget.storyId);
  }

  @override
  void initState() {
    super.initState();
    _searchFocusNode.addListener(_onSearchFocusChanged);
    _searchController.addListener(_onSearchTextChanged);
    _downloadNotifier = StoryDownloadService.instance.progressFor(
      widget.storyId,
    );
    _downloadNotifier.addListener(_onDownloadProgressChanged);
    _syncDownloadProgress();
    init();
  }

  @override
  void dispose() {
    _downloadNotifier.removeListener(_onDownloadProgressChanged);
    _searchController.dispose();
    _searchFocusNode.dispose();
    _searchDebounce?.cancel();
    super.dispose();
  }

  void _onDownloadProgressChanged() {
    if (mounted) {
      _syncDownloadProgress();
    }
  }

  void _syncDownloadProgress() {
    if (!mounted) return;
    final progress = _downloadNotifier.value;
    setState(() {
      downloadLoading = progress.isDownloading;
      downloadProgress = progress.progress;
      downloadStatus = progress.status;
      if (progress.isCompleted) {
        isDownloaded = true;
      } else if (progress.isCancelled) {
        isDownloaded = false;
      }
    });
  }

  void _onSearchFocusChanged() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        setState(() {
          _searchExpanded =
              _searchFocusNode.hasFocus || _searchController.text.isNotEmpty;
        });
      }
    });
  }

  void _onSearchTextChanged() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        setState(() {
          _searchExpanded =
              _searchFocusNode.hasFocus || _searchController.text.isNotEmpty;
        });
      }
    });
  }

  Future<void> init() async {
    await _loadStory();
    if (!mounted) return;
    await _checkDownloaded();
    _loadCommentCounts();
  }

  // ============================================================
  // OFFLINE FILES
  // ============================================================
  Future<Directory> _getOfflineStoryDirectory() async {
    final appDirectory = await getApplicationSupportDirectory();
    return Directory(
      '${appDirectory.path}${Platform.pathSeparator}'
          'offline_stories${Platform.pathSeparator}'
          '${widget.storyId}',
    );
  }

  Future<Map<String, dynamic>> _readOfflineMetadata() async {
    final directory = await _getOfflineStoryDirectory();
    final completeFile = File(
      '${directory.path}${Platform.pathSeparator}complete.json',
    );
    final metadataFile = File(
      '${directory.path}${Platform.pathSeparator}metadata.json',
    );
    if (!await directory.exists()) {
      throw Exception('Không tìm thấy thư mục truyện offline.');
    }
    if (!await completeFile.exists()) {
      throw Exception('Bản tải chưa hoàn tất hoặc thiếu complete.json.');
    }
    if (!await metadataFile.exists()) {
      throw Exception('Không tìm thấy metadata.json.');
    }
    final metadataJson = jsonDecode(await metadataFile.readAsString());
    if (metadataJson is! Map) {
      throw Exception('Dữ liệu metadata không hợp lệ.');
    }
    return Map<String, dynamic>.from(metadataJson);
  }

  Future<File?> _findOfflineCover() async {
    final directory = await _getOfflineStoryDirectory();
    final possibleDirectories = [
      Directory(
        '${directory.path}${Platform.pathSeparator}'
            'images${Platform.pathSeparator}cover',
      ),
      Directory('${directory.path}${Platform.pathSeparator}cover'),
    ];
    const extensions = {'.jpg', '.jpeg', '.png', '.webp', '.gif'};
    for (final imageDirectory in possibleDirectories) {
      if (!await imageDirectory.exists()) continue;
      final files = await imageDirectory
          .list(recursive: true, followLinks: false)
          .where((entity) => entity is File)
          .cast<File>()
          .toList();
      files.sort((a, b) => a.path.compareTo(b.path));
      for (final file in files) {
        final extension = _fileExtension(file.path);
        if (extensions.contains(extension) &&
            await file.exists() &&
            await file.length() > 0) {
          return file;
        }
      }
    }
    return null;
  }

  String _fileExtension(String path) {
    final name = path.split(Platform.pathSeparator).last;
    final dotIndex = name.lastIndexOf('.');
    if (dotIndex < 0) return '';
    return name.substring(dotIndex).toLowerCase();
  }

  Future<void> _loadOfflineStory() async {
    final data = await _readOfflineMetadata();
    final rawChapters = data['chapters'];
    if (rawChapters is! List) {
      throw Exception('metadata.json không chứa danh sách chapters hợp lệ.');
    }
    final localCover = await _findOfflineCover();
    if (!mounted) return;
    setState(() {
      story = data;
      chapters = List<dynamic>.from(rawChapters);
      _offlineCover = localCover;
      _currentPage = 0;
      storyLoading = false;
    });
  }

  // ============================================================
  // LOAD STORY
  // ============================================================
  Future<void> _loadStory() async {
    try {
      if (_isOffline) {
        await _loadOfflineStory();
        return;
      }
      int? userId;
      try {
        final prefs = await AppPreferences.getInstance();
        final storedUser = prefs.getString('user');
        if (storedUser != null) {
          final currentUser = User.fromJson(jsonDecode(storedUser));
          userId = currentUser.id;
        }
      } catch (_) {
        // Không có user đã đăng nhập, vẫn tải truyện mà không truyền userId.
      }
      final data = await StoryFetcher().fetchStory(
        widget.storyId,
        userId: userId,
      );
      if (!mounted) return;
      setState(() {
        story = Map<String, dynamic>.from(data);
        chapters = data['chapters'] is List
            ? List<dynamic>.from(data['chapters'])
            : <dynamic>[];
        _offlineCover = null;
        _currentPage = 0;
        storyLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        storyLoading = false;
      });
      debugPrint('Lỗi tải dữ liệu truyện: $e');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _isOffline ? 'Không thể đọc truyện offline: $e' : 'Lỗi tải truyện.',
          ),
        ),
      );
    }
  }

  Future<void> _loadCommentCounts() async {
    if (_isOffline) return;
    for (final chapter in chapters) {
      if (chapter is! Map) continue;
      final chapterId = chapter['id'];
      if (chapterId == null) continue;
      final id = (chapterId as num).toInt();
      if (_chapterCommentCounts.containsKey(id)) continue;
      try {
        final uri = Uri.parse('${ApiConfig.api}/comments/chapter/$id/count');
        final res = await http.get(uri);
        if (res.statusCode == 200) {
          final count = int.tryParse(res.body) ?? 0;
          if (!mounted) return;
          setState(() {
            _chapterCommentCounts[id] = count;
          });
        }
      } catch (e) {
        debugPrint('Không thể tải số lượng bình luận cho chương $id: $e');
      }
    }
  }

  // ============================================================
  // DOWNLOAD, PAUSE, RESUME, CANCEL AND DELETE
  // ============================================================
  Future<void> _checkDownloaded() async {
    try {
      final available = await OfflineEntryService.instance.isStoryAvailable(
        widget.storyId,
      );
      if (!mounted) return;
      final progress = _downloadNotifier.value;
      setState(() {
        isDownloaded = available || progress.isCompleted;
        downloadLoading = progress.isDownloading;
        downloadProgress = progress.progress;
        downloadStatus = progress.status;
      });
    } catch (e) {
      debugPrint('Lỗi kiểm tra truyện đã tải: $e');
    }
  }

  Future<void> _downloadStory() async {
    if (_isOffline) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Không thể tải truyện mới khi đang ở chế độ offline.'),
        ),
      );
      return;
    }
    final service = StoryDownloadService.instance;
    final progress = service.progressFor(widget.storyId).value;
    if (progress.isPaused || service.isPaused(widget.storyId)) {
      service.resumeDownload(widget.storyId);
      return;
    }
    if (service.isDownloading(widget.storyId)) {
      _syncDownloadProgress();
      return;
    }
    if (downloadActionLoading) return;
    try {
      await service.downloadStory(
        widget.storyId,
        onProgress: (completed, total, current) {},
        onStatus: (message) {},
      );
      if (!mounted) return;
      final latest = service.progressFor(widget.storyId).value;
      if (latest.isCancelled) {
        await _checkDownloaded();
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Đã hủy tải truyện.')));
        return;
      }
      if (latest.isCompleted) {
        setState(() {
          isDownloaded = true;
          downloadProgress = 1;
          downloadStatus = 'Đã tải xong';
        });
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Tải truyện hoàn tất.')));
      } else if (latest.error != null) {
        debugPrint('Lỗi tải truyện: ${latest.error}');
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Tải truyện thất bại.')));
      }
    } catch (e) {
      if (!mounted) return;
      debugPrint('Lỗi tải truyện: $e');
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Tải truyện thất bại.')));
    } finally {
      if (mounted) {
        _syncDownloadProgress();
        await _checkDownloaded();
      }
    }
  }

  void _pauseDownload() {
    if (_isOffline) return;
    StoryDownloadService.instance.pauseDownload(widget.storyId);
  }

  void _resumeDownload() {
    if (_isOffline) return;
    StoryDownloadService.instance.resumeDownload(widget.storyId);
  }

  Future<void> _cancelDownload() async {
    if (_isOffline || downloadActionLoading) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Hủy tải truyện?'),
        content: const Text(
          'Tác vụ tải sẽ dừng và dữ liệu đã tải sẽ bị xóa. '
              'Tiến độ tải chưa hoàn tất sẽ không được dùng để đọc offline.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Tiếp tục tải'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Hủy tải'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      downloadActionLoading = true;
    });
    try {
      await StoryDownloadService.instance.cancelDownload(widget.storyId);
      if (!mounted) return;
      await _checkDownloaded();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Đã hủy tải. Dữ liệu đã tải đã bị xóa.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Không thể hủy tải: $e')));
    } finally {
      if (mounted) {
        setState(() {
          downloadActionLoading = false;
        });
        _syncDownloadProgress();
      }
    }
  }

  Future<void> _showDeleteDownloadDialog() async {
    if (_isOffline) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Hãy tắt chế độ offline trước khi xóa bản tải.'),
        ),
      );
      return;
    }
    if (StoryDownloadService.instance.isDownloading(widget.storyId)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Không thể xóa khi truyện đang tải hoặc đang tạm dừng. '
                'Hãy hủy tải trước.',
          ),
        ),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Xóa bản tải?'),
        content: const Text(
          'Truyện sẽ bị xóa khỏi thiết bị và không thể đọc offline '
              'cho đến khi tải lại.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Xóa'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await StoryDownloadService.instance.deleteDownloadedStory(widget.storyId);
      if (!mounted) return;
      setState(() {
        isDownloaded = false;
        downloadProgress = 0;
        downloadStatus = '';
        downloadLoading = false;
        _offlineCover = null;
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Đã xóa bản tải.')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Không thể xóa bản tải: $e')));
    }
  }

  // ============================================================
  // CHAPTERS
  // ============================================================
  String _formatChapterNumber(double number) {
    if (number == number.truncateToDouble()) {
      return number.toInt().toString();
    }
    return number.toString();
  }

  double? _parseChapterNumber(dynamic value) {
    if (value == null) return null;
    if (value is num) {
      final number = value.toDouble();
      return number.isFinite ? number : null;
    }
    final text = value.toString().trim();
    if (text.isEmpty) return null;
    final number = double.tryParse(text);
    if (number == null || !number.isFinite) return null;
    return number;
  }

  Map<double, List<dynamic>> get groupedChapters {
    final Map<double, List<dynamic>> result = {};
    for (final chapter in chapters) {
      if (chapter is! Map) continue;
      final number = _parseChapterNumber(chapter['chapterNumber']);
      if (number == null) continue;
      final groupKey = number.truncateToDouble();
      result.putIfAbsent(groupKey, () => []);
      result[groupKey]!.add(chapter);
    }
    final keys = result.keys.toList()..sort();
    return {for (final number in keys) number: result[number]!};
  }

  List<String> get chapterSources {
    final sources = <String>{};
    for (final chapter in chapters) {
      if (chapter is! Map) continue;
      sources.add(chapter['createdBy']?.toString() ?? 'Không rõ');
    }
    return sources.toList()..sort();
  }

  List<String> get chapterLanguages {
    final langs = <String>{};
    for (final chapter in chapters) {
      if (chapter is! Map) continue;
      final lang = chapter['language']?.toString();
      if (lang != null && lang.isNotEmpty) langs.add(lang);
    }
    return langs.toList()..sort();
  }

  Map<String, int> get chapterTypeCounts {
    final counts = {'man': 0, 'wn': 0};
    for (final chapter in chapters) {
      if (chapter is! Map) continue;
      final chapterType =
          chapter['chapterType']?.toString().toLowerCase() ?? 'man';
      if (counts.containsKey(chapterType)) {
        counts[chapterType] = counts[chapterType]! + 1;
      } else {
        counts[chapterType] = 1;
      }
    }
    return counts;
  }

  List<dynamic> get filteredChapters {
    var result = chapters;
    // Filter by chapterType first (man/wn)
    result = result.where((chapter) {
      if (chapter is! Map) return false;
      final chapterType =
          chapter['chapterType']?.toString().toLowerCase() ?? 'man';
      return chapterType == _selectedChapterType;
    }).toList();
    if (_selectedChapterSource != null) {
      result = result.where((chapter) {
        if (chapter is! Map) return false;
        return chapter['createdBy']?.toString() == _selectedChapterSource;
      }).toList();
    }
    if (_selectedChapterLanguage != null && _selectedChapterLanguage!.isNotEmpty) {
      result = result.where((chapter) {
        if (chapter is! Map) return false;
        return chapter['language']?.toString() == _selectedChapterLanguage;
      }).toList();
    }
    if (_searchQuery.isNotEmpty) {
      final query = _searchQuery.toLowerCase();
      result = result.where((chapter) {
        if (chapter is! Map) return false;
        final number = _parseChapterNumber(chapter['chapterNumber']);
        if (number == null) return false;
        return _formatChapterNumber(number).toLowerCase().contains(query);
      }).toList();
    }
    return result;
  }

  Map<double, List<dynamic>> get filteredGroupedChapters {
    final Map<double, List<dynamic>> result = {};
    for (final chapter in filteredChapters) {
      if (chapter is! Map) continue;
      final number = _parseChapterNumber(chapter['chapterNumber']);
      if (number == null) continue;
      final groupKey = number.truncateToDouble();
      result.putIfAbsent(groupKey, () => []);
      result[groupKey]!.add(chapter);
    }
    final keys = result.keys.toList()
      ..sort((a, b) => _sortDescending ? b.compareTo(a) : a.compareTo(b));
    return {for (final number in keys) number: result[number]!};
  }

  int get _totalPages => (filteredGroupedChapters.length / _pageSize).ceil();

  Map<double, List<dynamic>> get paginatedChapters {
    final entries = filteredGroupedChapters.entries.toList();
    final start = _currentPage * _pageSize;
    if (start >= entries.length) return {};
    final end = (start + _pageSize).clamp(0, entries.length);
    return Map<double, List<dynamic>>.fromEntries(entries.sublist(start, end));
  }

  void _onChapterSourceChanged(String? source) {
    setState(() {
      _selectedChapterSource = source;
      _selectedChapterLanguage = null;
      _currentPage = 0;
    });
  }

  void _onChapterLanguageChanged(String? lang) {
    setState(() {
      _selectedChapterLanguage = lang;
      _selectedChapterSource = null;
      _currentPage = 0;
    });
  }

  void _onChapterTypeChanged(String type) {
    setState(() {
      _selectedChapterType = type;
      _selectedChapterSource = null;
      _selectedChapterLanguage = null;
      _currentPage = 0;
    });
  }

  void _goToPage(int page) {
    if (page < 0 || page >= _totalPages) return;
    setState(() => _currentPage = page);
  }

  void _openChapter(Map chapter) {
    final chapterId = chapter['id'];
    if (chapterId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Chương này không có ID hợp lệ.')),
      );
      return;
    }
    final source = chapter['createdBy']?.toString() ?? '';
    final isWindows =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => isWindows
            ? ChapterReaderWindowsScreen(
          chapterId: chapterId,
          storyId: widget.storyId,
          source: source,
        )
            : ChapterReaderScreen(
          chapterId: chapterId,
          storyId: widget.storyId,
          source: source,
        ),
      ),
    );
  }

  // ============================================================
  // STORY INFORMATION
  // ============================================================
  Widget _buildStoryCover({String? coverUrl}) {
    if (_isOffline) {
      final file = _offlineCover;
      if (file == null) {
        return const SizedBox(
          width: 120,
          height: 180,
          child: Icon(Icons.book, size: 48),
        );
      }
      return Image.file(
        file,
        width: 120,
        height: 180,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => const SizedBox(
          width: 120,
          height: 180,
          child: Icon(Icons.book, size: 48),
        ),
      );
    }
    final url = (coverUrl ?? story['coverUrl'] ?? '').toString();
    final imageUrl = url.isNotEmpty ? '${ApiConfig.coverImage}/$url' : '';
    if (imageUrl.isEmpty) {
      return const SizedBox(
        width: 120,
        height: 180,
        child: Icon(Icons.book, size: 48),
      );
    }
    return CachedNetworkImage(
      imageUrl: imageUrl,
      height: 180,
      width: 120,
      fit: BoxFit.cover,
      placeholder: (_, __) => const SizedBox(
        width: 120,
        height: 180,
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      ),
      errorWidget: (_, __, ___) => const SizedBox(
        width: 120,
        height: 180,
        child: Icon(Icons.book, size: 48),
      ),
    );
  }

  String _normalizeLabel(String s) {
    return s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  }

  String _infoValue(String key) {
    final information = story['information'] is List
        ? story['information'] as List
        : <dynamic>[];
    final normKey = _normalizeLabel(key);
    for (final item in information) {
      if (item is! Map) continue;
      final label = item['label']?.toString() ?? '';
      if (_normalizeLabel(label).contains(normKey)) {
        return item['value']?.toString() ?? '';
      }
    }
    return '';
  }

  List<String> _infoGenres() {
    final val = _infoValue('Genres');
    if (val.isEmpty) return [];
    return val
        .split(RegExp(r'[,;，；]'))
        .map((g) => g.trim())
        .where((g) => g.isNotEmpty)
        .toList();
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
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: badgeColor,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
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
        Icon(icon, size: 17, color: Colors.grey[600]),
        const SizedBox(width: 8),
        Text(
          title,
          style: TextStyle(
            fontSize: 13,
            color: Colors.grey[600],
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  Future<void> _copyMetadataUrl(String url, String providerLabel) async {
    try {
      await Clipboard.setData(ClipboardData(text: url));
      if (!mounted) return;

      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
            content: Text(
              'Đã sao chép link ${providerLabel.isNotEmpty ? providerLabel : 'truyện'}',
            ),
          ),
        );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text('Không thể sao chép link.'),
          ),
        );
    }
  }

  Widget _buildInformation() {
    final information = story['information'] is List
        ? story['information'] as List
        : <dynamic>[];
    if (information.isEmpty) {
      return const SizedBox.shrink();
    }

    final authors = _infoValue('Authors');
    final type = _infoValue('Type');
    final status = _infoValue('Status');
    final score = _infoValue('Score');
    final malId = _infoValue('ID');
    final malUrl = _infoValue('URL');
    final source = _infoValue('Nguồn');
    final genres = _infoGenres();
    final synonyms = _infoValue('Synonyms');
    final englishTitle = _infoValue('English Title');
    final japaneseTitle = _infoValue('Japanese Title');
    final altNameEntries = <MapEntry<String, String>>[
      if (synonyms.isNotEmpty) MapEntry('Synonyms', synonyms),
      if (englishTitle.isNotEmpty) MapEntry('English Title', englishTitle),
      if (japaneseTitle.isNotEmpty) MapEntry('Japanese Title', japaneseTitle),
    ];

    MetadataProvider? detectedProvider;
    for (final item in information) {
      if (item is! Map) continue;
      final label = item['label']?.toString() ?? '';
      final value = item['value']?.toString() ?? '';

      final titleMarkerIndex = label.indexOf(': Title (');
      if (titleMarkerIndex > 0 && label.endsWith(')') && value.isNotEmpty) {
        final locale = label.substring(
          titleMarkerIndex + ': Title ('.length,
          label.length - 1,
        );
        altNameEntries.add(MapEntry('Tên ($locale)', value));
      }

      if (label.endsWith(': allTitles') && value.isNotEmpty) {
        try {
          final decoded = jsonDecode(value);
          if (decoded is Map) {
            decoded.forEach((key, titleValue) {
              final locale = key.toString();
              final title = titleValue.toString();
              if (title.isNotEmpty &&
                  locale != 'vi' &&
                  locale != 'en' &&
                  locale != 'ja') {
                altNameEntries.add(MapEntry('Tên ($locale)', title));
              }
            });
          }
        } catch (_) {}
      }

      if (detectedProvider == null) {
        for (final provider in MetadataProvider.values) {
          if (label.startsWith('${provider.label}:')) {
            detectedProvider = provider;
            break;
          }
        }
      }
    }

    detectedProvider ??= MetadataProviderDisplay.fromValue(source);
    final providerLabel =
        detectedProvider?.label ?? (source.isNotEmpty ? source : '');
    final providerColor = detectedProvider?.badgeColor ?? Colors.blue;
    final colorScheme = Theme.of(context).colorScheme;
    final hasProviderMetadata = providerLabel.isNotEmpty || malId.isNotEmpty;

    // Extract metadata from new 'metadata' field (backend MetadataDTO)
    final metadataJson = story['metadata'];
    final Metadata? metadata = metadataJson is Map
        ? Metadata.fromJson(Map<String, dynamic>.from(metadataJson))
        : null;

    // Merge metadata info with existing information
    String getMetadataInfo(String key) {
      if (metadata == null) return '';
      switch (key) {
        case 'title':
          return metadata.title ?? '';
        case 'description':
          return metadata.description ?? '';
        case 'author':
          return metadata.author ?? '';
        case 'coverUrl':
          return metadata.coverUrl ?? '';
        case 'status':
          return metadata.status ?? '';
        case 'provider':
          return metadata.provider ?? '';
        case 'providerId':
          return metadata.providerId ?? '';
        case 'providerUrl':
          return metadata.providerUrl ?? '';
        case 'genres':
          return metadata.genres ?? '';
        case 'altTitles':
          return metadata.altTitles ?? '';
        case 'type':
          return metadata.type ?? '';
        case 'year':
          return metadata.year?.toString() ?? '';
        case 'country':
          return metadata.country ?? '';
        case 'mediaType':
          return metadata.mediaType ?? '';
        case 'contentRating':
          return metadata.contentRating ?? '';
        case 'externalIds':
          return metadata.externalIds ?? '';
        case 'chapterCount':
          return metadata.chapterCount?.toString() ?? '';
        case 'lastChapter':
          return metadata.lastChapter ?? '';
        case 'rating':
          return metadata.rating?.toString() ?? '';
      }
      return '';
    }

    // Use metadata field values as fallback for display
    final metadataTitle = getMetadataInfo('title');
    final metadataDescription = getMetadataInfo('description');
    final metadataAuthor = getMetadataInfo('author');
    final metadataCoverUrl = getMetadataInfo('coverUrl');
    final metadataStatus = getMetadataInfo('status');
    final metadataProvider = getMetadataInfo('provider');
    final metadataProviderId = getMetadataInfo('providerId');
    final metadataProviderUrl = getMetadataInfo('providerUrl');
    final metadataGenres = getMetadataInfo('genres');
    final metadataAltTitles = getMetadataInfo('altTitles');
    final metadataType = getMetadataInfo('type');
    final metadataYear = getMetadataInfo('year');
    final metadataCountry = getMetadataInfo('country');
    final metadataMediaType = getMetadataInfo('mediaType');
    final metadataContentRating = getMetadataInfo('contentRating');
    final metadataExternalIds = getMetadataInfo('externalIds');
    final metadataChapterCount = getMetadataInfo('chapterCount');
    final metadataLastChapter = getMetadataInfo('lastChapter');
    final metadataRating = getMetadataInfo('rating');

    // Merge with existing information values
    final mergedAuthors = authors.isNotEmpty ? authors : metadataAuthor;
    final mergedType = type.isNotEmpty ? type : metadataType;
    final mergedStatus = status.isNotEmpty ? status : metadataStatus;
    // genres from information is List<String>, metadataGenres is String
    final mergedGenres = genres.isNotEmpty
        ? genres
        : (metadataGenres.isNotEmpty
            ? metadataGenres.split(RegExp(r'[,;，；]')).map((g) => g.trim()).where((g) => g.isNotEmpty).toList()
            : <String>[]);
    final mergedSynonyms = synonyms.isNotEmpty ? synonyms : metadataAltTitles;
    final mergedEnglishTitle = englishTitle.isNotEmpty ? englishTitle : '';
    final mergedJapaneseTitle = japaneseTitle.isNotEmpty ? japaneseTitle : '';
    final mergedMalId = malId.isNotEmpty ? malId : metadataProviderId;
    final mergedMalUrl = malUrl.isNotEmpty ? malUrl : metadataProviderUrl;
    final mergedSource = source.isNotEmpty ? source : metadataProvider;
    final mergedRating = score.isNotEmpty ? score : metadataRating;

    // Detect provider from metadata field
    MetadataProvider? mergedDetectedProvider = detectedProvider;
    if (mergedDetectedProvider == null && metadata?.provider != null) {
      mergedDetectedProvider =
          MetadataProviderDisplay.fromValue(metadata!.provider);
    }
    mergedDetectedProvider ??= MetadataProviderDisplay.fromValue(mergedSource);
    final mergedProviderLabel =
        mergedDetectedProvider?.label ?? (mergedSource.isNotEmpty ? mergedSource : '');
    final mergedProviderColor = mergedDetectedProvider?.badgeColor ?? Colors.blue;
    final mergedHasProviderMetadata =
        mergedProviderLabel.isNotEmpty || mergedMalId.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: ExpansionTile(
          initiallyExpanded: false,
          tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          title: const Text(
            'Thông tin truyện',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          leading: const Icon(Icons.info_outline_rounded),
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Nguồn dữ liệu và điểm đánh giá luôn nằm trên cùng một hàng.
                if (mergedHasProviderMetadata || mergedRating.isNotEmpty)
                  Row(
                    children: [
                      if (mergedHasProviderMetadata)
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: mergedProviderColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              mergedProviderLabel.isNotEmpty
                                  ? mergedProviderLabel
                                  : 'Thông tin nguồn',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: mergedProviderColor,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      const Spacer(),
                      if (mergedRating.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.amber.withValues(alpha: 0.13),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.star_rounded,
                                color: Colors.amber,
                                size: 17,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                mergedRating,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                if (mergedAuthors.isNotEmpty) ...[
                  if (mergedHasProviderMetadata || mergedRating.isNotEmpty)
                    const SizedBox(height: 16),
                  _buildMalMetadataRow(
                    icon: Icons.person_outline_rounded,
                    label: 'Tác giả',
                    value: mergedAuthors,
                  ),
                ],
                if (mergedType.isNotEmpty || mergedStatus.isNotEmpty) ...[
                  if (mergedAuthors.isNotEmpty ||
                      mergedHasProviderMetadata ||
                      mergedRating.isNotEmpty)
                    const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (mergedType.isNotEmpty)
                        _buildMalBadge(
                          icon: Icons.category_outlined,
                          text: mergedType,
                          color: colorScheme.primary,
                        ),
                      if (mergedStatus.isNotEmpty)
                        _buildMalBadge(
                          icon: Icons.check_circle_outline_rounded,
                          text: mergedStatus,
                          color: mergedStatus.toLowerCase() == 'finished'
                              ? Colors.green
                              : colorScheme.secondary,
                        ),
                    ],
                  ),
                ],
                if (mergedGenres.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  _buildMalSectionTitle(
                    icon: Icons.local_offer_outlined,
                    title: 'Thể loại',
                  ),
                  const SizedBox(height: 9),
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
                          color: colorScheme.secondaryContainer,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          genre,
                          style: TextStyle(
                            fontSize: 12,
                            color: colorScheme.onSecondaryContainer,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
                if (mergedMalId.isNotEmpty ||
                    mergedSource.isNotEmpty ||
                    mergedMalUrl.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Divider(height: 1, color: colorScheme.outlineVariant),
                  const SizedBox(height: 14),
                  _buildMalSectionTitle(
                    icon: Icons.link_rounded,
                    title: 'Thông tin nguồn',
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (mergedMalId.isNotEmpty)
                        _buildMalBadge(
                          icon: Icons.tag_rounded,
                          text: 'ID ${mergedProviderLabel.isNotEmpty ? mergedProviderLabel : 'nguồn'}: $mergedMalId',
                          color: mergedProviderColor,
                        ),
                      if (mergedMalUrl.isNotEmpty)
                        FilledButton.tonalIcon(
                          onPressed: () => _copyMetadataUrl(
                            mergedMalUrl,
                            mergedProviderLabel,
                          ),
                          icon: const Icon(Icons.copy_rounded, size: 16),
                          label: const Text('Sao chép link'),
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 9,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
                if (altNameEntries.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Divider(height: 1, color: colorScheme.outlineVariant),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(top: 8),
                    leading: const Icon(Icons.title_rounded, size: 20),
                    title: const Text(
                      'Các tên khác',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    children: [
                      for (var index = 0;
                      index < altNameEntries.length;
                      index++) ...[
                        if (index > 0)
                          Divider(
                            height: 16,
                            color: colorScheme.outlineVariant,
                          ),
                        _buildMalMetadataRow(
                          icon: Icons.translate_rounded,
                          label: altNameEntries[index].key,
                          value: altNameEntries[index].value,
                        ),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStoryInformationContent() {
    // Chỉ lấy thông tin từ story, KHÔNG lấy từ metadata field (metadata chung cho tất cả phiên bản)
    final displayTitle = story['title']?.toString().isNotEmpty == true
        ? story['title']?.toString() ?? ''
        : '';
    final displayDescription = story['description']?.toString().isNotEmpty == true
        ? story['description']?.toString() ?? ''
        : '';
    final displayAuthor = story['author']?.toString().isNotEmpty == true
        ? story['author']?.toString() ?? ''
        : _infoValue('Authors');
    final displayCoverUrl = _isOffline ? null : (story['coverUrl']?.toString().isNotEmpty == true
        ? story['coverUrl']?.toString() ?? ''
        : '');

    // Extract alternative names from information field (NOT from metadata)
    final synonyms = _infoValue('Synonyms');
    final englishTitle = _infoValue('English Title');
    final japaneseTitle = _infoValue('Japanese Title');

    // Collect alternative names for dropdown from information field
    final altNameMap = <String, String>{};
    final information = story['information'] is List
        ? story['information'] as List
        : <dynamic>[];
    for (final item in information) {
      if (item is! Map) continue;
      final label = item['label']?.toString() ?? '';
      final value = item['value']?.toString() ?? '';

      final titleMarkerIndex = label.indexOf(': Title (');
      if (titleMarkerIndex > 0 && label.endsWith(')') && value.isNotEmpty) {
        final locale = label.substring(
          titleMarkerIndex + ': Title ('.length,
          label.length - 1,
        );
        altNameMap['Tên ($locale)'] = value;
      }

      if (label.endsWith(': allTitles') && value.isNotEmpty) {
        try {
          final decoded = jsonDecode(value);
          if (decoded is Map) {
            decoded.forEach((key, titleValue) {
              final locale = key.toString();
              final title = titleValue.toString();
              if (title.isNotEmpty &&
                  locale != 'vi' &&
                  locale != 'en' &&
                  locale != 'ja') {
                altNameMap['Tên ($locale)'] = title;
              }
            });
          }
        } catch (_) {}
      }

      if (synonyms.isNotEmpty) {
        altNameMap['Synonyms'] = synonyms;
      }
      if (englishTitle.isNotEmpty) {
        altNameMap['English Title'] = englishTitle;
      }
      if (japaneseTitle.isNotEmpty) {
        altNameMap['Japanese Title'] = japaneseTitle;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ===== Beautiful header with cover + title overlay (story style) =====
        Stack(
          children: [
            // Cover image
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: _isOffline
                  ? (_offlineCover != null
                      ? Image.file(
                          _offlineCover!,
                          height: 260,
                          width: double.infinity,
                          fit: BoxFit.cover,
                        )
                      : Container(
                          height: 260,
                          width: double.infinity,
                          color: Theme.of(context).colorScheme.surfaceContainerHighest,
                          child: const Icon(Icons.book, size: 56),
                        ))
                  : (displayCoverUrl != null && displayCoverUrl.isNotEmpty
                      ? CachedNetworkImage(
                          imageUrl: '${ApiConfig.coverImage}/$displayCoverUrl',
                          height: 260,
                          width: double.infinity,
                          fit: BoxFit.cover,
                          placeholder: (_, __) => Container(
                            height: 260,
                            width: double.infinity,
                            color: Theme.of(context).colorScheme.surfaceContainerHighest,
                            child: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
                          ),
                          errorWidget: (_, __, ___) => Container(
                            height: 260,
                            width: double.infinity,
                            color: Theme.of(context).colorScheme.surfaceContainerHighest,
                            child: const Icon(Icons.book, size: 56),
                          ),
                        )
                      : Container(
                          height: 260,
                          width: double.infinity,
                          color: Theme.of(context).colorScheme.surfaceContainerHighest,
                          child: const Icon(Icons.book, size: 56),
                        )),
            ),
            // Gradient overlay at bottom
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: Container(
                height: 130,
                decoration: BoxDecoration(
                  borderRadius: const BorderRadius.only(
                    bottomLeft: Radius.circular(12),
                    bottomRight: Radius.circular(12),
                  ),
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.65),
                    ],
                  ),
                ),
              ),
            ),
            // Title + chips at bottom of cover
            Positioned(
              bottom: 16,
              left: 16,
              right: 16,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    displayTitle.isEmpty ? 'Không có tiêu đề' : displayTitle,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                      shadows: [
                        Shadow(
                          blurRadius: 6,
                          color: Colors.black,
                          offset: Offset(0, 2),
                        ),
                      ],
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      if (_selectedChapterType.isNotEmpty)
                        _buildTypeChip(_selectedChapterType, Theme.of(context).colorScheme),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),

        // ===== Story info card (chỉ thông tin từ story, không từ metadata) =====
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (displayAuthor.isNotEmpty) ...[
                    _buildInfoRow(
                      Icons.person_outline,
                      'Tác giả',
                      displayAuthor,
                      Theme.of(context).colorScheme,
                    ),
                    const Divider(height: 24),
                  ],
                  if (displayDescription.isNotEmpty) ...[
                    const Text(
                      'Mô tả',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ExpandableText(text: displayDescription),
                  const SizedBox(height: 16),
                ],
                if (_infoGenres().isNotEmpty) ...[
                  _buildInfoRow(
                    Icons.local_offer_outlined,
                    'Thể loại',
                    _infoGenres().join(', '),
                    Theme.of(context).colorScheme,
                    isMultiline: true,
                  ),
                  const Divider(height: 24),
                ],
                  if (altNameMap.isNotEmpty) ...[
                    _buildDropdownAltTitlesFromMap(altNameMap),
                    const Divider(height: 24),
                  ],
                  // Provider info từ story (nếu có)
                  if (story['provider']?.toString().isNotEmpty == true ||
                      story['providerUrl']?.toString().isNotEmpty == true) ...[
                    const SizedBox(height: 16),
                    Divider(height: 1, color: Theme.of(context).colorScheme.outlineVariant),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        const Icon(Icons.link_rounded, size: 20, color: Colors.grey),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                story['provider']?.toString() ?? '',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (story['providerUrl']?.toString().isNotEmpty == true)
                                TextButton.icon(
                                  onPressed: () => _copyMetadataUrl(
                                    story['providerUrl']?.toString() ?? '',
                                    story['provider']?.toString() ?? '',
                                  ),
                                  icon: const Icon(Icons.copy_rounded, size: 16),
                                  label: const Text('Sao chép link'),
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  // Alternative names dropdown from map
  Widget _buildDropdownAltTitlesFromMap(Map<String, String> altNameMap) {
    if (altNameMap.isEmpty) {
      return const SizedBox.shrink();
    }

    final entries = altNameMap.entries.toList();
    final firstKey = entries.first.key;

    _selectedAltTitle ??= firstKey;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Tên khác',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            border: Border.all(
              color: Theme.of(context).colorScheme.outline,
              width: 1,
            ),
            borderRadius: BorderRadius.circular(8),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: _selectedAltTitle,
              isExpanded: true,
              itemHeight: 48,
              padding: const EdgeInsets.symmetric(horizontal: 0),
              selectedItemBuilder: (context) {
                return entries.map((e) => Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    e.key,
                    overflow: TextOverflow.ellipsis,
                  ),
                )).toList();
              },
              items: entries.map((e) => DropdownMenuItem<String>(
                value: e.key,
                child: Text(
                  e.key,
                  overflow: TextOverflow.ellipsis,
                ),
              )).toList(),
              onChanged: (value) {
                if (value != null && mounted) {
                  setState(() {
                    _selectedAltTitle = value;
                  });
                }
              },
            ),
          ),
        ),
      ],
    );
  }

  // ===== Helper methods for metadata-style header =====

  Widget _buildTypeChip(String type, ColorScheme colorScheme) {
    final isManga = type.toLowerCase() == 'man' || type.toLowerCase() == 'manga';
    final isWebNovel = type.toLowerCase() == 'wn' || type.toLowerCase() == 'webnovel';

    return Chip(
      label: Text(
        isManga ? 'MANGA' : (isWebNovel ? 'WEB NOVEL' : type.toUpperCase()),
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      ),
      backgroundColor: isManga
          ? Colors.blue
          : (isWebNovel ? Colors.purple : colorScheme.primary),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 0),
      visualDensity: VisualDensity.compact,
    );
  }

  Widget _buildStatusChip(String status, ColorScheme colorScheme) {
    Color bgColor;
    switch (status.toLowerCase()) {
      case 'ongoing':
      case 'đang cập nhật':
        bgColor = Colors.green;
        break;
      case 'completed':
      case 'hoàn thành':
        bgColor = Colors.blue;
        break;
      case 'hiatus':
      case 'tạm ngưng':
        bgColor = Colors.orange;
        break;
      default:
        bgColor = colorScheme.primary;
    }

    return Chip(
      label: Text(
        status,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      ),
      backgroundColor: bgColor,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 0),
      visualDensity: VisualDensity.compact,
    );
  }

  Widget _buildInfoChip(String label, ColorScheme colorScheme) {
    return Chip(
      label: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w500,
          color: colorScheme.onSurfaceVariant,
        ),
      ),
      backgroundColor: colorScheme.surfaceContainerHighest,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 0),
      visualDensity: VisualDensity.compact,
    );
  }

  Widget _buildInfoRow(
    IconData icon,
    String label,
    String value,
    ColorScheme colorScheme, {
    bool isMultiline = false,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: colorScheme.onSurfaceVariant),
        const SizedBox(width: 12),
        SizedBox(
          width: 100,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              color: colorScheme.onSurfaceVariant,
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
            ),
            maxLines: isMultiline ? null : 2,
            overflow: isMultiline ? TextOverflow.visible : TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  // Alternative names dropdown
  String? _selectedAltTitle;
  final Map<String, String> _altNameMap = {};

  Widget _buildDropdownAltTitles(String altTitlesRaw) {
    // Parse comma/semicolon separated alt titles into map
    _altNameMap.clear();
    final rawTitles = altTitlesRaw.split(RegExp(r'[,;，；]'));
    for (final t in rawTitles) {
      final trimmed = t.trim();
      if (trimmed.isNotEmpty) {
        _altNameMap['Tên khác: $trimmed'] = trimmed;
      }
    }

    if (_altNameMap.isEmpty) {
      return const SizedBox.shrink();
    }

    final entries = _altNameMap.entries.toList();
    final firstKey = entries.first.key;

    _selectedAltTitle ??= firstKey;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Tên khác',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            border: Border.all(
              color: Theme.of(context).colorScheme.outline,
              width: 1,
            ),
            borderRadius: BorderRadius.circular(8),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: _selectedAltTitle,
              isExpanded: true,
              itemHeight: 48,
              padding: const EdgeInsets.symmetric(horizontal: 0),
              selectedItemBuilder: (context) {
                return entries.map((e) => Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    e.key,
                    overflow: TextOverflow.ellipsis,
                  ),
                )).toList();
              },
              items: entries.map((e) => DropdownMenuItem<String>(
                value: e.key,
                child: Text(
                  e.key,
                  overflow: TextOverflow.ellipsis,
                ),
              )).toList(),
              onChanged: (value) {
                if (value != null && mounted) {
                  setState(() {
                    _selectedAltTitle = value;
                  });
                }
              },
            ),
          ),
        ),
      ],
    );
  }

  // ============================================================
  // CHAPTER LIST UI
  // ============================================================
  Widget _buildPagination() {
    if (_totalPages <= 1) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 16),
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          IconButton(
            tooltip: 'Trang đầu',
            onPressed: _currentPage > 0 ? () => _goToPage(0) : null,
            icon: const Icon(Icons.first_page),
          ),
          IconButton(
            tooltip: 'Trang trước',
            onPressed: _currentPage > 0
                ? () => _goToPage(_currentPage - 1)
                : null,
            icon: const Icon(Icons.chevron_left),
          ),
          Container(
            constraints: const BoxConstraints(minWidth: 100),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              'Trang ${_currentPage + 1} / $_totalPages',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: Theme.of(context).colorScheme.onPrimaryContainer,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Trang sau',
            onPressed: _currentPage < _totalPages - 1
                ? () => _goToPage(_currentPage + 1)
                : null,
            icon: const Icon(Icons.chevron_right),
          ),
          IconButton(
            tooltip: 'Trang cuối',
            onPressed: _currentPage < _totalPages - 1
                ? () => _goToPage(_totalPages - 1)
                : null,
            icon: const Icon(Icons.last_page),
          ),
        ],
      ),
    );
  }

  Widget _buildChapterTypeTab(String type, String label) {
    final isSelected = _selectedChapterType == type;
    final colorScheme = Theme.of(context).colorScheme;

    return InkWell(
      onTap: () => _onChapterTypeChanged(type),
      borderRadius: BorderRadius.circular(8),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 16),
        decoration: BoxDecoration(
          color: isSelected
              ? colorScheme.primary
              : colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected
                ? colorScheme.primary
                : colorScheme.outlineVariant,
            width: isSelected ? 2 : 1.5,
          ),
          boxShadow: isSelected
              ? [
            BoxShadow(
              color: colorScheme.primary.withValues(alpha: 0.3),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ]
              : null,
        ),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: isSelected
                  ? colorScheme.onPrimary
                  : colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildChaptersContent() {
    final paginated = paginatedChapters;
    final isSearchActive =
        _searchFocusNode.hasFocus || _searchController.text.isNotEmpty;

    const double controlHeight = 48;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Text(
            'Danh sách chương',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
        ),
        // Chapter Type Tabs (Man / Webnovel)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(
                child: _buildChapterTypeTab(
                  'man',
                  'Man/ (${chapterTypeCounts['man'] ?? 0})',
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildChapterTypeTab(
                  'wn',
                  'Wn (${chapterTypeCounts['wn'] ?? 0})',
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            '${filteredGroupedChapters.length} nhóm chương · '
                '${_totalPages == 0 ? 0 : _currentPage + 1}/$_totalPages trang',
              style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
            ),
          ),
        if (chapterLanguages.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SizedBox(
              height: controlHeight,
              child: Container(
                height: controlHeight,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  border: Border.all(
                    color: Theme.of(context).colorScheme.outline,
                    width: 1,
                  ),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: DropdownButtonHideUnderline(
                child: DropdownButton<String?>(
                  value: _selectedChapterLanguage,
                  isExpanded: true,
                  isDense: true,
                  itemHeight: 48,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  borderRadius: BorderRadius.circular(8),
                  hint: const Text(
                    'Lọc theo ngôn ngữ',
                    overflow: TextOverflow.ellipsis,
                  ),
                  selectedItemBuilder: (context) {
                    return [
                      const Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Tất cả ngôn ngữ',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      ...chapterLanguages.map(
                            (lang) => Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            languageFlagIcon(lang, size: 16),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                languageLabel(lang),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ];
                  },
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text(
                        'Tất cả ngôn ngữ',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    ...chapterLanguages.map(
                          (lang) => DropdownMenuItem<String?>(
                        value: lang,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            languageFlagIcon(lang, size: 16),
                            const SizedBox(width: 6),
                            Text(
                              languageLabel(lang),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  onChanged: _onChapterLanguageChanged,
                ),
              ),
            ),
          ),
        ),
        ],
        const SizedBox(height: 5),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: SizedBox(
            height: controlHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  flex: isSearchActive ? 7 : 9,
                  child: Container(
                    height: controlHeight,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: Theme.of(context).colorScheme.outline,
                        width: 1,
                      ),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String?>(
                        value: _selectedChapterSource,
                        isExpanded: true,
                        isDense: true,
                        itemHeight: 48,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        borderRadius: BorderRadius.circular(8),
                        hint: const Text(
                          'Lọc theo nguồn',
                          overflow: TextOverflow.ellipsis,
                        ),
                        selectedItemBuilder: (context) {
                          return [
                            const Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                'Tất cả nguồn',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            ...chapterSources.map(
                                  (source) => Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  source,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ];
                        },
                        items: [
                          const DropdownMenuItem<String?>(
                            value: null,
                            child: Text(
                              'Tất cả nguồn',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          ...chapterSources.map(
                                (source) => DropdownMenuItem<String?>(
                              value: source,
                              child: Text(
                                source,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ],
                        onChanged: _onChapterSourceChanged,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeInOut,
                  width: isSearchActive ? 90 : controlHeight,
                  height: controlHeight,
                  child: SizedBox(
                    height: controlHeight,
                    child: TextField(
                      controller: _searchController,
                      focusNode: _searchFocusNode,
                      textAlignVertical: TextAlignVertical.center,
                      keyboardType: TextInputType.number,
                      maxLines: 1,
                      decoration: InputDecoration(
                        border: OutlineInputBorder(
                          borderSide: BorderSide(
                            color: Theme.of(context).colorScheme.outline,
                          ),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderSide: BorderSide(
                            color: Theme.of(context).colorScheme.outline,
                          ),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderSide: BorderSide(
                            color: Theme.of(context).colorScheme.primary,
                            width: 2,
                          ),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        isDense: false,
                        constraints: const BoxConstraints(
                          minHeight: controlHeight,
                          maxHeight: controlHeight,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 12,
                        ),
                        prefixIconConstraints: const BoxConstraints(
                          minWidth: controlHeight,
                          minHeight: controlHeight,
                        ),
                        prefixIcon: isSearchActive
                            ? null
                            : Icon(
                          Icons.search,
                          size: 20,
                          color: Theme.of(
                            context,
                          ).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      style: TextStyle(
                        fontSize: 13,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                      onChanged: (value) {
                        _searchDebounce?.cancel();
                        _searchDebounce = Timer(
                          const Duration(milliseconds: 50),
                              () {
                            if (!mounted) return;
                            setState(() {
                              _searchQuery = value;
                              _currentPage = 0;
                            });
                          },
                        );
                      },
                    ),
                  ),
                ),

                const SizedBox(width: 8),
                SizedBox(
                  width: controlHeight,
                  height: controlHeight,
                  child: IconButton(
                    tooltip: _sortDescending
                        ? 'Sắp xếp tăng dần'
                        : 'Sắp xếp giảm dần',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: controlHeight,
                      height: controlHeight,
                    ),
                    onPressed: () {
                      setState(() {
                        _sortDescending = !_sortDescending;
                        _currentPage = 0;
                      });
                    },
                    icon: Icon(
                      _sortDescending
                          ? Icons.arrow_downward
                          : Icons.arrow_upward,
                      color: Theme.of(context).colorScheme.onPrimaryContainer,
                    ),
                    style: IconButton.styleFrom(
                      backgroundColor: Theme.of(
                        context,
                      ).colorScheme.primaryContainer,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (filteredGroupedChapters.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: Text('Chưa có chương nào')),
          ),
        ...paginated.entries.map((entry) {
          final chapterNumber = entry.key;
          final chapterList = entry.value;

          final chaptersBySource = <String, List<Map>>{};
          for (final chapter in chapterList) {
            if (chapter is! Map) continue;
            final sourceName = chapter['createdBy']?.toString().trim() ?? '';
            final sourceKey = sourceName.isEmpty ? 'Không rõ' : sourceName;
            chaptersBySource.putIfAbsent(sourceKey, () => <Map>[]);
            chaptersBySource[sourceKey]!.add(Map.from(chapter));
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Text(
                  'Ch. ${_formatChapterNumber(chapterNumber)}',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              ...chaptersBySource.entries.map((sourceEntry) {
                final sourceName = sourceEntry.key;
                final sourceChapters = sourceEntry.value;
                final authorNames = sourceChapters
                    .map((chapter) => chapter['author']?.toString().trim() ?? '')
                    .where((author) => author.isNotEmpty)
                    .toSet();

                return Container(
                  margin: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: Theme.of(context).cardColor,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Theme.of(context)
                            .shadowColor
                            .withValues(alpha: 0.05),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
                        child: Row(
                          children: [
                            Icon(
                              Icons.source_outlined,
                              size: 17,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Text(
                                sourceName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                        ),
                      ),
                      Divider(
                        height: 1,
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
                      ...sourceChapters.asMap().entries.map((chapterEntry) {
                        final chapter = chapterEntry.value;
                        final isRead = chapter['isRead'] == true;
                        final chapterId = chapter['id'];
                        final commentCount = chapterId != null
                            ? _chapterCommentCounts[(chapterId as num).toInt()] ?? 0
                            : 0;
                        final author = chapter['author']?.toString().trim() ?? '';
                        final chapterLang = chapter['language']?.toString();

                        return Column(
                          children: [
                            if (chapterEntry.key > 0)
                              Divider(
                                height: 1,
                                indent: 14,
                                endIndent: 14,
                                color: Theme.of(context)
                                    .colorScheme
                                    .outlineVariant,
                              ),
                            ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 2,
                              ),
                              leading: languageFlagIcon(chapterLang, size: 20),
                              title: Text(
                                chapter['title']?.toString() ??
                                    'Không có tiêu đề',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: isRead
                                      ? Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant
                                      : Theme.of(context).colorScheme.onSurface,
                                  decoration: isRead
                                      ? TextDecoration.lineThrough
                                      : null,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (author.isNotEmpty)
                                    Text(
                                      '$author',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  if (commentCount > 0)
                                    Text(
                                      '$commentCount bình luận',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurfaceVariant,
                                      ),
                                    ),
                                ],
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (commentCount > 0)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 8),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.comment_outlined,
                                            size: 16,
                                            color: Theme.of(context)
                                                .colorScheme
                                                .onSurfaceVariant,
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            commentCount > 99
                                                ? '99+'
                                                : commentCount.toString(),
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .onSurfaceVariant,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  Icon(
                                    isRead
                                        ? Icons.done
                                        : Icons.arrow_forward_ios_rounded,
                                    size: 16,
                                    color: isRead
                                        ? Colors.green
                                        : Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                                ],
                              ),
                              onTap: () => _openChapter(chapter),
                            ),
                          ],
                        );
                      }),
                    ],
                  ),
                );
              }),
            ],
          );
        }),
        _buildPagination(),
        const SizedBox(height: 20),
      ],
    );
  }

  // ============================================================
  // RESPONSIVE LAYOUT
  // ============================================================
  Widget _buildWindowsLayout() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 4,
          child: Column(
            children: [
              Expanded(
                child: RefreshIndicator(
                  onRefresh: init,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.only(bottom: 24),
                    children: [_buildStoryInformationContent()],
                  ),
                ),
              ),
            ],
          ),
        ),
        const VerticalDivider(width: 1, thickness: 1),
        Expanded(
          flex: 5,
          child: RefreshIndicator(
            onRefresh: init,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(bottom: 24),
              children: [_buildChaptersContent()],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMobileLayout() {
    return RefreshIndicator(
      onRefresh: init,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          const Divider(),
          _buildStoryInformationContent(),
          _buildChaptersContent(),
        ],
      ),
    );
  }

  // ============================================================
  // DOWNLOAD BUTTON AND PROGRESS
  // ============================================================
  Widget _buildDownloadButton() {
    final progress = _downloadNotifier.value;
    final service = StoryDownloadService.instance;
    final active = service.isDownloading(widget.storyId);
    final paused = progress.isPaused || service.isPaused(widget.storyId);
    if (active || progress.isDownloading || paused) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!paused)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: SizedBox(
                width: 32,
                height: 32,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CircularProgressIndicator(
                      strokeWidth: 2.5,
                      value: downloadProgress > 0 ? downloadProgress : null,
                    ),
                    if (progress.total > 0)
                      Text(
                        '${progress.percent}',
                        style: const TextStyle(fontSize: 8),
                      ),
                  ],
                ),
              ),
            ),
          IconButton(
            tooltip: paused ? 'Tiếp tục tải' : 'Tạm dừng tải',
            onPressed: _isOffline
                ? null
                : paused
                ? _resumeDownload
                : _pauseDownload,
            icon: Icon(paused ? Icons.play_arrow_rounded : Icons.pause_rounded),
          ),
          IconButton(
            tooltip: 'Hủy tải',
            onPressed: _isOffline || downloadActionLoading
                ? null
                : _cancelDownload,
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isDownloaded && !_isOffline)
          IconButton(
            tooltip: 'Cập nhật truyện offline',
            onPressed: downloadActionLoading ? null : _downloadStory,
            icon: const Icon(Icons.refresh),
          ),
        IconButton(
          tooltip: _isOffline
              ? 'Đang ở chế độ offline'
              : isDownloaded
              ? 'Xóa bản tải offline'
              : 'Tải truyện offline',
          onPressed: _isOffline || downloadActionLoading
              ? null
              : isDownloaded
              ? _showDeleteDownloadDialog
              : _downloadStory,
          icon: downloadActionLoading
              ? const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
              : Icon(
            isDownloaded ? Icons.download_done : Icons.download_outlined,
            color: isDownloaded ? Colors.green : null,
          ),
        ),
      ],
    );
  }

  Widget _buildDownloadProgressBanner() {
    final progress = _downloadNotifier.value;
    final active = StoryDownloadService.instance.isDownloading(widget.storyId);
    final paused = progress.isPaused || _isDownloadPaused;
    final hasStatus = downloadStatus.isNotEmpty;
    if (!active && !downloadLoading && !hasStatus) {
      return const SizedBox.shrink();
    }
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    paused
                        ? 'Đã tạm dừng tải'
                        : downloadStatus.isEmpty
                        ? 'Đang tải truyện...'
                        : downloadStatus,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (!paused && active && progress.total > 0)
                  Text('${progress.completed}/${progress.total}'),
                if (!paused && active && progress.total > 0)
                  const SizedBox(width: 8),
                if (!paused && active && progress.total > 0)
                  Text('${progress.percent}%'),
              ],
            ),
            if (active && !paused) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: progress.total > 0 ? progress.progress : null,
              ),
            ],
            if (active && !paused && progress.current.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                'Đang xử lý: ${progress.current}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (progress.isCancelled) ...[
              const SizedBox(height: 4),
              const Text('Tác vụ tải đã bị hủy.'),
            ],
            if (progress.error != null) ...[
              const SizedBox(height: 4),
              Text(
                progress.error!,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                  fontSize: 12,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ============================================================
  // BUILD
  // ============================================================
  @override
  Widget build(BuildContext context) {
    if (storyLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (story.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Chi tiết truyện')),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.menu_book, size: 48),
              const SizedBox(height: 12),
              const Text('Không thể tải dữ liệu truyện.'),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () {
                  setState(() {
                    storyLoading = true;
                  });
                  init();
                },
                child: const Text('Thử lại'),
              ),
            ],
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(
          story['title']?.toString() ?? '',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [_buildDownloadButton()],
      ),
      body: Column(
        children: [
          _buildDownloadProgressBanner(),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isWindows =
                    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
                final useTwoColumns = isWindows && constraints.maxWidth >= 900;
                if (useTwoColumns) {
                  return _buildWindowsLayout();
                }
                return _buildMobileLayout();
              },
            ),
          ),
        ],
      ),
    );
  }
}
