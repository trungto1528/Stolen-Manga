class ChapterDTO {
  final int id;
  final String title;
  final String chapterNumber;
  final String status;
  final String? createdBy;
  final String? author;
  final bool isRead;
  final String? chapterType;
  final String? language;

  ChapterDTO({
    required this.id,
    required this.title,
    required this.chapterNumber,
    required this.status,
    this.createdBy,
    this.author,
    required this.isRead,
    this.chapterType,
    this.language,
  });

  factory ChapterDTO.fromJson(Map<String, dynamic> json) {
    return ChapterDTO(
      id: json['id'] as int,
      title: json['title'] as String? ?? '',
      chapterNumber: json['chapterNumber']?.toString() ?? '',
      status: json['status'] as String? ?? '',
      createdBy: json['createdBy'] as String?,
      author: json['author'] as String?,
      isRead: json['isRead'] as bool? ?? false,
      chapterType: json['chapterType'] as String?,
      language: json['language'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'chapterNumber': chapterNumber,
      'status': status,
      'createdBy': createdBy,
      'author': author,
      'isRead': isRead,
      'chapterType': chapterType,
      'language': language,
    };
  }
}