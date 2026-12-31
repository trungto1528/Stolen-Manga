class StoryVersionDTO {
  final int id;
  final String title;
  final String? coverUrl;
  final String provider;
  final String providerItemKey;
  final String providerUrl;
  final String status;
  final String? sourceName;
  final String? sourceUrl;
  final String? type;

  StoryVersionDTO({
    required this.id,
    required this.title,
    this.coverUrl,
    required this.provider,
    required this.providerItemKey,
    required this.providerUrl,
    required this.status,
    this.sourceName,
    this.sourceUrl,
    this.type,
  });

  factory StoryVersionDTO.fromJson(Map<String, dynamic> json) {
    return StoryVersionDTO(
      id: json['id'] as int,
      title: json['title'] as String,
      coverUrl: json['coverUrl'] as String?,
      provider: json['provider'] as String,
      providerItemKey: json['providerItemKey'] as String,
      providerUrl: json['providerUrl'] as String,
      status: json['status'] as String,
      sourceName: json['sourceName'] as String?,
      sourceUrl: json['sourceUrl'] as String?,
      type: json['type'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'coverUrl': coverUrl,
      'provider': provider,
      'providerItemKey': providerItemKey,
      'providerUrl': providerUrl,
      'status': status,
      'sourceName': sourceName,
      'sourceUrl': sourceUrl,
      'type': type,
    };
  }

  bool get isManga => _normalizedType == 'man' || _normalizedType == 'manga';
  bool get isWebNovel => _normalizedType == 'wn' || _normalizedType == 'webnovel';

  String get _normalizedType {
    final t = (type ?? '').toLowerCase();
    if (t == 'man' || t == 'manga') return 'man';
    if (t == 'wn' || t == 'webnovel') return 'wn';
    // Fallback: determine from provider
    if (provider.toLowerCase().contains('novel') || 
        providerItemKey.toLowerCase().contains('novel')) {
      return 'wn';
    }
    return 'man';
  }
}