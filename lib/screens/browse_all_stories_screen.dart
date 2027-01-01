import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:novel_app/config/api_config.dart';
import 'package:novel_app/models/Metadata.dart';
import 'package:novel_app/screens/metadata_detail_screen.dart';
import 'package:novel_app/services/cover_cache_manager.dart';
import 'package:novel_app/services/story_fetcher.dart';

class BrowseAllStoriesScreen extends StatefulWidget {
  const BrowseAllStoriesScreen({super.key});

  @override
  State<BrowseAllStoriesScreen> createState() => _BrowseAllStoriesScreenState();
}

class _BrowseAllStoriesScreenState extends State<BrowseAllStoriesScreen> {
  final ScrollController _scrollController = ScrollController();
  final StoryFetcher _storyFetcher = StoryFetcher();
  static const int _pageSize = 20;
  bool _isLoading = false;
  bool _hasMore = true;
  bool _initialLoading = true;
  String? _errorMessage;

  int _page = 0;
  int? _totalElements;
  final Set<int> _loadedMetadataIds = {};
  final List<Metadata> _allMetadata = [];

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _loadMetadataPage(0);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients || !_hasMore || _isLoading) {
      return;
    }
    if (_scrollController.position.extentAfter < 200) {
      _loadMetadataPage(_page + 1);
    }
  }

  Future<void> _loadMetadataPage(int page) async {
    if (_isLoading || !_hasMore) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      final result = await _storyFetcher.fetchMetadataList(page: page, size: _pageSize);
      if (!mounted) return;
      final metadataList = result.content;
      final newMetadata = <Metadata>[];
      for (final meta in metadataList) {
        final id = meta.id;
        if (id != null && _loadedMetadataIds.add(id)) {
          newMetadata.add(meta);
        }
      }
      setState(() {
        _allMetadata.addAll(newMetadata);
        _page = result.page;
        _totalElements = result.totalElements;
        _hasMore = !result.last;
        _initialLoading = false;
      });
    } catch (e) {
      debugPrint('Lỗi tải trang truyện $page: $e');
      if (!mounted) return;
      setState(() {
      _errorMessage = 'Không thể tải metadata. Vui lòng thử lại.';
      _initialLoading = false;
    });
  } finally {
    if (mounted) {
      setState(() {
        _isLoading = false;
      });
    }
  }
}

  void _retryLoading() {
    if (_isLoading) return;
    if (_allMetadata.isEmpty) {
      _hasMore = true;
      _loadMetadataPage(0);
    } else {
      _hasMore = true;
      _loadMetadataPage(_page + 1);
    }
  }

  void _onMetadataTap(Metadata metadata) {
    final id = metadata.id;
    if (id == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => MetadataDetailScreen(metadataId: id)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Tất cả metadata'),
            Text(
              _totalElements == null
                  ? 'Đang tải số lượng...'
                  : 'Tổng $_totalElements metadata',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_initialLoading && _allMetadata.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_allMetadata.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_errorMessage ?? 'Chưa có metadata nào'),
              if (_errorMessage != null) ...[
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: _retryLoading,
                  child: const Text('Thử lại'),
                ),
              ],
            ],
          ),
        ),
      );
    }
    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.all(16),
      itemCount: _allMetadata.length + 1,
      itemBuilder: (context, index) {
        if (index < _allMetadata.length) {
          return _buildMetadataItem(_allMetadata[index]);
        }
        if (_errorMessage != null && !_isLoading) {
          return Padding(
            padding: const EdgeInsets.all(16),
            child: Center(
              child: TextButton(
                onPressed: _retryLoading,
                child: const Text('Tải thêm thất bại. Thử lại'),
              ),
            ),
          );
        }
        if (_isLoading) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (!_hasMore && _allMetadata.isNotEmpty) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Column(
              children: [
                const Icon(
                  Icons.check_circle_outline,
                  size: 28,
                  color: Colors.grey,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Bạn đã xem hết danh sách metadata',
                  style: TextStyle(fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: 4),
                Text(
                  'Đã tải ${_allMetadata.length}'
                  '${_totalElements != null ? ' / $_totalElements' : ''} metadata',
                  style: const TextStyle(color: Colors.grey, fontSize: 13),
                ),
              ],
            ),
          );
        }
        return const SizedBox.shrink();
      },
    );
  }

  Widget _buildMetadataItem(Metadata metadata) {
    final title = metadata.title ?? 'Chưa có tên';
    final rawCover = metadata.coverUrl ?? '';
    final cover = rawCover.trim();
    final imageUrl = cover.isEmpty ? '' : '${ApiConfig.coverImage}/$cover';
    final creator = metadata.provider?.trim();
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsets.all(8),
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: imageUrl.isEmpty
              ? const SizedBox(width: 60, height: 80, child: Icon(Icons.book))
              : CachedNetworkImage(
                  cacheManager: CoverCacheManager.instance,
                  imageUrl: imageUrl,
                  width: 60,
                  height: 80,
                  fit: BoxFit.cover,
                  errorWidget: (_, __, ___) => const SizedBox(
                    width: 60,
                    height: 80,
                    child: Icon(Icons.book),
                  ),
                ),
        ),
        title: Text(title, maxLines: 3, overflow: TextOverflow.ellipsis),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (creator != null && creator.isNotEmpty)
              Text(
                'Nguồn: $creator',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
              ),
            if (metadata.year != null)
              Text(
                'Năm: ${metadata.year}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
              ),
          ],
        ),
        onTap: () => _onMetadataTap(metadata),
      ),
    );
  }
}
