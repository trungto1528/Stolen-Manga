import 'MetadataSearchDTO.dart';

class MetadataSearchResponse {
  final List<MetadataSearchDTO> content;
  final int page;
  final int size;
  final int totalElements;
  final int totalPages;

  MetadataSearchResponse({
    required this.content,
    required this.page,
    required this.size,
    required this.totalElements,
    required this.totalPages,
  });

  factory MetadataSearchResponse.fromJson(Map<dynamic, dynamic> json) {
    return MetadataSearchResponse(
      content: (json['content'] as List? ?? [])
          .map((e) => MetadataSearchDTO.fromJson(e as Map<String, dynamic>))
          .toList(),
      page: json['page'] as int? ?? 0,
      size: json['size'] as int? ?? 20,
      totalElements: json['totalElements'] as int? ?? 0,
      totalPages: json['totalPages'] as int? ?? 0,
    );
  }
}