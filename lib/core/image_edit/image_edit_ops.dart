import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Crop frame shapes offered by the editor.
enum CropAspect {
  original(null),
  square(1),
  landscape43(4 / 3),
  portrait34(3 / 4),
  wide169(16 / 9),
  tall916(9 / 16);

  const CropAspect(this.ratio);

  /// Width / height; null = the (rotated) image's own shape.
  final double? ratio;
}

/// Colour presets.
enum ImageFilterPreset { none, mono, sepia, warm, cool, vivid }

/// Everything the user changed. Crop is a rectangle in the rotated and
/// flipped image, as fractions (0..1) of its width and height.
class ImageEdits {
  const ImageEdits({
    this.quarterTurns = 0,
    this.flipH = false,
    this.cropLeft = 0,
    this.cropTop = 0,
    this.cropWidth = 1,
    this.cropHeight = 1,
    this.brightness = 0,
    this.contrast = 0,
    this.saturation = 0,
    this.filter = ImageFilterPreset.none,
  });

  /// Clockwise quarter turns (0..3).
  final int quarterTurns;
  final bool flipH;
  final double cropLeft, cropTop, cropWidth, cropHeight;

  /// -1..1 each; 0 = unchanged.
  final double brightness, contrast, saturation;
  final ImageFilterPreset filter;

  bool get hasCrop => cropLeft > 0.0005 || cropTop > 0.0005 || cropWidth < 0.999 || cropHeight < 0.999;
  bool get hasColour => brightness != 0 || contrast != 0 || saturation != 0 || filter != ImageFilterPreset.none;
  bool get isIdentity => quarterTurns % 4 == 0 && !flipH && !hasCrop && !hasColour;

  ImageEdits copyWith({
    int? quarterTurns,
    bool? flipH,
    double? cropLeft,
    double? cropTop,
    double? cropWidth,
    double? cropHeight,
    double? brightness,
    double? contrast,
    double? saturation,
    ImageFilterPreset? filter,
  }) => ImageEdits(
    quarterTurns: quarterTurns ?? this.quarterTurns,
    flipH: flipH ?? this.flipH,
    cropLeft: cropLeft ?? this.cropLeft,
    cropTop: cropTop ?? this.cropTop,
    cropWidth: cropWidth ?? this.cropWidth,
    cropHeight: cropHeight ?? this.cropHeight,
    brightness: brightness ?? this.brightness,
    contrast: contrast ?? this.contrast,
    saturation: saturation ?? this.saturation,
    filter: filter ?? this.filter,
  );
}

// ------------------------------------------------------------------ colour

/// 4x5 colour matrix (row-major, offsets in 0..255) as used by
/// `ColorFilter.matrix`, so the preview and the saved file match.
List<double> colourMatrixFor(ImageEdits e) {
  var m = _identity();
  m = _mul(_filterMatrix(e.filter), m);
  if (e.saturation != 0) m = _mul(_saturation(1 + e.saturation), m);
  if (e.contrast != 0) {
    final c = 1 + e.contrast * 0.6;
    final o = 128 * (1 - c);
    m = _mul([c, 0, 0, 0, o, 0, c, 0, 0, o, 0, 0, c, 0, o, 0, 0, 0, 1, 0], m);
  }
  if (e.brightness != 0) {
    final b = e.brightness * 100;
    m = _mul([1, 0, 0, 0, b, 0, 1, 0, 0, b, 0, 0, 1, 0, b, 0, 0, 0, 1, 0], m);
  }
  return m;
}

List<double> _identity() => [1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0];

List<double> _saturation(double s) {
  const lr = 0.2126, lg = 0.7152, lb = 0.0722;
  final sr = (1 - s) * lr, sg = (1 - s) * lg, sb = (1 - s) * lb;
  return [sr + s, sg, sb, 0, 0, sr, sg + s, sb, 0, 0, sr, sg, sb + s, 0, 0, 0, 0, 0, 1, 0];
}

List<double> _filterMatrix(ImageFilterPreset f) => switch (f) {
  ImageFilterPreset.none => _identity(),
  ImageFilterPreset.mono => _saturation(0),
  ImageFilterPreset.sepia => [
    0.393, 0.769, 0.189, 0, 0, //
    0.349, 0.686, 0.168, 0, 0,
    0.272, 0.534, 0.131, 0, 0,
    0, 0, 0, 1, 0,
  ],
  ImageFilterPreset.warm => [1.08, 0, 0, 0, 8, 0, 1.0, 0, 0, 4, 0, 0, 0.9, 0, -6, 0, 0, 0, 1, 0],
  ImageFilterPreset.cool => [0.92, 0, 0, 0, -6, 0, 1.0, 0, 0, 2, 0, 0, 1.1, 0, 10, 0, 0, 0, 1, 0],
  ImageFilterPreset.vivid => _mul(_saturation(1.35), [
    1.1,
    0,
    0,
    0,
    -12.8,
    0,
    1.1,
    0,
    0,
    -12.8,
    0,
    0,
    1.1,
    0,
    -12.8,
    0,
    0,
    0,
    1,
    0,
  ]),
};

/// a × b (apply b first, then a).
List<double> _mul(List<double> a, List<double> b) {
  final out = List<double>.filled(20, 0);
  for (var r = 0; r < 4; r++) {
    for (var c = 0; c < 5; c++) {
      var v = 0.0;
      for (var k = 0; k < 4; k++) {
        v += a[r * 5 + k] * b[k * 5 + c];
      }
      if (c == 4) v += a[r * 5 + 4];
      out[r * 5 + c] = v;
    }
  }
  return out;
}

void _applyMatrix(img.Image image, List<double> m) {
  for (final p in image) {
    final r = p.r.toDouble(), g = p.g.toDouble(), b = p.b.toDouble(), a = p.a.toDouble();
    p
      ..r = (m[0] * r + m[1] * g + m[2] * b + m[3] * a + m[4]).clamp(0, 255)
      ..g = (m[5] * r + m[6] * g + m[7] * b + m[8] * a + m[9]).clamp(0, 255)
      ..b = (m[10] * r + m[11] * g + m[12] * b + m[13] * a + m[14]).clamp(0, 255);
  }
}

// ------------------------------------------------------------------ crop geometry

/// Where the crop frame sits over the image, from the on-screen state:
/// the image (already rotated) of [imageW]×[imageH] pixels is drawn at
/// [scale] screen pixels per image pixel, with its centre offset by
/// ([dx], [dy]) from the centre of a [frameW]×[frameH] frame.
/// Returns (left, top, width, height) as fractions of the image.
(double, double, double, double) cropFromView({
  required double imageW,
  required double imageH,
  required double frameW,
  required double frameH,
  required double scale,
  required double dx,
  required double dy,
}) {
  final w = (frameW / scale).clamp(1.0, imageW);
  final h = (frameH / scale).clamp(1.0, imageH);
  final cx = imageW / 2 - dx / scale;
  final cy = imageH / 2 - dy / scale;
  final left = (cx - w / 2).clamp(0.0, imageW - w);
  final top = (cy - h / 2).clamp(0.0, imageH - h);
  return (left / imageW, top / imageH, w / imageW, h / imageH);
}

/// Scale at which an image of [imageW]×[imageH] just covers a frame.
double coverScale(double imageW, double imageH, double frameW, double frameH) =>
    math.max(frameW / imageW, frameH / imageH);

/// Largest frame of [ratio] (w/h) that fits in [maxW]×[maxH].
(double, double) fitFrame(double ratio, double maxW, double maxH) {
  if (maxW / maxH > ratio) return (maxH * ratio, maxH);
  return (maxW, maxW / ratio);
}

// ------------------------------------------------------------------ render

/// Input for [renderEdits] (sent to a background isolate).
typedef RenderJob = ({Uint8List bytes, ImageEdits edits, int maxSide, int quality});

/// Applies [ImageEdits] and returns (bytes, content type). PNGs with
/// transparency stay PNG; everything else becomes JPEG. Throws
/// [FormatException] when the bytes are not an image.
(Uint8List, String) renderEdits(RenderJob job) {
  final decoded = img.decodeImage(job.bytes);
  if (decoded == null) throw const FormatException('not an image');
  var im = img.bakeOrientation(decoded);
  final e = job.edits;
  final turns = e.quarterTurns % 4;
  if (turns != 0) im = img.copyRotate(im, angle: 90 * turns);
  if (e.flipH) im = img.flipHorizontal(im);
  if (e.hasCrop) {
    final x = (e.cropLeft * im.width).round().clamp(0, im.width - 1);
    final y = (e.cropTop * im.height).round().clamp(0, im.height - 1);
    final w = (e.cropWidth * im.width).round().clamp(1, im.width - x);
    final h = (e.cropHeight * im.height).round().clamp(1, im.height - y);
    im = img.copyCrop(im, x: x, y: y, width: w, height: h);
  }
  final longest = math.max(im.width, im.height);
  if (longest > job.maxSide) {
    im = im.width >= im.height
        ? img.copyResize(im, width: job.maxSide, interpolation: img.Interpolation.average)
        : img.copyResize(im, height: job.maxSide, interpolation: img.Interpolation.average);
  }
  if (e.hasColour) _applyMatrix(im, colourMatrixFor(e));
  final keepAlpha = im.hasAlpha && img.findFormatForData(job.bytes) == img.ImageFormat.png;
  if (keepAlpha) return (Uint8List.fromList(img.encodePng(im)), 'image/png');
  return (Uint8List.fromList(img.encodeJpg(im, quality: job.quality)), 'image/jpeg');
}
