import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:GMTTurnTableBLE/turntable_plot.dart';
import 'package:GMTTurnTableBLE/ac_servo_plot.dart';

class _Raster {
  const _Raster(this.bytes, this.width);

  final Uint8List bytes;
  final int width;

  Color pixel(int x, int y) {
    final offset = (y * width + x) * 4;
    return Color.fromARGB(
      bytes[offset + 3],
      bytes[offset],
      bytes[offset + 1],
      bytes[offset + 2],
    );
  }
}

Future<_Raster> _raster(
  WidgetTester tester,
  CustomPainter painter, {
  Size size = const Size(320, 180),
}) async => (await tester.runAsync(() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawColor(Colors.white, BlendMode.src);
  canvas.translate(10, 10);
  painter.paint(canvas, size);
  final picture = recorder.endRecording();
  final image = await picture.toImage(
    size.width.toInt() + 20,
    size.height.toInt() + 20,
  );
  final bytes = (await image.toByteData(
    format: ui.ImageByteFormat.rawRgba,
  ))!.buffer.asUint8List();
  image.dispose();
  picture.dispose();
  return _Raster(bytes, size.width.toInt() + 20);
}))!;

Future<CustomPainter> _mountPlot(
  WidgetTester tester,
  List<TurntablePlotPoint> points, {
  List<TurntablePlotPoint> deviation = const [],
  TurntablePlotBounds? bounds,
}) async {
  final repaint = ValueNotifier(0);
  addTearDown(repaint.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: SizedBox(
        width: 320,
        child: TurntablePlot(
          repaint: repaint,
          rpm: () => points,
          deviation: () => deviation,
          bounds: bounds,
        ),
      ),
    ),
  );
  return tester
      .widget<CustomPaint>(
        find.descendant(
          of: find.byType(TurntablePlot),
          matching: find.byType(CustomPaint),
        ),
      )
      .painter!;
}

bool _blue(Color color) => color.b > 0.8 && color.r < 0.4 && color.g > 0.3;
bool _orange(Color color) =>
    color.r > 0.9 && color.g > 0.3 && color.g < 0.8 && color.b < 0.25;

void main() {
  test(
    'bounds snapshot keeps automatic fallbacks without retaining mutable series',
    () {
      final rpm = [
        const TurntablePlotPoint(0, 30),
        const TurntablePlotPoint(1, 32),
      ];
      final bounds = TurntablePlotBounds.fromSeries(
        rpm: rpm,
        deviation: const [
          TurntablePlotPoint(0, 0.05),
          TurntablePlotPoint(1, 0.05),
        ],
      )!;
      expect(bounds.rpmMin, 30);
      expect(bounds.rpmMax, 32);
      expect(bounds.rpmSpan, 2);
      expect(bounds.deviationMin, closeTo(-0.05, 1e-12));
      expect(bounds.deviationMax, closeTo(0.15, 1e-12));
      rpm.add(const TurntablePlotPoint(2, 100));
      expect(bounds.rpmMax, 32);
      expect(
        TurntablePlotBounds.fromSeries(rpm: rpm, deviation: const [])!.rpmMax,
        100,
      );
      expect(
        TurntablePlotBounds.fromSeries(rpm: const [], deviation: const []),
        isNull,
      );
      expect(
        TurntablePlotBounds.fromSeries(
          rpm: const [TurntablePlotPoint(0, null), TurntablePlotPoint(1, 1)],
          deviation: const [],
        ),
        isNull,
      );
      final constant = TurntablePlotBounds.fromSeries(
        rpm: const [TurntablePlotPoint(0, 33), TurntablePlotPoint(1, 33)],
        deviation: const [],
      )!;
      expect(constant.rpmSpan, 1);
      expect(constant.deviationMin, -0.1);
      expect(constant.deviationMax, 0.1);
    },
  );

  test(
    'small ranges retain three through six decimal places in the legend',
    () {
      final tiny = TurntablePlotBounds.fromSeries(
        rpm: const [
          TurntablePlotPoint(0, 33.333331),
          TurntablePlotPoint(1, 33.333339),
        ],
        deviation: const [
          TurntablePlotPoint(0, -0.00002),
          TurntablePlotPoint(1, 0.00002),
        ],
      )!;
      expect(tiny.rpmFractionDigits, 6);
      expect(tiny.deviationFractionDigits, 5);
      expect(tiny.rpmMin.toStringAsFixed(tiny.rpmFractionDigits), '33.333331');
      final normal = TurntablePlotBounds.fromSeries(
        rpm: const [TurntablePlotPoint(0, 30), TurntablePlotPoint(1, 32)],
        deviation: const [],
      )!;
      expect(normal.rpmFractionDigits, 3);
    },
  );

  testWidgets(
    'fixed scale reveals smaller amplitude while time keeps advancing',
    (tester) async {
      final bounds = TurntablePlotBounds.fromSeries(
        rpm: const [TurntablePlotPoint(0, 0), TurntablePlotPoint(1, 2)],
        deviation: const [],
      )!;
      const smaller = [
        TurntablePlotPoint(10, 0.9),
        TurntablePlotPoint(11, 1.1),
        TurntablePlotPoint(12, 0.9),
      ];
      final locked = await _mountPlot(tester, smaller, bounds: bounds);
      final lockedImage = await _raster(tester, locked);
      expect(_blue(lockedImage.pixel(170, 91)), isTrue);
      expect(_blue(lockedImage.pixel(170, 11)), isFalse);
      final automatic = await _mountPlot(tester, smaller);
      final automaticImage = await _raster(tester, automatic);
      expect(_blue(automaticImage.pixel(170, 11)), isTrue);
      expect(_blue(automaticImage.pixel(170, 91)), isFalse);
      expect(bounds.rpmMin, 0);
      expect(bounds.rpmMax, 2);
    },
  );

  testWidgets('fixed out-of-range values clip and missing data stays empty', (
    tester,
  ) async {
    final bounds = TurntablePlotBounds.fromSeries(
      rpm: const [TurntablePlotPoint(0, 0), TurntablePlotPoint(1, 1)],
      deviation: const [],
    )!;
    final painter = await _mountPlot(tester, const [
      TurntablePlotPoint(10, -1),
      TurntablePlotPoint(11, 2),
      TurntablePlotPoint(12, -1),
    ], bounds: bounds);
    final raster = await _raster(tester, painter);
    expect(raster.pixel(170, 5), Colors.white);
    expect(raster.pixel(170, 195), Colors.white);
    final empty = await _mountPlot(tester, const [], bounds: bounds);
    final emptyRaster = await _raster(tester, empty);
    expect(_blue(emptyRaster.pixel(170, 91)), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('scale header toggles a snapshot and automatic scaling back on', (
    tester,
  ) async {
    final repaint = ValueNotifier(0);
    addTearDown(repaint.dispose);
    var points = const [
      TurntablePlotPoint(0, 0),
      TurntablePlotPoint(1, 2),
      TurntablePlotPoint(2, 0),
    ];
    TurntablePlotBounds? bounds;
    late StateSetter update;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            update = setState;
            return TurntablePlotCard(
              scaleLocked: bounds != null,
              onToggleScale: () => setState(() {
                bounds = bounds == null
                    ? TurntablePlotBounds.fromSeries(
                        rpm: points,
                        deviation: const [],
                      )
                    : null;
              }),
              plot: TurntablePlot(
                repaint: repaint,
                rpm: () => points,
                deviation: () => const [],
                bounds: bounds,
              ),
            );
          },
        ),
      ),
    );
    final toggle = find.byKey(const ValueKey('plot-scale-toggle'));
    expect(find.text('축 고정'), findsOneWidget);
    await tester.tap(toggle);
    await tester.pump();
    expect(find.text('자동 축'), findsOneWidget);
    update(
      () => points = const [
        TurntablePlotPoint(10, 0.9),
        TurntablePlotPoint(11, 1.1),
        TurntablePlotPoint(12, 0.9),
      ],
    );
    await tester.pump();
    var painter = tester
        .widget<CustomPaint>(
          find.descendant(
            of: find.byType(TurntablePlot),
            matching: find.byType(CustomPaint),
          ),
        )
        .painter!;
    expect(_blue((await _raster(tester, painter)).pixel(170, 91)), isTrue);
    await tester.tap(toggle);
    await tester.pump();
    expect(find.text('축 고정'), findsOneWidget);
    painter = tester
        .widget<CustomPaint>(
          find.descendant(
            of: find.byType(TurntablePlot),
            matching: find.byType(CustomPaint),
          ),
        )
        .painter!;
    expect(_blue((await _raster(tester, painter)).pixel(170, 11)), isTrue);
  });

  testWidgets('AC wrapper passes the same fixed bounds into the shared plot', (
    tester,
  ) async {
    final model = AcServoPlotModel();
    addTearDown(model.dispose);
    final bounds = TurntablePlotBounds.fromSeries(
      rpm: const [TurntablePlotPoint(0, 30), TurntablePlotPoint(1, 32)],
      deviation: const [],
    )!;
    await tester.pumpWidget(
      MaterialApp(
        home: AcServoPlot(model: model, bounds: bounds),
      ),
    );
    expect(
      tester.widget<TurntablePlot>(find.byType(TurntablePlot)).bounds,
      same(bounds),
    );
    expect(
      tester.widget<TurntablePlot>(find.byType(TurntablePlot)).height,
      180,
    );
  });

  testWidgets('shared card keeps FOC title, padding and 180px plot', (
    tester,
  ) async {
    final repaint = ValueNotifier(0);
    addTearDown(repaint.dispose);
    final points = List.generate(
      200,
      (i) => TurntablePlotPoint(
        i * 0.02,
        33.333 + (i % 40 < 20 ? i % 20 : 20 - i % 20) / 10000,
      ),
    );
    final deviations = List.generate(
      200,
      (i) => TurntablePlotPoint(i * 0.02, ((i % 24) - 12) / 20000),
    );
    const previewKey = ValueKey('plot-parity-preview');
    Widget card() => TurntablePlotCard(
      plot: TurntablePlot(
        repaint: repaint,
        rpm: () => points,
        deviation: () => deviations,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: RepaintBoundary(
              key: previewKey,
              child: SizedBox(
                width: 360,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('FOC'),
                    card(),
                    const SizedBox(height: 12),
                    const Text('AC Servo'),
                    card(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Plot (RPM / weighted dev%)'), findsNWidgets(2));
    expect(find.byType(TurntablePlotCard), findsNWidgets(2));
    for (final element in find.byType(TurntablePlot).evaluate()) {
      expect(tester.getSize(find.byWidget(element.widget)).height, 180);
    }
    for (final cardElement in find.byType(Card).evaluate()) {
      final cardWidget = cardElement.widget as Card;
      expect((cardWidget.child as Padding).padding, const EdgeInsets.all(12));
    }
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(previewKey),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1);
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      await File(
        'build/graph_parity_preview.png',
      ).writeAsBytes(png.buffer.asUint8List());
      image.dispose();
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('plot uses the full canvas, solid strokes and clipped FOC fill', (
    tester,
  ) async {
    final painter = await _mountPlot(
      tester,
      const [
        TurntablePlotPoint(0, 30),
        TurntablePlotPoint(1, 31),
        TurntablePlotPoint(2, 30),
      ],
      deviation: const [TurntablePlotPoint(0, -1), TurntablePlotPoint(2, 1)],
    );
    final raster = await _raster(tester, painter);
    expect(raster.pixel(5, 5), Colors.white);
    expect(raster.pixel(170, 180), const Color(0xffdddddd));
    expect(raster.pixel(260, 46).r, lessThan(raster.pixel(260, 47).r));
    expect(_blue(raster.pixel(90, 100)), isTrue);
    var orangePixels = 0;
    for (var x = 50; x < 100; x++) {
      final y = (180 - x / 320 * 180).round();
      if ([-1, 0, 1].any((dy) => _orange(raster.pixel(x + 10, y + 10 + dy)))) {
        orangePixels++;
      }
    }
    expect(orangePixels, greaterThan(40));
    expect(raster.pixel(335, 190), Colors.white);
  });

  for (final points in <List<TurntablePlotPoint>>[
    const [
      TurntablePlotPoint(0, 0),
      TurntablePlotPoint(1, 1),
      TurntablePlotPoint(2, null),
      TurntablePlotPoint(3, 1),
      TurntablePlotPoint(4, 0),
    ],
    const [
      TurntablePlotPoint(0, 0),
      TurntablePlotPoint(1, 1),
      TurntablePlotPoint(2, 1, breakBefore: true),
      TurntablePlotPoint(3, 0),
    ],
  ]) {
    testWidgets(
      'missing feedback breaks the line instead of bridging $points',
      (tester) async {
        final painter = await _mountPlot(tester, points);
        final raster = await _raster(tester, painter);
        expect(_blue(raster.pixel(170, 11)), isFalse);
        expect(raster.pixel(170, 11), const Color(0xffdddddd));
      },
    );
  }

  testWidgets('narrow and empty plots remain inside their canvas', (
    tester,
  ) async {
    final painter = await _mountPlot(tester, const []);
    final raster = await _raster(tester, painter, size: const Size(120, 180));
    expect(raster.pixel(5, 5), Colors.white);
    expect(raster.pixel(135, 11), Colors.white);
    expect(tester.takeException(), isNull);
  });
}
