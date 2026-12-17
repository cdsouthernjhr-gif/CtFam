import 'dart:typed_data';

import 'package:familysync/core/image_edit/image_edit_ops.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

/// 4×2 PNG (with alpha, so the output stays lossless PNG): left half red,
/// right half blue.
Uint8List _redBlue({int w = 4, int h = 2}) {
  final im = img.Image(width: w, height: h, numChannels: 4);
  for (final p in im) {
    if (p.x < w / 2) {
      p.setRgba(255, 0, 0, 255);
    } else {
      p.setRgba(0, 0, 255, 255);
    }
  }
  return Uint8List.fromList(img.encodePng(im));
}

img.Image _run(ImageEdits e, {Uint8List? bytes, int maxSide = 4096}) {
  final (out, type) = renderEdits((bytes: bytes ?? _redBlue(), edits: e, maxSide: maxSide, quality: 90));
  expect(type, 'image/png');
  return img.decodePng(out)!;
}

void main() {
  test('default edits are the identity', () {
    const e = ImageEdits();
    expect(e.isIdentity, isTrue);
    expect(colourMatrixFor(e), [1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0]);
    expect(const ImageEdits(quarterTurns: 4).isIdentity, isTrue);
    expect(const ImageEdits(flipH: true).isIdentity, isFalse);
    expect(const ImageEdits(cropWidth: 0.5).hasCrop, isTrue);
  });

  test('crop from the on-screen frame', () {
    // 400×200 image under a 200×200 frame: covering scale is 1.
    expect(coverScale(400, 200, 200, 200), 1);
    var c = cropFromView(imageW: 400, imageH: 200, frameW: 200, frameH: 200, scale: 1, dx: 0, dy: 0);
    expect(c, (0.25, 0.0, 0.5, 1.0));
    // Image moved 100px right: the frame shows its left half.
    c = cropFromView(imageW: 400, imageH: 200, frameW: 200, frameH: 200, scale: 1, dx: 100, dy: 0);
    expect(c, (0.0, 0.0, 0.5, 1.0));
    // Zoomed ×2: a quarter of the width, half the height, centred.
    c = cropFromView(imageW: 400, imageH: 200, frameW: 200, frameH: 200, scale: 2, dx: 0, dy: 0);
    expect(c, (0.375, 0.25, 0.25, 0.5));
    // Moved too far: stays inside the image.
    c = cropFromView(imageW: 400, imageH: 200, frameW: 200, frameH: 200, scale: 1, dx: -9999, dy: 0);
    expect(c.$1, 0.5);
    expect(fitFrame(1, 300, 500), (300.0, 300.0));
    expect(fitFrame(2, 300, 500), (300.0, 150.0));
  });

  test('rotate is clockwise, like the preview', () {
    final im = _run(const ImageEdits(quarterTurns: 1));
    expect((im.width, im.height), (2, 4));
    expect(im.getPixel(0, 0).r, 255); // the left (red) side is now on top
    expect(im.getPixel(0, 3).b, 255);
  });

  test('flip and crop', () {
    var im = _run(const ImageEdits(flipH: true));
    expect(im.getPixel(0, 0).b, 255);
    expect(im.getPixel(3, 0).r, 255);

    im = _run(const ImageEdits(cropWidth: 0.5));
    expect((im.width, im.height), (2, 2));
    expect(im.every((p) => p.r == 255 && p.b == 0), isTrue);

    im = _run(const ImageEdits(flipH: true, cropWidth: 0.5));
    expect(im.every((p) => p.b == 255 && p.r == 0), isTrue);
  });

  test('colour: black & white and brightness', () {
    var im = _run(const ImageEdits(filter: ImageFilterPreset.mono));
    final p = im.getPixel(0, 0);
    expect(p.r, p.g);
    expect(p.g, p.b);

    im = _run(const ImageEdits(brightness: 1));
    expect(im.getPixel(3, 0).r, greaterThan(90)); // blue gets lighter
    expect(im.getPixel(3, 0).a, 255);
  });

  test('large photos are scaled down; plain photos become JPEG', () {
    final im = _run(const ImageEdits(flipH: true), bytes: _redBlue(w: 400, h: 100), maxSide: 200);
    expect((im.width, im.height), (200, 50));

    final rgb = img.Image(width: 10, height: 10);
    final jpg = Uint8List.fromList(img.encodeJpg(rgb));
    final (out, type) = renderEdits((bytes: jpg, edits: const ImageEdits(quarterTurns: 1), maxSide: 100, quality: 80));
    expect(type, 'image/jpeg');
    expect(img.decodeJpg(out)!.width, 10);
  });

  test('not an image', () {
    expect(
      () => renderEdits((
        bytes: Uint8List.fromList([1, 2, 3]),
        edits: const ImageEdits(flipH: true),
        maxSide: 10,
        quality: 80,
      )),
      throwsFormatException,
    );
  });
}
