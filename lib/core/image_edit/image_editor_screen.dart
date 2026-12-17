import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../utils/l10n_ext.dart';
import 'image_edit_ops.dart';

/// Renders the edits (in a background isolate by default).
typedef ImageRenderer = Future<(Uint8List, String)> Function(RenderJob job);

Future<(Uint8List, String)> _renderInBackground(RenderJob job) => compute(renderEdits, job);

/// Opens the photo editor (crop, zoom, rotate, flip, light and colour,
/// filters). Returns the edited image and its content type, the original
/// when nothing was changed, or null when the user backs out.
Future<(Uint8List, String)?> showImageEditor(
  BuildContext context,
  Uint8List bytes,
  String contentType, {
  CropAspect initialAspect = CropAspect.original,
  int maxSide = 2048,
  ImageRenderer? renderer,
}) => Navigator.of(context).push<(Uint8List, String)>(
  MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => ImageEditorScreen(
      bytes: bytes,
      contentType: contentType,
      initialAspect: initialAspect,
      maxSide: maxSide,
      renderer: renderer ?? _renderInBackground,
    ),
  ),
);

enum _Tool { crop, adjust, filter }

class ImageEditorScreen extends StatefulWidget {
  const ImageEditorScreen({
    required this.bytes,
    required this.contentType,
    required this.renderer,
    this.initialAspect = CropAspect.original,
    this.maxSide = 2048,
    super.key,
  });

  final Uint8List bytes;
  final String contentType;
  final CropAspect initialAspect;
  final int maxSide;
  final ImageRenderer renderer;

  @override
  State<ImageEditorScreen> createState() => _ImageEditorScreenState();
}

class _ImageEditorScreenState extends State<ImageEditorScreen> {
  ui.Image? _image;
  bool _failed = false;
  bool _busy = false;
  var _tool = _Tool.crop;

  var _turns = 0;
  var _flip = false;
  late var _aspect = widget.initialAspect;
  var _zoom = 1.0;
  var _offset = Offset.zero; // image centre vs frame centre, in image pixels
  var _brightness = 0.0, _contrast = 0.0, _saturation = 0.0;
  var _filter = ImageFilterPreset.none;

  // Last laid-out frame (screen pixels), for the crop on "Done".
  Size _frame = Size.zero;
  double _startZoom = 1;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final codec = await ui.instantiateImageCodec(widget.bytes);
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() => _image = frame.image);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  Size get _rotated {
    final im = _image!;
    return _turns.isOdd
        ? Size(im.height.toDouble(), im.width.toDouble())
        : Size(im.width.toDouble(), im.height.toDouble());
  }

  ImageEdits get _colour =>
      ImageEdits(brightness: _brightness, contrast: _contrast, saturation: _saturation, filter: _filter);

  bool get _changed =>
      _turns % 4 != 0 ||
      _flip ||
      _zoom > 1.001 ||
      _aspect != widget.initialAspect ||
      _offset != Offset.zero ||
      _colour.hasColour;

  double _scaleFor(Size frame) {
    final r = _rotated;
    return coverScale(r.width, r.height, frame.width, frame.height) * _zoom;
  }

  /// Keeps the image covering the frame.
  Offset _clamp(Offset o, Size frame) {
    final r = _rotated;
    final s = _scaleFor(frame);
    final mx = ((r.width - frame.width / s) / 2).clamp(0.0, double.infinity);
    final my = ((r.height - frame.height / s) / 2).clamp(0.0, double.infinity);
    return Offset(o.dx.clamp(-mx, mx), o.dy.clamp(-my, my));
  }

  void _resetCrop() => setState(() {
    _zoom = 1;
    _offset = Offset.zero;
  });

  void _rotate() => setState(() {
    _turns = (_turns + 1) % 4;
    _zoom = 1;
    _offset = Offset.zero;
  });

  ImageEdits _edits() {
    final r = _rotated;
    final s = _scaleFor(_frame);
    final o = _clamp(_offset, _frame);
    final (l, t, w, h) = cropFromView(
      imageW: r.width,
      imageH: r.height,
      frameW: _frame.width,
      frameH: _frame.height,
      scale: s,
      dx: o.dx * s,
      dy: o.dy * s,
    );
    return _colour.copyWith(quarterTurns: _turns, flipH: _flip, cropLeft: l, cropTop: t, cropWidth: w, cropHeight: h);
  }

  Future<void> _done() async {
    final edits = _edits();
    if (edits.isIdentity) {
      Navigator.of(context).pop((widget.bytes, widget.contentType));
      return;
    }
    setState(() => _busy = true);
    try {
      final out = await widget.renderer((bytes: widget.bytes, edits: edits, maxSide: widget.maxSide, quality: 88));
      if (mounted) Navigator.of(context).pop(out);
    } catch (_) {
      if (mounted) {
        setState(() => _busy = false);
        context.showMessage(context.l10n.imgEditFailed, error: true);
      }
    }
  }

  Future<void> _cancel() async {
    if (!_changed) {
      Navigator.of(context).pop();
      return;
    }
    final l10n = context.l10n;
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.imgEditDiscardTitle),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(l10n.actionCancel)),
          FilledButton(
            key: const Key('edit.discard'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.syncDiscard),
          ),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final dark = ThemeData(brightness: Brightness.dark, colorSchemeSeed: Theme.of(context).colorScheme.primary);
    return Theme(
      data: dark,
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !_busy) _cancel();
        },
        child: Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            leading: IconButton(
              key: const Key('edit.cancel'),
              tooltip: l10n.actionCancel,
              icon: const Icon(Icons.close),
              onPressed: _busy ? null : _cancel,
            ),
            title: Text(l10n.imgEditTitle),
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: FilledButton(
                  key: const Key('edit.done'),
                  onPressed: _image == null && !_failed || _busy
                      ? null
                      : _failed
                      ? () => Navigator.of(context).pop((widget.bytes, widget.contentType))
                      : _done,
                  child: Text(l10n.imgEditDone),
                ),
              ),
            ],
          ),
          body: _failed
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(l10n.imgEditCannotOpen, textAlign: TextAlign.center),
                  ),
                )
              : _image == null
              ? const Center(child: CircularProgressIndicator())
              : Stack(
                  children: [
                    Column(
                      children: [
                        Expanded(child: _canvas()),
                        SizedBox(height: 132, child: _panel()),
                        _toolBar(),
                      ],
                    ),
                    if (_busy)
                      const Positioned.fill(
                        child: ColoredBox(
                          color: Color(0x88000000),
                          child: Center(child: CircularProgressIndicator()),
                        ),
                      ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _canvas() => LayoutBuilder(
    builder: (context, box) {
      final r = _rotated;
      final ratio = _aspect.ratio ?? r.width / r.height;
      final (fw, fh) = fitFrame(ratio, box.maxWidth - 32, box.maxHeight - 32);
      final frame = Size(fw, fh);
      _frame = frame;
      final s = _scaleFor(frame);
      final offset = _clamp(_offset, frame);
      final centre = Offset(box.maxWidth / 2, box.maxHeight / 2) + offset * s;
      final imageRect = Rect.fromCenter(center: centre, width: r.width * s, height: r.height * s);
      final frameRect = Rect.fromCenter(center: Offset(box.maxWidth / 2, box.maxHeight / 2), width: fw, height: fh);
      return GestureDetector(
        key: const Key('edit.canvas'),
        behavior: HitTestBehavior.opaque,
        onScaleStart: (_) => _startZoom = _zoom,
        onScaleUpdate: (d) => setState(() {
          _zoom = (_startZoom * d.scale).clamp(1.0, 5.0);
          final s2 = _scaleFor(frame);
          _offset = _clamp(offset + d.focalPointDelta / s2, frame);
        }),
        onDoubleTap: _resetCrop,
        child: ClipRect(
          child: Stack(
            children: [
              Positioned.fromRect(
                rect: imageRect,
                child: ColorFiltered(
                  colorFilter: ColorFilter.matrix(colourMatrixFor(_colour)),
                  child: Transform.flip(
                    flipX: _flip,
                    child: RotatedBox(
                      quarterTurns: _turns,
                      child: RawImage(image: _image, fit: BoxFit.fill),
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: IgnorePointer(child: CustomPaint(painter: _FramePainter(frameRect))),
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget _panel() {
    final l10n = context.l10n;
    return switch (_tool) {
      _Tool.crop => Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (final a in CropAspect.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      key: Key('edit.aspect.${a.name}'),
                      label: Text(_aspectLabel(a)),
                      selected: _aspect == a,
                      onSelected: (_) => setState(() {
                        _aspect = a;
                        _offset = Offset.zero;
                      }),
                    ),
                  ),
              ],
            ),
          ),
          Row(
            children: [
              IconButton(
                key: const Key('edit.rotate'),
                tooltip: l10n.imgEditRotate,
                icon: const Icon(Icons.rotate_90_degrees_cw_outlined),
                onPressed: _rotate,
              ),
              IconButton(
                key: const Key('edit.flip'),
                tooltip: l10n.imgEditFlip,
                icon: const Icon(Icons.flip),
                onPressed: () => setState(() => _flip = !_flip),
              ),
              const Icon(Icons.zoom_out, size: 20),
              Expanded(
                child: Slider(
                  key: const Key('edit.zoom'),
                  value: _zoom,
                  min: 1,
                  max: 5,
                  label: l10n.imgEditZoom,
                  onChanged: (v) => setState(() => _zoom = v),
                ),
              ),
              const Icon(Icons.zoom_in, size: 20),
              IconButton(
                key: const Key('edit.reset'),
                tooltip: l10n.imgEditReset,
                icon: const Icon(Icons.restart_alt),
                onPressed: () => setState(() {
                  _turns = 0;
                  _flip = false;
                  _aspect = widget.initialAspect;
                  _zoom = 1;
                  _offset = Offset.zero;
                }),
              ),
            ],
          ),
          Text(l10n.imgEditHint, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
      _Tool.adjust => ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          _slider('edit.brightness', Icons.light_mode_outlined, l10n.imgEditBrightness, _brightness, (v) {
            setState(() => _brightness = v);
          }),
          _slider('edit.contrast', Icons.contrast, l10n.imgEditContrast, _contrast, (v) {
            setState(() => _contrast = v);
          }),
          _slider('edit.saturation', Icons.palette_outlined, l10n.imgEditSaturation, _saturation, (v) {
            setState(() => _saturation = v);
          }),
        ],
      ),
      _Tool.filter => ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.all(12),
        children: [
          for (final f in ImageFilterPreset.values)
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: InkWell(
                key: Key('edit.filter.${f.name}'),
                borderRadius: BorderRadius.circular(8),
                onTap: () => setState(() => _filter = f),
                child: Column(
                  children: [
                    Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: _filter == f ? Theme.of(context).colorScheme.primary : Colors.transparent,
                          width: 3,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ColorFiltered(
                        colorFilter: ColorFilter.matrix(colourMatrixFor(ImageEdits(filter: f))),
                        child: RawImage(image: _image, fit: BoxFit.cover),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(_filterLabel(f), style: Theme.of(context).textTheme.labelSmall),
                  ],
                ),
              ),
            ),
        ],
      ),
    };
  }

  Widget _slider(String key, IconData icon, String label, double value, ValueChanged<double> onChanged) => Row(
    children: [
      Icon(icon, size: 20),
      const SizedBox(width: 8),
      SizedBox(width: 96, child: Text(label, overflow: TextOverflow.ellipsis)),
      Expanded(
        child: Slider(
          key: Key(key),
          value: value,
          min: -1,
          max: 1,
          divisions: 40,
          label: (value * 100).round().toString(),
          onChanged: onChanged,
        ),
      ),
      SizedBox(width: 36, child: Text((value * 100).round().toString(), textAlign: TextAlign.end)),
    ],
  );

  Widget _toolBar() {
    final l10n = context.l10n;
    Widget item(_Tool t, IconData icon, String label) => Expanded(
      child: InkWell(
        key: Key('edit.tool.${t.name}'),
        onTap: () => setState(() => _tool = t),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: _tool == t ? Theme.of(context).colorScheme.primary : null),
              Text(
                label,
                style: TextStyle(color: _tool == t ? Theme.of(context).colorScheme.primary : null, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
    return SafeArea(
      top: false,
      child: Row(
        children: [
          item(_Tool.crop, Icons.crop, l10n.imgEditCrop),
          item(_Tool.adjust, Icons.tune, l10n.imgEditAdjust),
          item(_Tool.filter, Icons.auto_awesome_outlined, l10n.imgEditFilters),
        ],
      ),
    );
  }

  String _aspectLabel(CropAspect a) => switch (a) {
    CropAspect.original => context.l10n.imgEditAspectOriginal,
    CropAspect.square => '1:1',
    CropAspect.landscape43 => '4:3',
    CropAspect.portrait34 => '3:4',
    CropAspect.wide169 => '16:9',
    CropAspect.tall916 => '9:16',
  };

  String _filterLabel(ImageFilterPreset f) {
    final l10n = context.l10n;
    return switch (f) {
      ImageFilterPreset.none => l10n.imgEditFilterNone,
      ImageFilterPreset.mono => l10n.imgEditFilterMono,
      ImageFilterPreset.sepia => l10n.imgEditFilterSepia,
      ImageFilterPreset.warm => l10n.imgEditFilterWarm,
      ImageFilterPreset.cool => l10n.imgEditFilterCool,
      ImageFilterPreset.vivid => l10n.imgEditFilterVivid,
    };
  }
}

/// Dims everything outside the crop frame and draws a thirds grid.
class _FramePainter extends CustomPainter {
  _FramePainter(this.frame);

  final Rect frame;

  @override
  void paint(Canvas canvas, Size size) {
    final outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(frame);
    canvas.drawPath(outside, Paint()..color = const Color(0xAA000000));
    final line = Paint()
      ..color = const Color(0x66FFFFFF)
      ..strokeWidth = 1;
    for (var i = 1; i < 3; i++) {
      final x = frame.left + frame.width * i / 3;
      final y = frame.top + frame.height * i / 3;
      canvas
        ..drawLine(Offset(x, frame.top), Offset(x, frame.bottom), line)
        ..drawLine(Offset(frame.left, y), Offset(frame.right, y), line);
    }
    canvas.drawRect(
      frame,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_FramePainter old) => old.frame != frame;
}
