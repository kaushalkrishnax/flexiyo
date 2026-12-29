import 'package:flexiyo/widgets/chat/typing_indicator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Finder _dots() => find.descendant(
      of: find.descendant(
        of: find.byType(TypingIndicator),
        matching: find.byType(AnimatedBuilder),
      ),
      matching: find.byWidgetPredicate((widget) {
        if (widget is! Container || widget.decoration is! BoxDecoration) {
          return false;
        }
        return (widget.decoration! as BoxDecoration).shape == BoxShape.circle;
      }),
    );

List<Color?> _dotColors(WidgetTester tester) => tester
    .widgetList<Container>(_dots())
    .map((dot) => (dot.decoration! as BoxDecoration).color)
    .toList();

List<Offset> _dotPositions(WidgetTester tester) =>
    _dots().evaluate().map((element) {
      final box = element.renderObject! as RenderBox;
      return box.localToGlobal(Offset.zero);
    }).toList();

void main() {
  testWidgets('typing dots stay fixed while their colors cycle in order',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: TypingIndicator()),
      ),
    );

    const active = Color(0xFF000B13);
    final inactive = Colors.black.withValues(alpha: 0.28);

    final initialPositions = _dotPositions(tester);
    expect(_dotColors(tester), [active, inactive, inactive]);

    await tester.pump(const Duration(milliseconds: 350));
    expect(_dotColors(tester), [inactive, active, inactive]);
    expect(_dotPositions(tester), initialPositions);

    await tester.pump(const Duration(milliseconds: 300));
    expect(_dotColors(tester), [inactive, inactive, active]);
    expect(_dotPositions(tester), initialPositions);

    await tester.pump(const Duration(milliseconds: 300));
    expect(_dotColors(tester), [active, inactive, inactive]);
    expect(_dotPositions(tester), initialPositions);
  });
}
