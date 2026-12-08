import 'dart:io';

/// Converts unambiguous absolute Windows paths for directory enumeration only.
/// Other spellings retain the original IO path and its existing OS semantics.
String? windowsMaterialListingPath(String absolutePath) {
  var path = absolutePath.replaceAll('/', r'\');
  final lower = path.toLowerCase();
  final alreadyExtended = lower.startsWith(r'\\?\');
  String tail;
  String prefix;
  if (lower.startsWith(r'\\?\unc\')) {
    prefix = r'\\?\UNC\';
    tail = path.substring(8);
  } else if (path.startsWith(r'\\?\')) {
    tail = path.substring(4);
    if (!RegExp(r'^[a-zA-Z]:\\').hasMatch(tail)) return null;
    prefix = r'\\?\';
  } else if (path.startsWith(r'\\.\')) {
    return null;
  } else if (path.startsWith(r'\\')) {
    prefix = r'\\?\UNC\';
    tail = path.substring(2);
  } else {
    if (!RegExp(r'^[a-zA-Z]:\\').hasMatch(path)) return null;
    prefix = r'\\?\';
    tail = path;
  }
  final parts = tail.split(r'\');
  final reserved = RegExp(
    r'^(con|prn|aux|nul|conin\$|conout\$|com[1-9¹²³]|lpt[1-9¹²³])$',
    caseSensitive: false,
  );
  if (prefix == r'\\?\UNC\' &&
      (parts.length < 2 || parts[0].isEmpty || parts[1].isEmpty)) {
    return null;
  }
  // Extended paths bypass Win32 normalization. Do not silently reinterpret
  // dot segments, trailing dots/spaces or alternate device/stream spellings.
  for (var i = prefix == r'\\?\' ? 1 : 0; i < parts.length; i++) {
    final part = parts[i];
    if (part.isEmpty && i == parts.length - 1) continue;
    if (part.isEmpty || part == '.' || part == '..' ||
        part.endsWith('.') || part.endsWith(' ') ||
        part.contains(':') || part.contains('\u0000')) return null;
    if (!alreadyExtended &&
        (reserved.hasMatch(part.split('.').first) ||
            RegExp(r'[<>"|?*]').hasMatch(part))) return null;
  }
  return '$prefix$tail';
}

String _comparisonPath(String path) {
  path = path.replaceAll('/', r'\');
  if (path.toLowerCase().startsWith(r'\\?\unc\')) {
    path = r'\\' + path.substring(8);
  } else if (path.startsWith(r'\\?\')) {
    path = path.substring(4);
  }
  return path.toLowerCase();
}

/// Keeps enumeration's native spelling out of logical identity/URI checks.
FileSystemEntity materialListingEntry(
  FileSystemEntity entry,
  Directory logicalParent,
  String nativeParent,
) {
  final path = entry.path.replaceAll('/', r'\');
  final split = path.lastIndexOf(r'\');
  final name = split < 0 ? '' : path.substring(split + 1);
  var parent = nativeParent.replaceAll('/', r'\');
  while (parent.endsWith(r'\')) {
    parent = parent.substring(0, parent.length - 1);
  }
  if (split < 0 ||
      _comparisonPath(path.substring(0, split)) != _comparisonPath(parent) ||
      name.isEmpty || name == '.' || name == '..' ||
      name.endsWith('.') || name.endsWith(' ') ||
      name.contains(':') || name.contains('\u0000')) {
    throw const FileSystemException('Unrepresentable material directory entry');
  }
  final logicalPath = '${logicalParent.path}/$name';
  if (entry is File) return File(logicalPath);
  if (entry is Directory) return Directory(logicalPath);
  if (entry is Link) return Link(logicalPath);
  throw const FileSystemException('Unsupported material directory entry type');
}

Stream<FileSystemEntity> materialDirectoryEntries(Directory directory) {
  final nativePath = Platform.isWindows
      ? windowsMaterialListingPath(directory.absolute.path)
      : null;
  if (nativePath == null) return directory.list(followLinks: false);
  return Directory(nativePath)
      .list(followLinks: false)
      .map((entry) => materialListingEntry(entry, directory, nativePath));
}
