import 'print_fixer.dart';

/// One printed photo of an album. The files are named after [id] and, for the
/// finished picture, [version], which changes with every change of the photo.
class AlbumPhoto {
  const AlbumPhoto({
    required this.id,
    this.version = 1,
    this.turns = 0,
    this.plain = false,
    this.gallery,
    this.inGallery = 0,
  });

  AlbumPhoto.fromJson(Map<String, Object?> json)
    : this(
        id: json['id']! as int,
        version: json['version']! as int,
        turns: json['turns']! as int,
        plain: json['plain'] == true,
        gallery: json['gallery'] as String?,
        inGallery: json['inGallery'] as int? ?? 0,
      );

  final int id;
  final int version;

  /// Quarter turns clockwise.
  final int turns;

  /// Whether the colours stay as they are on the paper.
  final bool plain;

  /// Where the phone's gallery keeps its copy, and of which [version].
  final String? gallery;
  final int inGallery;

  bool get isInGallery => gallery != null && inGallery == version;

  String get originalName => 'foto_${id.toString().padLeft(4, '0')}.jpg';
  String get finishedName =>
      'hazir_${id.toString().padLeft(4, '0')}_$version.jpg';

  /// With another look; the finished picture has to be made anew.
  AlbumPhoto changed({int? turns, bool? plain}) => AlbumPhoto(
    id: id,
    version: version + 1,
    turns: (turns ?? this.turns) % 4,
    plain: plain ?? this.plain,
    gallery: gallery,
    inGallery: inGallery,
  );

  AlbumPhoto savedAt(String gallery) => AlbumPhoto(
    id: id,
    version: version,
    turns: turns,
    plain: plain,
    gallery: gallery,
    inGallery: version,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'version': version,
    'turns': turns,
    'plain': plain,
    'gallery': ?gallery,
    'inGallery': inGallery,
  };
}

/// What makes a document an album of printed photos.
class PhotoAlbum {
  const PhotoAlbum({
    this.size = PrintSize.small,
    this.year,
    this.last = 0,
    this.photos = const [],
  });

  PhotoAlbum.fromJson(Map<String, Object?> json)
    : this(
        size: PrintSize.byId(json['size']),
        year: json['year'] as int?,
        last: json['last']! as int,
        photos: [
          for (final photo in json['photos']! as List<Object?>)
            AlbumPhoto.fromJson(photo! as Map<String, Object?>),
        ],
      );

  final PrintSize size;

  /// About when the photos were taken.
  final int? year;

  /// The highest number ever given to a photo, so that none is used twice.
  final int last;
  final List<AlbumPhoto> photos;

  PrintWish wishFor(AlbumPhoto photo) =>
      (size: size, turns: photo.turns, plain: photo.plain, year: year);

  PhotoAlbum copyWith({PrintSize? size, int? last, List<AlbumPhoto>? photos}) =>
      PhotoAlbum(
        size: size ?? this.size,
        year: year,
        last: last ?? this.last,
        photos: photos ?? this.photos,
      );

  /// With [photo] instead of the one of the same number.
  PhotoAlbum withPhoto(AlbumPhoto photo) => copyWith(
    photos: [for (final old in photos) old.id == photo.id ? photo : old],
  );

  Map<String, Object?> toJson() => {
    'size': size.id,
    'year': ?year,
    'last': last,
    'photos': [for (final photo in photos) photo.toJson()],
  };
}
