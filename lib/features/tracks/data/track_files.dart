import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:share_plus/share_plus.dart';

/// A picked local file, already decoded to text (import path).
class TrackFile {
  final String name;
  final String contents;

  const TrackFile({required this.name, required this.contents});
}

/// Picks a GPX file. Injectable so widget tests never touch the platform
/// file picker; production uses file_picker.
typedef TrackFilePicker = Future<TrackFile?> Function();

/// Shares a file's text. Injectable (tests); production uses share_plus with
/// an in-memory XFile (FileProvider-safe, no path_provider needed).
typedef TrackSharer = Future<void> Function(String name, String contents);

/// Default picker: GPX only, keyless/local.
Future<TrackFile?> pickTrackFile() async {
  try {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['gpx'],
      withData: true,
    );
    final file = result?.files.isEmpty ?? true ? null : result!.files.single;
    if (file == null) return null;
    final bytes = file.bytes;
    if (bytes != null) {
      return TrackFile(
        name: file.name,
        contents: utf8.decode(bytes, allowMalformed: true),
      );
    }
    final path = file.path;
    if (path == null) return null;
    return TrackFile(name: file.name, contents: await File(path).readAsString());
  } catch (_) {
    return null;
  }
}

/// Default sharer: GPX text as an in-memory file via share_plus.
Future<void> shareTrackFile(String name, String contents) async {
  try {
    final xfile = XFile.fromData(
      utf8.encode(contents),
      mimeType: 'application/gpx+xml',
      name: name,
    );
    await Share.shareXFiles([xfile], subject: name);
  } catch (_) {
    // No share target (tests/desktop): never crash the tracks screen.
  }
}
