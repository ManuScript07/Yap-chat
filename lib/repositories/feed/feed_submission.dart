import 'feed_formatting.dart';
import 'feed_post.dart';

enum FeedPublicationPhase {
  queued,
  offline,
  uploading,
  processing,
  sending,
  backingOff,
  paused,
  cancelling,
  cancellationOffline,
  cancellationBackoff,
  cancellationPaused,
}

typedef FeedSubmissionCancellation = ({bool wasPublished, FeedPost? post});

class FeedSubmissionInterrupted implements Exception {
  const FeedSubmissionInterrupted();
}

class FeedDraftPhoto {
  const FeedDraftPhoto(this.id, this.mime, this.bytes);

  factory FeedDraftPhoto.fromJson(Map<String, dynamic> json) => FeedDraftPhoto(
    json['id'] as String,
    json['mime'] as String,
    json['bytes'] as int,
  );

  final String id;
  final String mime;
  final int bytes;

  Map<String, Object> toJson() => {'id': id, 'mime': mime, 'bytes': bytes};
}

class FeedSubmission {
  const FeedSubmission({
    required this.id,
    required this.text,
    required this.language,
    this.formatting = const [],
    this.links = const [],
    this.photos = const [],
    this.friendsOnly = false,
    this.location,
    this.locationCapturedAt,
    this.locationRequested = false,
    this.originalId,
    this.editId,
    this.expectedVersion,
  });

  factory FeedSubmission.fromJson(Map<String, dynamic> json) {
    final text = json['text'] as String;
    final point = json['location'] as Map<String, dynamic>?;
    return FeedSubmission(
      id: json['id'] as String,
      text: text,
      language: json['language'] as String,
      formatting: decodeFeedFormatting(text, json['formatting']),
      links: decodeFeedLinks(text, json['formatting']),
      photos: [
        for (final photo in json['photos'] as List<dynamic>)
          FeedDraftPhoto.fromJson(photo as Map<String, dynamic>),
      ],
      friendsOnly: json['friends'] == true,
      location: point == null
          ? null
          : (
              latitude: (point['latitude'] as num).toDouble(),
              longitude: (point['longitude'] as num).toDouble(),
            ),
      locationCapturedAt: DateTime.tryParse(
        json['locationCapturedAt'] as String? ?? '',
      ),
      locationRequested: json['locationRequested'] == true || point != null,
      originalId: json['original'] as String?,
      editId: json['edit'] as String?,
      expectedVersion: json['expectedVersion'] as int?,
    );
  }

  final String id, text, language;
  final List<FeedTextRange> formatting;
  final List<FeedLinkRange> links;
  final List<FeedDraftPhoto> photos;
  final bool friendsOnly;
  final FeedCoordinates? location;
  final DateTime? locationCapturedAt;
  final bool locationRequested;
  static const maximumLocationAge = Duration(minutes: 30);

  bool hasFreshLocation(DateTime now) {
    final time = locationCapturedAt;
    return location != null &&
        time != null &&
        !time.isAfter(now) &&
        now.difference(time) <= maximumLocationAge;
  }

  final String? originalId, editId;
  final int? expectedVersion;

  bool get isEditable => editId != null;
  String get draftKey => draftKeyFor(editId: editId, originalId: originalId);

  FeedSubmission withNewPublicationId(String newId) => FeedSubmission(
    id: newId,
    text: text,
    language: language,
    formatting: formatting,
    links: links,
    photos: photos,
    friendsOnly: friendsOnly,
    location: location,
    locationCapturedAt: locationCapturedAt,
    locationRequested: locationRequested,
  );

  static String draftKeyFor({String? editId, String? originalId}) =>
      editId != null
      ? 'edit:$editId'
      : originalId != null
      ? 'quote:$originalId'
      : 'new';

  Map<String, Object?>? get locationJson => switch (location) {
    final point? => {'latitude': point.latitude, 'longitude': point.longitude},
    null => null,
  };

  Map<String, Object?> toJson() => {
    'id': id,
    'text': text,
    'language': language,
    'formatting': encodeFeedFormatting(formatting, links),
    'photos': photos.map((photo) => photo.toJson()).toList(),
    'friends': friendsOnly,
    'location': locationJson,
    'locationCapturedAt': locationCapturedAt?.toUtc().toIso8601String(),
    'locationRequested': locationRequested,
    'original': originalId,
    'edit': editId,
    'expectedVersion': expectedVersion,
  };
}

class FeedSubmissionRejected implements Exception {
  const FeedSubmissionRejected(this.code);
  final String code;
}

class FeedPhotosProcessing implements Exception {
  const FeedPhotosProcessing();
}
