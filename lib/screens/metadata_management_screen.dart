import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:novel_app/config/api_config.dart';
import 'package:novel_app/services/story_fetcher.dart';

import '../models/Metadata.dart';

class MetadataManagementScreen extends StatefulWidget {
  final int userId;

  const MetadataManagementScreen({super.key, required this.userId});

  @override
  State<MetadataManagementScreen> createState() =>
      _MetadataManagementScreenState();
}

class _MetadataManagementScreenState
    extends State<MetadataManagementScreen> {
  List<Metadata> _metadataList = [];
  final Map<int, List<Map<String, dynamic>>> _storiesByMetadata = {};
  final Map<int, List<Map<String, dynamic>>> _chaptersByStory = {};
  final Set<int> _expandedMetadata = {};
  final Set<int> _expandedStories = {};
  bool _isLoading = true;
  String? _error;
  bool _groupByAuthor = false;

  @override
  void initState() {
    super.initState();
    _loadMetadataList();
  }

  Future<void> _loadMetadataList() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final result = await StoryFetcher().fetchMetadataList(page: 0, size: 100);
      if (!mounted) return;
      setState(() {
        _metadataList = result.content;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _loadStoriesForMetadata(int metadataId) async {
    try {
      final stories =
      await StoryFetcher().fetchStoriesByMetadataId(metadataId);
      if (!mounted) return;
      setState(() {
        _storiesByMetadata[metadataId] = stories
            .map((s) => {
          'id': s.id,
          'title': s.title,
          'coverUrl': s.coverUrl,
          'provider': s.provider,
          'status': s.status,
          'sourceName': s.sourceName,
          'sourceUrl': s.sourceUrl,
          'type': s.type,
        })
            .toList();
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Không tải được danh sách truyện: $e')),
      );
    }
  }

  Future<void> _loadChaptersForStory(int storyId) async {
    try {
      final storyData = await StoryFetcher().fetchStory(storyId);
      final rawChapters = storyData['chapters'];
      if (!mounted) return;
      setState(() {
        _chaptersByStory[storyId] = rawChapters is List
            ? rawChapters
            .whereType<Map>()
            .map((chapter) => Map<String, dynamic>.from(chapter))
            .toList()
            : [];
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Không tải được danh sách chương: $e')),
      );
    }
  }

  Future<void> _confirmDeleteMetadata(int metadataId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Xoá metadata'),
        content: const Text(
          'Bạn có chắc muốn xoá metadata này? Toàn bộ truyện và chapter thuộc metadata này cũng sẽ bị xoá.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Hủy'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Xoá', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await StoryFetcher().deleteMetadata(metadataId, widget.userId);
      _expandedMetadata.remove(metadataId);
      _storiesByMetadata.remove(metadataId);
      await _loadMetadataList();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Đã xoá metadata')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Không thể xoá metadata: $e')));
    }
  }

  Future<void> _confirmDeleteStory(int storyId, int metadataId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Xoá truyện'),
        content: const Text('Bạn có chắc muốn xoá truyện này?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Hủy'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Xoá', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await StoryFetcher().deleteStory(storyId, widget.userId);
      _expandedStories.remove(storyId);
      _chaptersByStory.remove(storyId);
      final current = _storiesByMetadata[metadataId];
      if (current != null) {
        current.removeWhere((s) => s['id'] == storyId);
        if (!mounted) return;
        setState(() {
          _storiesByMetadata[metadataId] = List.from(current);
        });
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Đã xoá truyện')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Không thể xoá truyện: $e')));
    }
  }

  Future<void> _confirmDeleteChapter(int chapterId, int storyId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Xoá chapter'),
        content: const Text('Bạn có chắc muốn xoá chapter này?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Hủy'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Xoá', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final res = await http.delete(
        Uri.parse('${ApiConfig.api}/chapters/$chapterId'),
        headers: {'userId': widget.userId.toString()},
      );
      if (res.statusCode != 200 && res.statusCode != 204) {
        throw Exception('HTTP ${res.statusCode}');
      }
      final current = _chaptersByStory[storyId];
      if (current != null) {
        current.removeWhere((c) => c['id'] == chapterId);
        if (!mounted) return;
        setState(() {
          _chaptersByStory[storyId] = List.from(current);
        });
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Đã xoá chapter')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Không thể xoá chapter: $e')));
    }
  }

  void _toggleMetadata(int metadataId) {
    if (_expandedMetadata.contains(metadataId)) {
      setState(() {
        _expandedMetadata.remove(metadataId);
      });
    } else {
      setState(() {
        _expandedMetadata.add(metadataId);
      });
      if (_storiesByMetadata[metadataId] == null) {
        _loadStoriesForMetadata(metadataId);
      }
    }
  }

  void _toggleStory(int storyId, int metadataId) {
    if (_expandedStories.contains(storyId)) {
      setState(() {
        _expandedStories.remove(storyId);
      });
    } else {
      setState(() {
        _expandedStories.add(storyId);
      });
      if (_chaptersByStory[storyId] == null) {
        _loadChaptersForStory(storyId);
      }
    }
  }

  List<Metadata> _getSortedMetadata() {
    final sorted = List<Metadata>.from(_metadataList);
    if (_groupByAuthor) {
      sorted.sort((a, b) {
        final authorA = a.author ?? '';
        final authorB = b.author ?? '';
        return authorA.compareTo(authorB);
      });
    }
    return sorted;
  }

  String _authorLabel(Metadata metadata) {
    final author = metadata.author;
    if (author == null || author.isEmpty) return 'Không rõ tác giả';
    return author;
  }

  Widget _coverWidget(String? url, {double width = 50, double height = 70}) {
    if (url == null || url.isEmpty) {
      return SizedBox(
        width: width,
        height: height,
        child: const Icon(Icons.book, size: 30),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: CachedNetworkImage(
        imageUrl: '${ApiConfig.coverImage}/$url',
        width: width,
        height: height,
        fit: BoxFit.cover,
        placeholder: (_, __) => SizedBox(
          width: width,
          height: height,
          child: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
        ),
        errorWidget: (_, __, ___) => SizedBox(
          width: width,
          height: height,
          child: const Icon(Icons.book, size: 30),
        ),
      ),
    );
  }

  Widget _buildMetadataCard(Metadata metadata) {
    final id = metadata.id;
    final title = metadata.title ?? 'Không tên';
    final author = metadata.author ?? 'Không rõ';
    final provider = metadata.provider ?? '';
    final status = metadata.status ?? '';
    final coverUrl = metadata.coverUrl;
    final chapterCount = metadata.chapterCount?.toString() ?? '0';
    final isExpanded = id != null && _expandedMetadata.contains(id);
    final stories = id != null ? _storiesByMetadata[id] : null;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            leading: _coverWidget(coverUrl),
            title: Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w600),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              '$author  •  $provider  •  $status  •  $chapterCount chương',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: Icon(
                    isExpanded ? Icons.expand_less : Icons.expand_more,
                    size: 20,
                  ),
                  onPressed: id != null ? () => _toggleMetadata(id) : null,
                ),
                IconButton(
                  icon: const Icon(Icons.delete, color: Colors.red, size: 20),
                  tooltip: 'Xoá metadata',
                  onPressed: id != null ? () => _confirmDeleteMetadata(id) : null,
                ),
              ],
            ),
            onTap: id != null ? () => _toggleMetadata(id) : null,
          ),
          if (isExpanded)
            Container(
              margin: const EdgeInsets.only(left: 16, right: 16, bottom: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 8, bottom: 6, top: 8),
                    child: Text(
                      'Truyện (${stories?.length ?? 0})',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey[600],
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  if (stories == null)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Center(
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  else if (stories.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Center(child: Text('Không có truyện')),
                    )
                  else
                    ...stories.map((story) => _buildStoryTile(story, id)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildStoryTile(Map<String, dynamic> story, int metadataId) {
    final id = story['id'] as int;
    final title = story['title']?.toString() ?? 'Không tên';
    final coverUrl = story['coverUrl']?.toString();
    final provider = story['sourceName']?.toString() ?? '';
    final status = story['status']?.toString() ?? '';
    final isExpanded = _expandedStories.contains(id);
    final chapters = _chaptersByStory[id];

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            leading: _coverWidget(coverUrl, width: 40, height: 55),
            title: Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w500),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              '$provider  •  $status',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: Icon(
                    isExpanded ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                  ),
                  onPressed: () => _toggleStory(id, metadataId),
                ),
                IconButton(
                  icon: const Icon(Icons.delete, color: Colors.red, size: 18),
                  tooltip: 'Xoá truyện',
                  onPressed: () => _confirmDeleteStory(id, metadataId),
                ),
              ],
            ),
            onTap: () => _toggleStory(id, metadataId),
          ),
          if (isExpanded)
            Container(
              margin: const EdgeInsets.only(left: 16, right: 16, bottom: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(
                      left: 8,
                      bottom: 6,
                      top: 8,
                    ),
                    child: Text(
                      'Chương (${chapters?.length ?? 0})',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey[600],
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  if (chapters == null)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Center(
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  else if (chapters.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Center(child: Text('Không có chapter')),
                    )
                  else
                    _buildChapterGridView(chapters, id),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildChapterGridView(List<dynamic> chapters, int storyId) {
    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final chapter in chapters) {
      final map = Map<String, dynamic>.from(chapter);
      // Nhóm theo tác giả của chapter, không phải nguồn crawl (createdBy).
      final rawAuthor = map['author']?.toString().trim() ?? '';
      final author = rawAuthor.isEmpty ? 'Không rõ tác giả' : rawAuthor;
      grouped.putIfAbsent(author, () => []).add(map);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: grouped.entries.map((entry) {
        final author = entry.key;
        final authorChapters = entry.value;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 8, bottom: 6, top: 8),
              child: Text(
                '$author (${authorChapters.length} chapters)',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey[700],
                ),
              ),
            ),
            LayoutBuilder(
              builder: (context, constraints) {
                const spacing = 6.0;
                final itemWidth = (constraints.maxWidth - spacing) / 2;

                return Wrap(
                  spacing: spacing,
                  runSpacing: 6,
                  children: authorChapters.map((chapter) {
                    final chapterId = chapter['id'] as int?;
                    final chapterNumber =
                        chapter['chapterNumber']?.toString() ?? '?';
                    final title = chapter['title']?.toString() ?? 'Không tên';

                    return InkWell(
                      onTap: chapterId != null
                          ? () => _confirmDeleteChapter(chapterId, storyId)
                          : null,
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        width: itemWidth,
                        height: 48,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.grey[100],
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: Colors.grey[300]!),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Ch.$chapterNumber',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.blue[700],
                                    ),
                                  ),
                                  Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 10),
                                  ),
                                ],
                              ),
                            ),
                            if (chapterId != null)
                              InkWell(
                                onTap: () =>
                                    _confirmDeleteChapter(chapterId, storyId),
                                borderRadius: BorderRadius.circular(4),
                                child: const Padding(
                                  padding: EdgeInsets.all(2),
                                  child: Icon(
                                    Icons.delete_outline,
                                    color: Colors.red,
                                    size: 14,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                );
              },
            ),
            const Divider(height: 14),
          ],
        );
      }).toList(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Quản lý Metadata'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loadMetadataList,
            tooltip: 'Làm mới',
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(_error!),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: _loadMetadataList,
              child: const Text('Thử lại'),
            ),
          ],
        ),
      )
          : _metadataList.isEmpty
          ? const Center(child: Text('Không có metadata nào'))
          : ListView.builder(
        itemCount: _getSortedMetadata().length,
        itemBuilder: (context, index) {
          final metadata = _getSortedMetadata()[index];
          if (_groupByAuthor) {
            final author = _authorLabel(metadata);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (index == 0 ||
                    _authorLabel(
                        _getSortedMetadata()[index - 1]) !=
                        author)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Text(
                      author,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: Colors.deepPurple,
                      ),
                    ),
                  ),
                _buildMetadataCard(metadata),
              ],
            );
          }
          return _buildMetadataCard(metadata);
        },
      ),
    );
  }
}
