/// What the app writes of itself into the photos and videos it makes
/// (`docs/0.2_fixing.md` FIX14; owner, 2026-12-01: both the standard tag
/// and one of the app's own).
///
/// (a) The standard place for the program that wrote a file: `Software`
/// (EXIF in a photo, a QuickTime key in a video) and XMP's `CreatorTool`,
/// as "UWMedia 0.2.0". Every viewer shows these. They replace the
/// source's own (a camera's firmware name), as any program that writes a
/// file anew does.
/// (b) A tag in a namespace of the app's own, `XMP-uwmedia:Version`
/// ("0.2.0"), for a tool that looks for UWMedia's files by it.
///
/// Pure: the version comes in at the app's start ([appVersion]); with
/// none (a test, a tool) nothing of this is written.
library;

/// The app's version as its tags say it ("0.2.0"), set once at the start
/// from the package's own; `null` writes no tag.
String? appVersion;

/// The app's name with [version], as `Software` and `CreatorTool` say it.
String softwareText(String version) => 'UWMedia $version';

/// The XMP namespace of the app's own tags, and its usual prefix.
const uwmediaNamespace = 'https://uwmedia.app/ns/1.0/';
const uwmediaPrefix = 'uwmedia';

/// exiftool's config file for the app's namespace: without it exiftool
/// reads `XMP-uwmedia:Version` and cannot write it. Handed to exiftool
/// with `-config`, which must be its first argument.
const exiftoolAppConfig =
    '''
%Image::ExifTool::UserDefined::uwmedia = (
    GROUPS => { 0 => 'XMP', 1 => 'XMP-uwmedia', 2 => 'Image' },
    NAMESPACE => { 'uwmedia' => '$uwmediaNamespace' },
    WRITABLE => 'string',
    Version => { },
);
%Image::ExifTool::UserDefined = (
    'Image::ExifTool::XMP::Main' => {
        uwmedia => {
            SubDirectory => {
                TagTable => 'Image::ExifTool::UserDefined::uwmedia',
            },
        },
    },
);
1;
''';

/// The standard tags of (a) for the file at [dest], as exiftool takes
/// them: a video's `Software` is the QuickTime key, a photo's the EXIF
/// tag (PNG's own for a PNG).
List<String> exiftoolSoftwareArgs(
  String dest,
  String version, {
  required bool video,
}) => [
  '-G',
  '-n',
  '-${video ? 'Keys:' : ''}Software=${softwareText(version)}',
  '-XMP-xmp:CreatorTool=${softwareText(version)}',
  '-overwrite_original',
  dest,
];

/// The app's own tag of (b) for the file at [dest]; exiftool needs
/// [exiftoolAppConfig] to write it.
List<String> exiftoolOwnTagArgs(String dest, String version) => [
  '-G',
  '-n',
  '-XMP-$uwmediaPrefix:Version=$version',
  '-overwrite_original',
  dest,
];

/// An XMP packet with (a)'s `CreatorTool` and (b)'s `Version`, for a
/// file that has no XMP yet and is written without exiftool.
String appXmpPacket(String version) =>
    '<?xpacket begin="﻿" id="W5M0MpCehiHzreSzNTczkc9d"?>\n'
    '<x:xmpmeta xmlns:x="adobe:ns:meta/">\n'
    ' <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">\n'
    '  <rdf:Description rdf:about=""\n'
    '    xmlns:xmp="http://ns.adobe.com/xap/1.0/"\n'
    '    xmlns:$uwmediaPrefix="$uwmediaNamespace"\n'
    '    xmp:CreatorTool="${_xml(softwareText(version))}"\n'
    '    $uwmediaPrefix:Version="${_xml(version)}"/>\n'
    ' </rdf:RDF>\n'
    '</x:xmpmeta>\n'
    '<?xpacket end="w"?>';

String _xml(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');
