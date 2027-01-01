import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:novel_app/config/api_config.dart';
import 'package:novel_app/models/Metadata.dart';
import 'package:novel_app/models/StoryVersionDTO.dart';
import 'package:novel_app/screens/chapter_list_screen.dart';
import 'package:novel_app/services/cover_cache_manager.dart';
import 'package:novel_app/services/story_fetcher.dart';
import 'package:novel_app/widget/expand_text.dart';

class MetadataDetailScreen extends StatefulWidget {
  final int metadataId;

  const MetadataDetailScreen({super.key, required this.metadataId});

  @override
  State<MetadataDetailScreen> createState() => _MetadataDetailScreenState();
}

class _MetadataDetailScreenState extends State<MetadataDetailScreen> {
  Map<String, dynamic>? metadataDetail;
  List<StoryVersionDTO> versions = [];
  bool isLoading = true;
  String? error;

  @override
  void initState() {
    super.initState();
    _loadMetadataDetail();
  }

  Future<void> _loadMetadataDetail() async {
    setState(() {
      isLoading = true;
      error = null;
    });

    try {
      final detail = await StoryFetcher().fetchMetadataDetail(widget.metadataId);
      final versionList = await StoryFetcher().fetchStoriesByMetadataId(widget.metadataId);

      if (!mounted) return;

      setState(() {
        metadataDetail = detail;
        versions = versionList;
        isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        isLoading = false;
        error = e.toString();
      });
    }
  }

  List<StoryVersionDTO> get mangaVersions =>
      versions.where((v) => v.isManga).toList();

  List<StoryVersionDTO> get webNovelVersions =>
      versions.where((v) => v.isWebNovel).toList();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Chi tiết Metadata'),
        actions: [
          if (!isLoading && metadataDetail != null)
            IconButton(
              icon: const Icon(Icons.refresh),
              onPressed: _loadMetadataDetail,
              tooltip: 'Làm mới',
            ),
        ],
      ),
      body: _buildBody(colorScheme),
    );
  }

  Widget _buildBody(ColorScheme colorScheme) {
    if (isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.error_outline,
                size: 48,
                color: colorScheme.error,
              ),
              const SizedBox(height: 12),
              const Text(
                'Không thể tải thông tin',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
              ),
              const SizedBox(height: 8),
              Text(
                error!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _loadMetadataDetail,
                child: const Text('Thử lại'),
              ),
            ],
          ),
        ),
      );
    }

    if (metadataDetail == null) {
      return const Center(child: Text('Không tìm thấy dữ liệu'));
    }

    final metadata = Metadata.fromJson(Map<String, dynamic>.from(metadataDetail!));

    return CustomScrollView(
      slivers: [
        _buildHeaderSliver(metadata, colorScheme),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildMetadataInfo(metadata, colorScheme),
                const SizedBox(height: 24),
                _buildVersionsSection(colorScheme),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHeaderSliver(Metadata metadata, ColorScheme colorScheme) {
    final coverUrl = metadata.coverUrl?.isNotEmpty == true
        ? '${ApiConfig.coverImage}/${metadata.coverUrl}'
        : '';

    return SliverAppBar(
      expandedHeight: 280,
      pinned: true,
      automaticallyImplyLeading: false,
      flexibleSpace: FlexibleSpaceBar(
        background: Stack(
          fit: StackFit.expand,
          children: [
            if (coverUrl.isNotEmpty)
              CachedNetworkImage(
                cacheManager: CoverCacheManager.instance,
                imageUrl: coverUrl,
                fit: BoxFit.cover,
                placeholder: (context, url) => Container(
                  color: colorScheme.surfaceContainerHighest,
                  child: const Center(child: CircularProgressIndicator()),
                ),
                errorWidget: (context, url, error) => Container(
                  color: colorScheme.surfaceContainerHighest,
                  child: const Icon(Icons.broken_image, size: 48),
                ),
              )
            else
              Container(
                color: colorScheme.surfaceContainerHighest,
                child: const Center(child: Icon(Icons.book, size: 48)),
              ),
            Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.7),
                  ],
                ),
              ),
            ),
            Positioned(
              bottom: 16,
              left: 16,
              right: 16,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    metadata.title ?? 'Không có tiêu đề',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                      shadows: [
                        Shadow(
                          blurRadius: 4,
                          color: Colors.black,
                          offset: Offset(0, 2),
                        ),
                      ],
                    ),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      if (metadata.type?.isNotEmpty == true)
                        _buildTypeChip(metadata.type!, colorScheme),
                      if (metadata.status?.isNotEmpty == true)
                        _buildStatusChip(metadata.status!, colorScheme),
                      if (metadata.year != null)
                        _buildInfoChip('Năm: ${metadata.year}', colorScheme),
                      if (metadata.provider?.isNotEmpty == true)
                        _buildInfoChip('Nguồn: ${metadata.provider}', colorScheme),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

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

  Widget _buildMetadataInfo(Metadata metadata, ColorScheme colorScheme) {
    return ExpansionTile(
      initiallyExpanded: false,
      tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      childrenPadding: const EdgeInsets.all(16),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      title: const Text(
        'Thông tin chi tiết',
        style: TextStyle(fontWeight: FontWeight.w600),
      ),
      leading: const Icon(Icons.info_outline_rounded),
      children: [
        Card(
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (metadata.author?.isNotEmpty == true) ...[
                  _buildInfoRow(
                    Icons.person_outline,
                    'Tác giả',
                    metadata.author!,
                    colorScheme,
                  ),
                  const Divider(height: 24),
                ],
                if (metadata.description?.isNotEmpty == true) ...[
                  const Text(
                    'Mô tả',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ExpandableText(text: metadata.description!),
                  const SizedBox(height: 16),
                ],
                if (metadata.genres?.isNotEmpty == true) ...[
                  _buildInfoRow(
                    Icons.local_offer_outlined,
                    'Thể loại',
                    metadata.genres!,
                    colorScheme,
                    isMultiline: true,
                  ),
                  const Divider(height: 24),
                ],
                if (metadata.altTitles?.isNotEmpty == true) ...[
                  _buildInfoRow(
                    Icons.translate,
                    'Tên khác',
                    metadata.altTitles!,
                    colorScheme,
                  ),
                  const Divider(height: 24),
                ],
                if (metadata.country?.isNotEmpty == true) ...[
                  _buildInfoRow(
                    Icons.public,
                    'Quốc gia',
                    metadata.country!,
                    colorScheme,
                  ),
                  const Divider(height: 24),
                ],
                if (metadata.mediaType?.isNotEmpty == true) ...[
                  _buildInfoRow(
                    Icons.tv,
                    'Loại phương tiện',
                    metadata.mediaType!,
                    colorScheme,
                  ),
                  const Divider(height: 24),
                ],
                if (metadata.contentRating?.isNotEmpty == true) ...[
                  _buildInfoRow(
                    Icons.shield_outlined,
                    'Độ tuổi',
                    metadata.contentRating!,
                    colorScheme,
                  ),
                  const Divider(height: 24),
                ],
                if (metadata.chapterCount != null && metadata.chapterCount! > 0) ...[
                  _buildInfoRow(
                    Icons.menu_book,
                    'Số chương',
                    metadata.chapterCount.toString(),
                    colorScheme,
                  ),
                  const Divider(height: 24),
                ],
                if (metadata.lastChapter?.isNotEmpty == true) ...[
                  _buildInfoRow(
                    Icons.bookmark,
                    'Chương mới nhất',
                    metadata.lastChapter!,
                    colorScheme,
                  ),
                  const Divider(height: 24),
                ],
                if (metadata.rating != null) ...[
                  _buildInfoRow(
                    Icons.star,
                    'Đánh giá',
                    metadata.rating!.toStringAsFixed(1),
                    colorScheme,
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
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

  Widget _buildVersionsSection(ColorScheme colorScheme) {
    return DefaultTabController(
      length: 2,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.layers, color: colorScheme.primary, size: 24),
              const SizedBox(width: 8),
              Text(
                'Các phiên bản (${versions.length})',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: colorScheme.onSurface,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TabBar(
            labelColor: colorScheme.primary,
            unselectedLabelColor: colorScheme.onSurfaceVariant,
            indicatorColor: colorScheme.primary,
            tabs: [
              Tab(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.menu_book, size: 18),
                    const SizedBox(width: 6),
                    Text('MANGA (${mangaVersions.length})'),
                  ],
                ),
              ),
              Tab(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.book, size: 18),
                    const SizedBox(width: 6),
                    Text('WEB NOVEL (${webNovelVersions.length})'),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: (mangaVersions.length > webNovelVersions.length
                    ? mangaVersions.length
                    : webNovelVersions.length) *
                88.0 +
                20,
            child: TabBarView(
              children: [
                _buildVersionTabList(mangaVersions, Colors.blue, colorScheme),
                _buildVersionTabList(webNovelVersions, Colors.purple, colorScheme),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVersionTabList(
      List<StoryVersionDTO> versionList, Color groupColor, ColorScheme colorScheme) {
    if (versionList.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.layers_outlined,
                size: 48,
                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
              ),
              const SizedBox(height: 12),
              Text(
                'Chưa có phiên bản nào',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Metadata này chưa có truyện loại này được duyệt.',
                style: TextStyle(
                  fontSize: 13,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return ListView.separated(
      padding: EdgeInsets.zero,
      itemCount: versionList.length,
      separatorBuilder: (_, __) => Divider(
        height: 1,
        indent: 56,
        color: colorScheme.outlineVariant,
      ),
      itemBuilder: (context, index) {
        final version = versionList[index];
        return _buildVersionItem(version, groupColor, colorScheme);
      },
    );
  }

  Widget _buildVersionItem(
    StoryVersionDTO version,
    Color groupColor,
    ColorScheme colorScheme,
  ) {
    return InkWell(
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ChapterListScreen(
              storyId: version.id,
              storyTitle: version.title,
              coverUrl: version.coverUrl?.isNotEmpty == true
                  ? '${ApiConfig.coverImage}/${version.coverUrl}'
                  : null,
              sourceName: version.sourceName,
            ),
          ),
        );
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: CachedNetworkImage(
                cacheManager: CoverCacheManager.instance,
                width: 44,
                height: 66,
                fit: BoxFit.cover,
                imageUrl: version.coverUrl?.isNotEmpty == true
                    ? '${ApiConfig.coverImage}/${version.coverUrl}'
                    : '',
                placeholder: (context, url) => Container(
                  width: 44,
                  height: 66,
                  color: colorScheme.surfaceContainerHighest,
                ),
                errorWidget: (context, url, error) => Container(
                  width: 44,
                  height: 66,
                  color: colorScheme.surfaceContainerHighest,
                  child: const Icon(Icons.book, size: 20),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    version.title,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      if (version.sourceName?.isNotEmpty == true)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: groupColor.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            version.sourceName!,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: groupColor,
                            ),
                          ),
                        ),
                      const SizedBox(width: 8),
                    ],
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right,
              color: colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}