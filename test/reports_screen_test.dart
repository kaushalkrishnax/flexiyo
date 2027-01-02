import 'dart:async';

import 'package:flexiyo/screens/settings/reports_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('shows loading skeleton while reports are loading',
      (tester) async {
    final completer = Completer<List<UserReportItem>>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          userReportsProvider.overrideWith((ref) => completer.future),
        ],
        child: const MaterialApp(home: ReportsScreen()),
      ),
    );

    expect(find.text('My Reports'), findsOneWidget);
    expect(find.text('No reports submitted yet.'), findsNothing);
    completer.complete(const []);
    await tester.pumpAndSettle();
  });

  testWidgets('shows empty state when caller has no reports', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          userReportsProvider.overrideWith((ref) async => const []),
        ],
        child: const MaterialApp(home: ReportsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No reports submitted yet.'), findsOneWidget);
  });

  testWidgets('shows error state and retries on tap', (tester) async {
    var attempts = 0;
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, __) => null,
        overrides: [
          userReportsProvider.overrideWith((ref) async {
            attempts += 1;
            if (attempts == 1) throw Exception('network down');
            return const [];
          }),
        ],
        child: const MaterialApp(home: ReportsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Could not load your reports.'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(attempts, 2);
    expect(find.text('No reports submitted yet.'), findsOneWidget);
  });

  testWidgets('filters reports and opens detail stepper popup', (tester) async {
    final sample = [
      const UserReportItem(
        id: 'rep-1',
        type: 'profile',
        reason: 'spam',
        status: 'pending',
        createdAt: 1700000000,
        updatedAt: 1700000000,
        targetLabel: '@spammer',
        timeline: [ReportTimelineStep(status: 'pending', at: 1700000000)],
      ),
      const UserReportItem(
        id: 'rep-2',
        type: 'message',
        reason: 'harassment',
        status: 'resolved',
        createdAt: 1700000100,
        updatedAt: 1700000200,
        targetLabel: 'Message from @badactor',
        timeline: [
          ReportTimelineStep(status: 'pending', at: 1700000100),
          ReportTimelineStep(status: 'resolved', at: 1700000200),
        ],
        resolvedNote: 'Action taken under community guidelines.',
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          userReportsProvider.overrideWith((ref) async => sample),
        ],
        child: const MaterialApp(home: ReportsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('@spammer'), findsOneWidget);
    expect(find.text('Message from @badactor'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Resolved'));
    await tester.pumpAndSettle();

    expect(find.text('@spammer'), findsNothing);
    expect(find.text('Message from @badactor'), findsOneWidget);

    await tester.tap(find.text('Message from @badactor'));
    await tester.pumpAndSettle();

    expect(find.text('Submitted'), findsOneWidget);
    expect(find.text('Under Review'), findsOneWidget);
    expect(find.text('Action Taken'), findsOneWidget);
    expect(
        find.text('Action taken under community guidelines.'), findsOneWidget);
    expect(find.text('Appeal / Add details'), findsOneWidget);
  });
}
