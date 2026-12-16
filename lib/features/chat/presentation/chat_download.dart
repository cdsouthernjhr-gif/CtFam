import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/utils/l10n_ext.dart';
import '../data/chat_repository.dart';
import '../domain/chat_logic.dart';

/// One chat file to save on the phone.
typedef ChatFileRef = ({String path, String fileName, String mimeType});

/// Saves [bytes] where the person chooses (Android's "save to" screen, which
/// opens in Downloads). Returns false when they cancel.
typedef FileSaver = Future<bool> Function({
  required String fileName,
  required Uint8List bytes,
  required String mimeType,
});

final fileSaverProvider = Provider<FileSaver>(
  (ref) =>
      ({required fileName, required bytes, required mimeType}) async =>
          await FilePicker.saveFile(fileName: fileName, bytes: bytes, mimeType: mimeType) != null,
);

/// Downloads chat files and saves each on the phone. Files stay on the
/// server only until someone deletes them, so this is how a member keeps a
/// copy.
Future<void> downloadChatFiles(BuildContext context, WidgetRef ref, List<ChatFileRef> files) async {
  if (files.isEmpty) return;
  final l10n = context.l10n;
  final repo = ref.read(chatRepositoryProvider);
  final save = ref.read(fileSaverProvider);
  var saved = 0;
  context.showMessage(l10n.chatDownloading);
  try {
    for (final f in files) {
      final bytes = await repo.download(f.path);
      final ok = await save(
        fileName: f.fileName,
        bytes: bytes,
        mimeType: f.mimeType.isEmpty ? chatMimeForFileName(f.fileName) : f.mimeType,
      );
      if (ok) saved++;
    }
    if (context.mounted && saved > 0) context.showMessage(l10n.chatDownloaded(saved));
  } catch (e) {
    if (context.mounted) context.showError(e);
  }
}

/// Icon for a chat file of [mimeType].
IconData chatFileIcon(String mimeType) => switch (chatFileKind(mimeType)) {
  ChatFileKind.image => Icons.image_outlined,
  ChatFileKind.video => Icons.movie_outlined,
  ChatFileKind.audio => Icons.audio_file_outlined,
  ChatFileKind.pdf => Icons.picture_as_pdf_outlined,
  ChatFileKind.document => Icons.description_outlined,
  ChatFileKind.spreadsheet => Icons.table_chart_outlined,
  ChatFileKind.presentation => Icons.slideshow_outlined,
  ChatFileKind.archive => Icons.folder_zip_outlined,
  ChatFileKind.app => Icons.android,
  ChatFileKind.other => Icons.insert_drive_file_outlined,
};
