import 'dart:typed_data';

import 'package:familysync/core/image_edit/image_edit_ops.dart';
import 'package:familysync/core/image_edit/image_editor_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import '../helpers/pump_app.dart';

Uint8List _png() {
  final im = img.Image(width: 40, height: 20);
  for (final p in im) {
    p.setRgb(p.x < 20 ? 255 : 0, 0, p.x < 20 ? 0 : 255);
  }
  return Uint8List.fromList(img.encodePng(im));
}

void main() {
  final bytes = _png();
  late List<RenderJob> jobs;
  late (Uint8List, String)? result;
  late bool closed;

  Future<void> open(WidgetTester tester, {CropAspect aspect = CropAspect.original}) async {
    jobs = [];
    result = null;
    closed = false;
    tester.view.physicalSize = const Size(1080, 2200);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    await pumpLocalized(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              key: const Key('open'),
              onPressed: () async {
                result = await showImageEditor(
                  context,
                  bytes,
                  'image/png',
                  initialAspect: aspect,
                  renderer: (job) async {
                    jobs.add(job);
                    return renderEdits(job);
                  },
                );
                closed = true;
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open')));
    await tester.pump();
    // Decoding the image happens outside the fake clock.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('edit.canvas')), findsOneWidget);
  }

  Future<void> done(WidgetTester tester) async {
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('edit.done')));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
  }

  testWidgets('Done without changes returns the original photo', (tester) async {
    await open(tester);
    expect(find.text('Edit gambar'), findsOneWidget);
    await done(tester);
    expect(closed, isTrue);
    expect(identical(result!.$1, bytes), isTrue);
    expect(jobs, isEmpty);
  });

  testWidgets('rotate, flip and a square crop are applied', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('edit.rotate')));
    await tester.tap(find.byKey(const Key('edit.flip')));
    await tester.tap(find.byKey(const Key('edit.aspect.square')));
    await tester.pump();
    await done(tester);
    final job = jobs.single;
    expect(job.edits.quarterTurns, 1);
    expect(job.edits.flipH, isTrue);
    // Rotated 20×40 under a square frame: full width, middle half of the height.
    expect(job.edits.cropWidth, closeTo(1, 0.001));
    expect(job.edits.cropHeight, closeTo(0.5, 0.001));
    expect(job.edits.cropTop, closeTo(0.25, 0.001));
    final out = img.decodeImage(result!.$1)!;
    expect((out.width, out.height), (20, 20));
  });

  testWidgets('zoom, light and filter', (tester) async {
    await open(tester, aspect: CropAspect.square);
    // Zoom slider to the far right (×5).
    await tester.drag(find.byKey(const Key('edit.zoom')), const Offset(600, 0));
    await tester.tap(find.byKey(const Key('edit.tool.adjust')));
    await tester.pumpAndSettle();
    await tester.drag(find.byKey(const Key('edit.brightness')), const Offset(80, 0));
    await tester.tap(find.byKey(const Key('edit.tool.filter')));
    await tester.pumpAndSettle();
    expect(find.text('Hitam putih'), findsOneWidget);
    await tester.tap(find.byKey(const Key('edit.filter.mono')));
    await tester.pump();
    await done(tester);
    final e = jobs.single.edits;
    expect(e.cropWidth, closeTo(0.1, 0.01)); // 20px of 40 at ×5 → a 4px-wide square
    expect(e.brightness, greaterThan(0));
    expect(e.filter, ImageFilterPreset.mono);
  });

  testWidgets('closing after changes asks first', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('edit.flip')));
    await tester.tap(find.byKey(const Key('edit.cancel')));
    await tester.pumpAndSettle();
    expect(find.text('Buang perubahan pada gambar ini?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('edit.discard')));
    await tester.pumpAndSettle();
    expect(closed, isTrue);
    expect(result, isNull);
  });
}
