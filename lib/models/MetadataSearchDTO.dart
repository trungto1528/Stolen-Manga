class MetadataSearchDTO {
  final int id;
  final String title;
  final String? coverUrl;
  final String provider;
  final String providerId;
  final String type;
  final String status;
  final int? year;

  MetadataSearchDTO({
    required this.id,
    required this.title,
    this.coverUrl,
    required this.provider,
    required this.providerId,
    required this.type,
    required this.status,
    this.year,
  });

  factory MetadataSearchDTO.fromJson(Map<String, dynamic> json) {
    return MetadataSearchDTO(
      id: json['id'] as int,
      title: json['title'] as String,
      coverUrl: json['coverUrl'] as String?,
      provider: json['provider'] as String,
      providerId: json['providerId'] as String,
      type: json['type'] as String,
      status: json['status'] as String,
      year: json['year'] as int?,
    );
  }
}