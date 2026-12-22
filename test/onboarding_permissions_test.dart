import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/core/di/service_locator.dart';
import 'package:my_lecto/core/permissions/permission_service.dart';
import 'package:my_lecto/features/onboarding/presentation/onboarding_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The first minute in the app, when Android asks about the microphone.
///
/// Refuse it twice and Android stops asking. The button then did nothing at
/// all, and refusing reminders was answered with "Done".
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const microphone = 7;
  const notification = 17;
  const denied = 0;
  const granted = 1;
  const permanentlyDenied = 4;

  late Map<int, int> status;
  late Map<int, int> answer;
  late int settingsOpened;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    if (!sl.isRegistered<PermissionService>()) {
      sl.registerLazySingleton<PermissionService>(() => PermissionService());
    }
    status = {microphone: denied, notification: denied};
    answer = {};
    settingsOpened = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter.baseflow.com/permissions/methods'),
          (call) async {
            switch (call.method) {
              case 'checkPermissionStatus':
                return status[call.arguments as int] ?? denied;
              case 'requestPermissions':
                final asked = (call.arguments as List).cast<int>();
                for (final p in asked) {
                  status[p] = answer[p] ?? denied;
                }
                return {for (final p in asked) p: status[p]};
              case 'openAppSettings':
                settingsOpened++;
                return true;
            }
            return null;
          },
        );
  });

  Future<void> show(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MaterialApp(home: OnboardingScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show me'));
    await tester.pumpAndSettle();
  }

  testWidgets('allowing the microphone says it is ready', (tester) async {
    answer[microphone] = granted;
    await show(tester);

    await tester.tap(find.text('Allow the microphone'));
    await tester.pumpAndSettle();

    expect(find.text('Ready to record'), findsOneWidget);
    expect(find.text('Next'), findsOneWidget);
  });

  testWidgets('a microphone Android will not ask about again leads to '
      'Settings', (tester) async {
    status[microphone] = permanentlyDenied;
    await show(tester);

    await tester.tap(find.text('Allow the microphone'));
    await tester.pumpAndSettle();

    expect(find.textContaining('cannot record without it'), findsOneWidget);
    await tester.tap(find.text('Open settings'));
    await tester.pumpAndSettle();
    expect(settingsOpened, 1);

    // Allowed in Settings, then back to the app.
    status[microphone] = granted;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(find.text('Ready to record'), findsOneWidget);
  });

  testWidgets('refused reminders are not called done', (tester) async {
    answer[microphone] = granted;
    answer[notification] = denied;
    await show(tester);
    await tester.tap(find.text('Allow the microphone'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Turn reminders on'));
    await tester.pumpAndSettle();

    expect(find.text('Done'), findsNothing);
    expect(find.textContaining('Reminders are off'), findsOneWidget);
    expect(find.text('Open settings'), findsOneWidget);
  });
}
