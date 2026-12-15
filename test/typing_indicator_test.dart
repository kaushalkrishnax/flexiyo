import 'package:flexiyo/widgets/chat/typing_indicator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Finder _dots() => find.byWidgetPredicate((widget) {
      if (widget is! Container || widget.decoration is! BoxDecoration) {
        return false;
      }
      return (widget.decoration! as BoxDecoration).shape == BoxShape.circle;
    });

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

    final initialPositions = _dotPositions(tester);
    expect(_dotColors(tester), [Colors.white, Colors.grey, Colors.grey]);

    await tester.pump(const Duration(milliseconds: 350));
    expect(_dotColors(tester), [Colors.grey, Colors.white, Colors.grey]);
    expect(_dotPositions(tester), initialPositions);

    await tester.pump(const Duration(milliseconds: 300));
    expect(_dotColors(tester), [Colors.grey, Colors.grey, Colors.white]);
    expect(_dotPositions(tester), initialPositions);

    await tester.pump(const Duration(milliseconds: 300));
    expect(_dotColors(tester), [Colors.white, Colors.grey, Colors.grey]);
    expect(_dotPositions(tester), initialPositions);
  });
}
