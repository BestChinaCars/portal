import 'package:fl_clash/agent/access.dart';
import 'package:fl_clash/agent/gateway.dart';
import 'package:fl_clash/common/app_ports.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/agent_process.dart';

class _Window extends Fake implements WindowPort {
  int shows = 0;

  @override
  Future<void> show() async => shows++;
}

void main() {
  for (final locale in AppLocalizations.delegate.supportedLocales) {
    testWidgets(
      'Agent access in $locale: setup through approval on a small screen',
      (tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final previous = windowPort;
        final window = _Window();
        windowPort = window;
        addTearDown(() => windowPort = previous);
        final process = TestAgentProcess();
        final container = ProviderContainer();
        String? clipboard;
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = (call.arguments as Map)['text'] as String;
          }
          return null;
        });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        Future<void> tap(Finder target) async {
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          expect(target.hitTestable(), findsOneWidget);
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        try {
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: MaterialApp(
                locale: locale,
                supportedLocales: AppLocalizations.delegate.supportedLocales,
                localizationsDelegates: const [
                  AppLocalizations.delegate,
                  ...GlobalMaterialLocalizations.delegates,
                ],
                home: AgentAccessHost(
                  start: () async => process,
                  child: Builder(
                    builder: (context) => Scaffold(
                      body: TextButton(
                        onPressed: () => showDialog<void>(
                          context: context,
                          builder: (_) => const AgentAccess(),
                        ),
                        child: const Text('Open'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final l = AppLocalizations.of(tester.element(find.text('Open')));
          await tap(find.text('Open'));
          expect(find.text(l.agentIntro), findsOneWidget);
          expect(process.output.hasListener, isFalse);
          await tap(find.text(l.agentEnable));
          expect(process.output.hasListener, isTrue);
          process.emit({
            'event': 'card',
            'card': {
              'app': 'https://127.0.0.1:19444',
              'expiresAt': DateTime(
                2030,
                1,
                1,
                18,
                30,
                59,
              ).toUtc().toIso8601String(),
              'fingerprint': 'sha256:${'a' * 64}',
              'pairingId': 'p_${'b' * 43}',
              'code': '01234567',
            },
          });
          await tester.pumpAndSettle();
          expect(find.text(l.agentWaiting), findsOneWidget);
          expect(find.textContaining(RegExp(r'18\D+30\D+59')), findsOneWidget);
          expect(find.text('0123 4567'), findsOneWidget);
          expect(
            find.byKey(const Key('agent-share')).hitTestable(),
            findsOneWidget,
          );
          await tap(find.text(l.agentShare));
          expect(clipboard, startsWith(l.agentPrompt));
          expect(clipboard, contains('portal_pair'));
          expect(clipboard, isNot(contains('01234567')));
          await tap(find.text(l.agentCopyPin));
          expect(clipboard, '01234567');

          const scopes = [
            'observe',
            'logs.read',
            'profiles.read',
            'diagnostics',
            'probe',
            'route.write',
            'mode.write',
            'tunnel.start',
            'tunnel.stop',
          ];
          process.emit({
            'event': 'pending',
            'grantId': 'g_fixture',
            'clientName': 'portalctl',
            'fingerprint': 'sha256:${'c' * 64}',
            'scopes': scopes,
          });
          await tester.pumpAndSettle();
          // The user may have minimized Portal to talk to their agent. Bring the
          // existing window back without opening a second copy of this dialog.
          expect(window.shows, 1);
          expect(find.byType(AgentAccess), findsOneWidget);
          expect(find.text(l.agentPermissions), findsOneWidget);
          expect(find.text('0123 4567'), findsNothing);
          for (final scope in scopes) {
            expect(find.text(scope), findsNothing);
          }
          await tap(find.byKey(const Key('agent-all')));
          await tap(find.byKey(const Key('agent-grant')));
          expect(process.commands.single['scopes'], scopes);
          process.emit({'event': 'approved'});
          await tester.pumpAndSettle();
          expect(find.text(l.agentGranted), findsOneWidget);
          expect(find.textContaining(l.agentStopVpn), findsOneWidget);
          await tap(find.text(l.done));
          expect(process.killed, isFalse);
          await tap(find.text('Open'));
          expect(find.text(l.agentGranted), findsOneWidget);
          await tap(find.text(l.agentStop));
          expect(process.killed, isTrue);
          expect(
            container.read(appSettingProvider).agentAccessEnabled,
            isFalse,
          );
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          container.dispose();
        }
      },
    );
  }
}
