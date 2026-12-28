import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../services/chapter_cache_manager.dart';

/// Tỷ lệ ảnh manga mặc định dùng để dự trù không gian khi ảnh chưa tải xong.
/// Kích thước phổ biến: 480x689 → height/width ≈ 1.435.
const double defaultImageAspectRatio = 689 / 480;

class SequentialChapterImage extends StatefulWidget {
  final String imageUrl;
  final bool shouldLoad;
  final VoidCallback? onLoadFinished;
  final double? width;
  /// Tỷ lệ height/width của ảnh. Nếu null sẽ dùng defaultImageAspectRatio.
  final double? aspectRatio;
  /// Gọi lại khi đã biết kích thước thực tế của ảnh (width, height).
  final void Function(double width, double height)? onDimensionsLoaded;
  const SequentialChapterImage({
    super.key,
    required this.imageUrl,
    this.shouldLoad = true,
    this.onLoadFinished,
    this.width,
    this.aspectRatio,
    this.onDimensionsLoaded,
  });
  @override
  State<SequentialChapterImage> createState() =>
      _SequentialChapterImageState();
}

class _SequentialChapterImageState extends State<SequentialChapterImage> {
  bool _notifiedFinished = false;
  double? _imageWidth;
  double? _imageHeight;

  double get _effectiveAspectRatio {
    final w = _imageWidth;
    final h = _imageHeight;
    if (w != null && h != null && w > 0) {
      return h / w;
    }
    return widget.aspectRatio ?? defaultImageAspectRatio;
  }

  void _notifyFinished() {
    if (_notifiedFinished) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _notifiedFinished) return;
      _notifiedFinished = true;
      widget.onLoadFinished?.call();
    });
  }

  @override
  void initState() {
    super.initState();
    _resolveImageDimensions();
  }

  @override
  void didUpdateWidget(covariant SequentialChapterImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl) {
      _notifiedFinished = false;
      _imageWidth = null;
      _imageHeight = null;
      _resolveImageDimensions();
    }
  }

  @override
  void dispose() {
    super.dispose();
  }

  void _resolveImageDimensions() {
    final provider = CachedNetworkImageProvider(
      widget.imageUrl,
      cacheManager: ChapterCacheManager.instance,
    );
    final config = ImageConfiguration.empty;
    provider.resolve(config).addListener(ImageStreamListener((info, _) {
      if (!mounted) return;
      final image = info.image;
      if (image != null) {
        setState(() {
          _imageWidth = image.width.toDouble();
          _imageHeight = image.height.toDouble();
        });
        widget.onDimensionsLoaded?.call(
          image.width.toDouble(),
          image.height.toDouble(),
        );
      }
    }));
  }

  Widget _buildPlaceholder(double width) {
    return SizedBox(
      width: width,
      height: width.isFinite ? width * _effectiveAspectRatio : 220,
      child: const Center(
        child: CircularProgressIndicator(),
      ),
    );
  }

  Widget _buildErrorWidget(double width) {
    return SizedBox(
      width: width,
      height: width.isFinite ? width * _effectiveAspectRatio : 160,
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
  Widget build(BuildContext context) {
    if (!widget.shouldLoad) {
      final double width = widget.width ?? double.infinity;
      return _buildPlaceholder(width);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final double effectiveWidth = widget.width ?? constraints.maxWidth;
        return CachedNetworkImage(
          imageUrl: widget.imageUrl,
          width: effectiveWidth,
          fit: BoxFit.fitWidth,
          cacheManager: ChapterCacheManager.instance,
          fadeInDuration: Duration.zero,
          fadeOutDuration: Duration.zero,
          placeholderFadeInDuration: Duration.zero,
          placeholder: (context, url) => _buildPlaceholder(effectiveWidth),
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
            return _buildErrorWidget(effectiveWidth);
          },
        );
      },
    );
  }
}
