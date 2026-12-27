import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../services/chapter_cache_manager.dart';

/// Tỷ lệ ảnh manga mặc định dùng để dự trù không gian khi ảnh chưa tải xong.
/// Kích thước phổ biến: 480x689 → height/width ≈ 1.435.
const double defaultImageAspectRatio = 689 / 480; // chiều cao / chiều rộng

class SequentialChapterImage extends StatefulWidget {
  final String imageUrl;
  final bool shouldLoad;
  final VoidCallback? onLoadFinished;
  final double? width;
  /// Tỷ lệ height/width của ảnh. Nếu null sẽ dùng defaultImageAspectRatio.
  final double? aspectRatio;
  const SequentialChapterImage({
    super.key,
    required this.imageUrl,
    this.shouldLoad = true,
    this.onLoadFinished,
    this.width,
    this.aspectRatio,
  });
  @override
  State<SequentialChapterImage> createState() =>
      _SequentialChapterImageState();
}

class _SequentialChapterImageState extends State<SequentialChapterImage> {
  bool _notifiedFinished = false;

  void _notifyFinished() {
    if (_notifiedFinished) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _notifiedFinished) return;
      _notifiedFinished = true;
      widget.onLoadFinished?.call();
    });
  }

  Widget _buildPlaceholder(double width, [double? aspectRatio]) {
    final double ratio = aspectRatio ?? defaultImageAspectRatio;
    return SizedBox(
      width: width,
      height: width.isFinite ? width * ratio : 220,
      child: const Center(
        child: CircularProgressIndicator(),
      ),
    );
  }

  Widget _buildErrorWidget(double width, [double? aspectRatio]) {
    final double ratio = aspectRatio ?? defaultImageAspectRatio;
    return SizedBox(
      width: width,
      height: width.isFinite ? width * ratio : 160,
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
            const Text(
              'Không thể tải ảnh',
              style: TextStyle(color: Colors.grey),
            ),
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

  @override
  void didUpdateWidget(covariant SequentialChapterImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl) {
      _notifiedFinished = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.shouldLoad) {
      final double width = widget.width ?? double.infinity;
      return _buildPlaceholder(width);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final double effectiveWidth = widget.width ?? constraints.maxWidth;
        final double aspectRatio =
            widget.aspectRatio ?? defaultImageAspectRatio;
        return CachedNetworkImage(
          imageUrl: widget.imageUrl,
          width: effectiveWidth,
          fit: BoxFit.fitWidth,
          cacheManager: ChapterCacheManager.instance,
          fadeInDuration: Duration.zero,
          fadeOutDuration: Duration.zero,
          placeholderFadeInDuration: Duration.zero,
          placeholder: (context, url) => _buildPlaceholder(effectiveWidth, aspectRatio),
          imageBuilder: (context, imageProvider) {
            _notifyFinished();
            return Image(
              image: imageProvider,
              width: effectiveWidth,
              fit: BoxFit.fitWidth,
            );
          },
          errorWidget: (context, url, error) {
            _notifyFinished();
            return _buildErrorWidget(effectiveWidth, aspectRatio);
          },
        );
      },
    );
  }
}
