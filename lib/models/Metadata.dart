class Metadata {
  final int? id;
  final String? comickId;
  final String? title;
  final String? description;
  final String? author;
  final String? coverUrl;
  final String? status;
  final String? provider;
  final String? providerId;
  final String? providerUrl;
  final String? genres;
  final String? altTitles;
  final String? type;
  final int? year;
  final String? country;
  final String? mediaType;
  final String? contentRating;
  final String? externalIds;
  final int? chapterCount;
  final String? lastChapter;
  final double? rating;
  final List<MetadataInfo> information;

  const Metadata({
    this.id,
    this.comickId,
    this.title,
    this.description,
    this.author,
    this.coverUrl,
    this.status,
    this.provider,
    this.providerId,
    this.providerUrl,
    this.genres,
    this.altTitles,
    this.type,
    this.year,
    this.country,
    this.mediaType,
    this.contentRating,
    this.externalIds,
    this.chapterCount,
    this.lastChapter,
    this.rating,
    this.information = const [],
  });

  factory Metadata.fromJson(Map<String, dynamic> json) {
    return Metadata(
      id: json['id'] as int?,
      comickId: json['comickId'] as String?,
      title: json['title'] as String?,
      description: json['description'] as String?,
      author: json['author'] as String?,
      coverUrl: json['coverUrl'] as String?,
      status: json['status'] as String?,
      provider: json['provider'] as String?,
      providerId: json['providerId'] as String?,
      providerUrl: json['providerUrl'] as String?,
      genres: json['genres'] as String?,
      altTitles: json['altTitles'] as String?,
      type: json['type'] as String?,
      year: json['year'] as int?,
      country: json['country'] as String?,
      mediaType: json['mediaType'] as String?,
      contentRating: json['contentRating'] as String?,
      externalIds: json['externalIds'] as String?,
      chapterCount: json['chapterCount'] as int?,
      lastChapter: json['lastChapter'] as String?,
      rating: (json['rating'] as num?)?.toDouble(),
      information: (json['information'] as List?)
              ?.map((e) => MetadataInfo.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'comickId': comickId,
      'title': title,
      'description': description,
      'author': author,
      'coverUrl': coverUrl,
      'status': status,
      'provider': provider,
      'providerId': providerId,
      'providerUrl': providerUrl,
      'genres': genres,
      'altTitles': altTitles,
      'type': type,
      'year': year,
      'country': country,
      'mediaType': mediaType,
      'contentRating': contentRating,
      'externalIds': externalIds,
      'chapterCount': chapterCount,
      'lastChapter': lastChapter,
      'rating': rating,
      'information': information.map((e) => e.toJson()).toList(),
    };
  }
}

class MetadataInfo {
  final String label;
  final String value;

  const MetadataInfo({
    required this.label,
    required this.value,
  });

  factory MetadataInfo.fromJson(Map<String, dynamic> json) {
    return MetadataInfo(
      label: json['label'] as String? ?? '',
      value: json['value'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {'label': label, 'value': value};
  }
}