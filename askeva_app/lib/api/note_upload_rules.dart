/// Lead › Notes file upload rules, the same as my.askeva.io's Add Note:
/// which files each note type takes, how big they may be, and the web's
/// wording when a file is refused.
library;

const int _mb = 1024 * 1024;

class NoteUploadRule {
  /// Lower-case extensions without the dot; also handed to the file picker.
  final List<String> extensions;
  final int maxBytes;
  /// The "Accepted: …" line under the upload box.
  final String hint;
  final String Function(String fileName, String ext) invalidMessage;
  final String Function(String fileName) tooLargeMessage;

  const NoteUploadRule({
    required this.extensions,
    required this.maxBytes,
    required this.hint,
    required this.invalidMessage,
    required this.tooLargeMessage,
  });
}

String _dotted(String ext) => ext.isEmpty ? 'unknown' : '.$ext';

final Map<String, NoteUploadRule> kNoteUploadRules = {
  'image': NoteUploadRule(
    extensions: const ['jpg', 'jpeg', 'png'],
    maxBytes: 5 * _mb,
    hint: 'Accepted: JPG, JPEG, PNG (max 5MB)',
    invalidMessage: (_, ext) => 'Invalid image format (${_dotted(ext)})! Only JPG, JPEG, and PNG images are allowed (max 5MB).',
    tooLargeMessage: (_) => 'File size exceeds limit! Maximum size for image is 5MB.',
  ),
  'video': NoteUploadRule(
    extensions: const ['mp4', '3gp'],
    maxBytes: 16 * _mb,
    hint: 'Accepted: MP4, 3GP (max 16MB)',
    invalidMessage: (_, ext) => 'Invalid video format (${_dotted(ext)})! Only MP4 and 3GP videos (H.264 + AAC) are allowed (max 16MB).',
    tooLargeMessage: (_) => 'File size exceeds limit! Maximum size for video is 16MB.',
  ),
  'audio': NoteUploadRule(
    extensions: const ['mp3', 'wav', 'aac', 'ogg', 'm4a', 'flac', 'wma'],
    maxBytes: 10 * _mb,
    hint: 'Accepted: MP3, WAV, AAC, OGG, M4A, FLAC, WMA (max 10MB)',
    invalidMessage: (name, _) => '$name is not a supported audio format',
    tooLargeMessage: (name) => '$name exceeds 10MB limit for audio files',
  ),
  'document': NoteUploadRule(
    extensions: const ['pdf', 'doc', 'docx', 'xls', 'xlsx', 'txt', 'ppt', 'pptx'],
    maxBytes: 10 * _mb,
    hint: 'Accepted: PDF, Word, Excel, PPT or TXT (max 10MB)',
    invalidMessage: (_, _) => 'Invalid file type. Allowed: PDF, DOC, DOCX, XLS, XLSX, TXT, PPT, PPTX',
    tooLargeMessage: (name) => '$name exceeds 10MB limit',
  ),
};

/// Why [fileName] ([sizeBytes] long) can't be attached as a [type] note, in
/// the web's words — or null when it can. The format is checked before the
/// size, as on the web.
String? noteUploadError(String type, String fileName, int sizeBytes) {
  final rule = kNoteUploadRules[type];
  if (rule == null) return null;
  final dot = fileName.lastIndexOf('.');
  final ext = dot < 0 ? '' : fileName.substring(dot + 1).trim().toLowerCase();
  if (!rule.extensions.contains(ext)) return rule.invalidMessage(fileName, ext);
  if (sizeBytes > rule.maxBytes) return rule.tooLargeMessage(fileName);
  return null;
}
