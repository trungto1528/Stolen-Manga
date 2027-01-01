import 'dart:async';

import 'package:flutter/material.dart';
import 'package:novel_app/models/ChapterDTO.dart';
import 'package:novel_app/services/story_fetcher.dart';
import 'package:novel_app/screens/chapter_reader_screen.dart';

class ChapterListScreen extends StatefulWidget {
  final int storyId;
  final String storyTitle;
  final String? coverUrl;
  final String? sourceName;

  const ChapterListScreen({
    super.key,
    required this.storyId,
    required this.storyTitle,
    this.coverUrl,
    this.sourceName,
  });

  @override
  State<ChapterListScreen> createState() => _ChapterListScreenState();
}

class _ChapterListScreenState extends State<ChapterListScreen> {
  List<ChapterDTO> chapters = [];
  bool isLoading = true;
  String? error;
  int? userId;

  @override
  void initState() {
    super.initState();
    _loadChapters();
  }

  Future<void> _loadChapters() async {
    setState(() {
      isLoading = true;
      error = null;
    });

    try {
      final list = await StoryFetcher().fetchChapterList(widget.storyId);
      if (!mounted) return;
      setState(() {
        chapters = list;
        isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        error = e.toString();
        isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.storyTitle,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loadChapters,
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
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.error_outline,
                size: 48,
                color: colorScheme.error,
              ),
              const SizedBox(height: 12),
              Text(
                'Không thể tải danh sách chương',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                error!,
                style: TextStyle(
                  fontSize: 13,
                  color: colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: _loadChapters,
                child: const Text('Thử lại'),
              ),
            ],
          ),
        ),
      );
    }

    if (chapters.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.menu_book_outlined,
              size: 48,
              color: colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 12),
            Text(
              'Chưa có chương nào',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: chapters.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final chapter = chapters[index];
        return ListTile(
          leading: CircleAvatar(
            radius: 18,
            backgroundColor: colorScheme.primaryContainer,
              child: Text(
                chapter.chapterNumber.isNotEmpty ? chapter.chapterNumber : '?',
                style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: colorScheme.onPrimaryContainer,
              ),
            ),
          ),
          title: Text(
            chapter.title.isNotEmpty ? chapter.title : 'Chương ${chapter.chapterNumber}',
            style: const TextStyle(fontWeight: FontWeight.w500),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: chapter.language?.isNotEmpty == true
              ? Text(
                  'Ngôn ngữ: ${chapter.language}',
                  style: TextStyle(
                    fontSize: 12,
                    color: colorScheme.onSurfaceVariant,
                  ),
                )
              : null,
          trailing: chapter.isRead
              ? Icon(
                  Icons.check_circle,
                  color: colorScheme.primary,
                  size: 20,
                )
              : null,
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => ChapterReaderScreen(
                  chapterId: chapters[index].id,
                  storyId: widget.storyId,
                  source: widget.sourceName ?? 'mangadot',
                ),
              ),
            );
          },
        );
      },
    );
  }
}