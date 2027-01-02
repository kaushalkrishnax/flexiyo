import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flexiyo/widgets/safety/report_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _SpyApiService extends ApiService {
  _SpyApiService() : super(SecureKeys.instance);

  Map<String, dynamic>? lastSubmission;

  @override
  Future<Map<String, dynamic>> submitReport({
    required String type,
    required String contentId,
    required String reason,
    String? details,
  }) async {
    lastSubmission = {
      'type': type,
      'contentId': contentId,
      'reason': reason,
      if (details != null) 'details': details,
    };
    return {'reportId': 'rep-999', 'status': 'pending'};
  }
}

void main() {
  testWidgets('requires explicit reason selection and submits reason+details',
      (tester) async {
    final spy = _SpyApiService();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiServiceProvider.overrideWithValue(spy),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => FilledButton(
                onPressed: () => showReportSheet(
                  context,
                  ref: ref,
                  targetType: ReportTargetType.profile,
                  targetId: 'profile-123',
                  targetLabel: '@alice',
                ),
                child: const Text('Open report'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open report'));
    await tester.pumpAndSettle();

    final submitBtn = find.widgetWithText(FilledButton, 'Submit report');
    expect(tester.widget<FilledButton>(submitBtn).onPressed, isNull);

    final spamOption = find.text('Spam or scam');
    await tester.ensureVisible(spamOption);
    await tester.pumpAndSettle();
    await tester.tap(spamOption);
    await tester.pumpAndSettle();

    expect(tester.widget<FilledButton>(submitBtn).onPressed, isNotNull);

    final detailsField = find.byType(TextField);
    await tester.ensureVisible(detailsField);
    await tester.pumpAndSettle();
    await tester.enterText(detailsField, 'Repeated scam links');
    await tester.pumpAndSettle();

    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    expect(spy.lastSubmission, {
      'type': 'profile',
      'contentId': 'profile-123',
      'reason': 'spam',
      'details': 'Repeated scam links',
    });
    expect(spy.lastSubmission!.containsKey('argon2idHash'), isFalse);
  });
}
