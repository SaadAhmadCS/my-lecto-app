import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/core/ui/motion.dart';

/// An overshooting curve driving a decoration is a crash waiting for a tab
/// switch: lerping a shadow or a border multiplies it by a `t` that has gone
/// past 1 — or, on the way out, below 0 — and Flutter asserts on a negative
/// blur or a negative border width.
///
/// These tests pin both halves of the rule: [Motion.pop] may move things,
/// [Motion.shape] is what anything that draws a shape must use.
void main() {
  test('the shape curve never leaves 0…1', () {
    for (var i = 0; i <= 100; i++) {
      final v = Motion.shape.transform(i / 100);
      expect(
        v,
        inInclusiveRange(0.0, 1.0),
        reason: 'Motion.shape overshot at t=${i / 100}',
      );
    }
  });

  test('the pop curve does overshoot — which is why it is kept apart', () {
    final peak = List.generate(
      101,
      (i) => Motion.pop.transform(i / 100),
    ).reduce((a, b) => a > b ? a : b);
    expect(peak, greaterThan(1.0));
  });

  testWidgets('a shadowed box animating out does not throw', (tester) async {
    // This is the nav dock's selected pill, in miniature: it gains and loses
    // a shadow. On the wrong curve, deselecting it throws mid-animation.
    Widget pill({required bool selected}) => MaterialApp(
      home: Center(
        child: AnimatedContainer(
          duration: Motion.base,
          curve: Motion.shape,
          width: 48,
          height: 44,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(21),
            color: selected ? Colors.orange : null,
            boxShadow: selected
                ? const [
                    BoxShadow(
                      color: Colors.orange,
                      blurRadius: 24,
                      spreadRadius: -6,
                      offset: Offset(0, 8),
                    ),
                  ]
                : null,
          ),
        ),
      ),
    );

    await tester.pumpWidget(pill(selected: true));
    await tester.pumpAndSettle();

    await tester.pumpWidget(pill(selected: false));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 30));
      expect(
        tester.takeException(),
        isNull,
        reason: 'the pill threw while losing its shadow',
      );
    }
  });

  testWidgets('a bordered tick filling in does not throw', (tester) async {
    Widget tick({required bool done}) => MaterialApp(
      home: Center(
        child: AnimatedContainer(
          duration: Motion.base,
          curve: Motion.shape,
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: done ? Colors.green : Colors.white,
            border: done ? null : Border.all(color: Colors.grey, width: 2),
          ),
        ),
      ),
    );

    await tester.pumpWidget(tick(done: false));
    await tester.pumpAndSettle();

    await tester.pumpWidget(tick(done: true));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 30));
      expect(
        tester.takeException(),
        isNull,
        reason: 'the tick threw while losing its border',
      );
    }
  });
}
