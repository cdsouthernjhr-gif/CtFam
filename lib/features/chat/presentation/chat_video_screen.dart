import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../../core/utils/l10n_ext.dart';
import '../../family/presentation/family_providers.dart';
import '../data/chat_repository.dart';
import '../domain/chat_logic.dart';
import 'chat_download.dart';

/// Plays a chat video (streamed from a short-lived signed link).
class ChatVideoScreen extends ConsumerStatefulWidget {
  const ChatVideoScreen({required this.path, required this.title, super.key});

  final String path;
  final String title;

  @override
  ConsumerState<ChatVideoScreen> createState() => _ChatVideoScreenState();
}

class _ChatVideoScreenState extends ConsumerState<ChatVideoScreen> {
  VideoPlayerController? _ctrl;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final url = await ref.read(
        signedUrlProvider((bucket: ChatRepository.attachmentBucket, path: widget.path)).future,
      );
      final c = VideoPlayerController.networkUrl(Uri.parse(url));
      await c.initialize();
      if (!mounted) {
        await c.dispose();
        return;
      }
      setState(() => _ctrl = c);
      await c.play();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  void dispose() {
    _ctrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _ctrl;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.title, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            key: const Key('video.download'),
            tooltip: context.l10n.chatDownload,
            icon: const Icon(Icons.download_outlined),
            onPressed: () => downloadChatFiles(context, ref, [
              (path: widget.path, fileName: widget.title, mimeType: chatMimeForFileName(widget.title)),
            ]),
          ),
        ],
      ),
      body: _error != null
          ? Center(
              child: Text(context.errorText(_error!), style: const TextStyle(color: Colors.white)),
            )
          : c == null
          ? const Center(child: CircularProgressIndicator(color: Colors.white))
          : Column(
              children: [
                Expanded(
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: c.value.aspectRatio == 0 ? 16 / 9 : c.value.aspectRatio,
                      child: GestureDetector(
                        onTap: () => setState(() => c.value.isPlaying ? c.pause() : c.play()),
                        child: VideoPlayer(c),
                      ),
                    ),
                  ),
                ),
                VideoProgressIndicator(c, allowScrubbing: true, padding: const EdgeInsets.all(12)),
                ValueListenableBuilder(
                  valueListenable: c,
                  builder: (_, v, _) => IconButton(
                    key: const Key('video.play'),
                    iconSize: 48,
                    color: Colors.white,
                    tooltip: v.isPlaying ? context.l10n.videoPause : context.l10n.videoPlay,
                    icon: Icon(v.isPlaying ? Icons.pause_circle : Icons.play_circle),
                    onPressed: () => v.isPlaying ? c.pause() : c.play(),
                  ),
                ),
                const SizedBox(height: 16),
              ],
            ),
    );
  }
}
