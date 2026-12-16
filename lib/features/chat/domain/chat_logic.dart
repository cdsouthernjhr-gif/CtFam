import 'chat_models.dart';

/// Pure, unit-tested chat helpers.

/// Inserts or replaces [incoming] (deduplicated by id) and keeps the list
/// sorted oldest → newest. A server copy always replaces a local pending copy;
/// a local copy never replaces a server copy.
List<ChatMessage> upsertMessage(List<ChatMessage> current, ChatMessage incoming) {
  final idx = current.indexWhere((m) => m.id == incoming.id);
  final next = List<ChatMessage>.of(current);
  if (idx >= 0) {
    final existing = next[idx];
    if (existing.sendState == SendState.sent && incoming.sendState != SendState.sent) return current;
    next[idx] = incoming;
  } else {
    next.add(incoming);
  }
  next.sort(compareMessages);
  return next;
}

/// Merges a page of older messages fetched from the server.
List<ChatMessage> mergePage(List<ChatMessage> current, List<ChatMessage> page) {
  var out = current;
  for (final m in page) {
    out = upsertMessage(out, m);
  }
  return out;
}

int compareMessages(ChatMessage a, ChatMessage b) {
  // Unsent local messages always sort last, in creation order.
  final ap = a.sendState != SendState.sent, bp = b.sendState != SendState.sent;
  if (ap != bp) return ap ? 1 : -1;
  final c = a.createdAt.compareTo(b.createdAt);
  return c != 0 ? c : a.id.compareTo(b.id);
}

/// Receipt state of [message] sent by [me], given everyone's receipts.
/// Direct chat: the other participant's cursors. Group: read/delivered only
/// when every other active member has reached it.
ReceiptState receiptStateFor(ChatMessage message, String me, Iterable<ChatReceipt> receipts) {
  final others = receipts.where((r) => r.userId != me).toList();
  if (others.isEmpty) return ReceiptState.sent;
  bool reached(DateTime? at) => at != null && !at.isBefore(message.createdAt);
  if (others.every((r) => reached(r.lastReadAt))) return ReceiptState.read;
  if (others.every((r) => reached(r.lastDeliveredAt) || reached(r.lastReadAt))) return ReceiptState.delivered;
  return ReceiptState.sent;
}

/// Number of other members who have read [message] (group "read by N").
int readByCount(ChatMessage message, String me, Iterable<ChatReceipt> receipts) =>
    receipts.where((r) => r.userId != me && r.lastReadAt != null && !r.lastReadAt!.isBefore(message.createdAt)).length;

/// Typing indicators expire if no new "typing" broadcast arrives.
const typingTimeout = Duration(seconds: 5);

/// Drops typing entries older than [typingTimeout].
Map<String, DateTime> pruneTyping(Map<String, DateTime> typing, DateTime now) => {
  for (final e in typing.entries)
    if (now.difference(e.value) < typingTimeout) e.key: e.value,
};

/// Whether two adjacent messages should be visually grouped (same sender,
/// within 3 minutes, neither is a system message).
bool groupsWith(ChatMessage previous, ChatMessage next) =>
    !previous.isSystem &&
    !next.isSystem &&
    previous.senderId == next.senderId &&
    next.createdAt.difference(previous.createdAt).inMinutes < 3;

bool isSameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

/// MIME type for a picked file name. Every file can be sent: formats without
/// a specific type below (and types a browser would run as a web page, such as
/// HTML or SVG) go as `application/octet-stream`, so opening one only
/// downloads it. Must stay within the server list `private.chat_mime_types()`.
String chatMimeForFileName(String name) {
  final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
  return _chatMimes[ext] ?? octetStream;
}

const octetStream = 'application/octet-stream';

const _chatMimes = {
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'webp': 'image/webp',
  'gif': 'image/gif',
  'heic': 'image/heic',
  'heif': 'image/heif',
  'bmp': 'image/bmp',
  'mp4': 'video/mp4',
  '3gp': 'video/3gpp',
  'mov': 'video/quicktime',
  'webm': 'video/webm',
  'mkv': 'video/x-matroska',
  'avi': 'video/x-msvideo',
  'mpeg': 'video/mpeg',
  'mpg': 'video/mpeg',
  'mp3': 'audio/mpeg',
  'm4a': 'audio/mp4',
  'aac': 'audio/aac',
  'ogg': 'audio/ogg',
  'oga': 'audio/ogg',
  'opus': 'audio/opus',
  'wav': 'audio/wav',
  'amr': 'audio/amr',
  'flac': 'audio/flac',
  'pdf': 'application/pdf',
  'txt': 'text/plain',
  'csv': 'text/csv',
  'md': 'text/markdown',
  'rtf': 'application/rtf',
  'doc': 'application/msword',
  'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'xls': 'application/vnd.ms-excel',
  'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'ppt': 'application/vnd.ms-powerpoint',
  'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'odt': 'application/vnd.oasis.opendocument.text',
  'ods': 'application/vnd.oasis.opendocument.spreadsheet',
  'odp': 'application/vnd.oasis.opendocument.presentation',
  'epub': 'application/epub+zip',
  'json': 'application/json',
  'vcf': 'text/vcard',
  'ics': 'text/calendar',
  'zip': 'application/zip',
  'rar': 'application/vnd.rar',
  '7z': 'application/x-7z-compressed',
  'gz': 'application/gzip',
  'tar': 'application/x-tar',
  'apk': 'application/vnd.android.package-archive',
};

/// Kind of file, for its icon.
enum ChatFileKind { image, video, audio, pdf, document, spreadsheet, presentation, archive, app, other }

ChatFileKind chatFileKind(String mimeType) {
  if (mimeType.startsWith('image/')) return ChatFileKind.image;
  if (mimeType.startsWith('video/')) return ChatFileKind.video;
  if (mimeType.startsWith('audio/')) return ChatFileKind.audio;
  if (mimeType == 'application/pdf') return ChatFileKind.pdf;
  if (mimeType.contains('spreadsheet') || mimeType.contains('excel') || mimeType == 'text/csv') {
    return ChatFileKind.spreadsheet;
  }
  if (mimeType.contains('presentation') || mimeType.contains('powerpoint')) return ChatFileKind.presentation;
  if (mimeType.contains('word') ||
      mimeType.contains('opendocument.text') ||
      mimeType.startsWith('text/') ||
      mimeType == 'application/rtf' ||
      mimeType == 'application/epub+zip') {
    return ChatFileKind.document;
  }
  if (const {
    'application/zip',
    'application/vnd.rar',
    'application/x-7z-compressed',
    'application/gzip',
    'application/x-tar',
  }.contains(mimeType)) {
    return ChatFileKind.archive;
  }
  if (mimeType == 'application/vnd.android.package-archive') return ChatFileKind.app;
  return ChatFileKind.other;
}

const maxAttachmentBytes = 10 * 1024 * 1024;
const maxVideoBytes = 50 * 1024 * 1024;

/// Size limit for one attachment of [mimeType] (videos and audio 50 MB, others 10 MB).
int maxBytesFor(String mimeType) =>
    mimeType.startsWith('video/') || mimeType.startsWith('audio/') ? maxVideoBytes : maxAttachmentBytes;

/// Storage object name: {conversation}/{message}/{sanitised file name}.
String attachmentPath(String conversationId, String messageId, String fileName) {
  final safe = fileName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  final trimmed = safe.length > 100 ? safe.substring(safe.length - 100) : safe;
  return '$conversationId/$messageId/${trimmed.isEmpty ? 'file' : trimmed}';
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// True for a short message made only of emoji (shown large).
bool isEmojiOnly(String text) {
  final t = text.replaceAll(RegExp(r'\s'), '');
  if (t.isEmpty || t.runes.length > 24) return false;
  // Emoji, skin tones, joiners, variation selectors and flags.
  final emoji = RegExp(
    r'^(?:[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{1F1E6}-\u{1F1FF}\u{1F3FB}-\u{1F3FF}'
    r'\u{200D}\u{FE0F}\u{20E3}\u{E0020}-\u{E007F}#*0-9\u{00A9}\u{00AE}\u{3030}\u{303D}\u{3297}\u{3299}])+$',
    unicode: true,
  );
  if (!emoji.hasMatch(t)) return false;
  // Do not treat plain numbers as emoji.
  return !RegExp(r'^[#*0-9]+$').hasMatch(t);
}
