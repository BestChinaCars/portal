import 'dart:convert';
import 'package:fl_clash/agent/desktop.dart';
import 'package:fl_clash/agent/api.dart';
import 'package:fl_clash/core/subscription_health.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/enum/enum.dart';
import 'helpers/test_profiles.dart';

class NoFailures extends SubscriptionRefreshFailuresNotifier {
  @override
  Set<int> build() => const {};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'real Riverpod adapter remains observational and tracks control changes',
    () async {
      final container = ProviderContainer(
        overrides: [
          profilesProvider.overrideWith(() => TestProfiles([])),
          subscriptionRefreshFailuresProvider.overrideWith(NoFailures.new),
          safeModeProvider.overrideWithValue(true),
        ],
      );
      addTearDown(container.dispose);
      final agent = DesktopAgent(container.read, () => true);
      final a = await agent.snapshot();
      final b = await agent.snapshot();
      expect(b.revision, a.revision);
      expect(b.state['phase'], 'Unknown');
      expect(b.available, isNot(contains('connect')));
      container
          .read(patchClashConfigProvider.notifier)
          .update(
            (s) =>
                s.copyWith(mode: s.mode == Mode.rule ? Mode.global : Mode.rule),
          );
      final c = await agent.snapshot();
      expect(c.revision, isNot(a.revision));
      expect(c.state['desiredEngine'], isNot(a.state['desiredEngine']));
      expect(container.read(setupActionProvider.notifier).runIntent, isNull);
    },
  );
  test('intent, IPC readiness or a child alone cannot imply capture', () {
    DesktopEvidence sample({
      bool run = true,
      bool child = true,
      bool ready = true,
      bool suspended = false,
      int? port,
    }) => DesktopEvidence(
      simple: true,
      run: run,
      suspended: suspended,
      busy: false,
      child: child,
      ownerReady: ready,
      expectedPort: 1234,
      confirmedPort: port,
    );
    expect(sample().phase, 'Unknown');
    expect(sample(port: 1234, ready: false).connected, isNull);
    expect(sample(port: 1234).connected, true);
    expect(sample(port: 8888).connected, isNull);
    expect(sample(run: false, child: false, port: 0).phase, 'Off');
    expect(sample(run: false, child: true, port: 0).phase, 'Unknown');
    expect(sample(suspended: true, port: 0).parked, isNull);
  });
  test('no provider text enters profiles or catalog, and IDs are scoped', () {
    const canary = 'https://secret.invalid/t0ken\n🔑';
    const profile = Profile(
      id: 5,
      autoUpdateDuration: Duration.zero,
      url: canary,
      label: canary,
    );
    final projection = Projection();
    final p = projection.profile(
      profile,
      1,
      ['simple'],
      [
        projection.format(
          profile,
          FormatKind.xray,
          const FormatHealth(1, null),
          'v1',
        ),
      ],
      false,
    );
    final c = projection.catalog(
      'v1',
      canary,
      [
        const Proxy(name: canary, type: canary),
        const Proxy(name: 'DIRECT 🇷🇺', type: 'direct'),
        const Proxy(name: 'REJECT', type: 'reject'),
      ],
      selected: canary,
      simple: true,
      selectable: true,
      measurable: true,
    );
    expect(jsonEncode([p, c]), isNot(contains('secret.invalid')));
    expect(c['items'], hasLength(1));
    expect(c['selectedId'], c['items'].first['id']);
    expect(projection.id(['v1', canary]), isNot(projection.id(['v2', canary])));
    expect(
      projection.id(['v1', canary]),
      isNot(Projection().id(['v1', canary])),
    );
  });
  test(
    'control cannot run with a disposed Portal provider container',
    () async {
      final adapter = DesktopAgent(
        <T>(_) => throw StateError('unmounted'),
        () => false,
      );
      await expectLater(adapter.snapshot(), throwsA(isA<AgentFailure>()));
    },
  );
  test('missing Mihomo total is not an idle reading', () {
    expect(mihomoSample(null, '1', false), isNull);
    expect(mihomoSample({'up': 1}, '1', false), isNull);
    final sample = mihomoSample({'up': 0, 'down': 9007199254740993}, '1', true);
    expect(sample?['downBytes'], '9007199254740993');
    expect(sample?['upBytes'], '0');
    expect(sample?['coverage'], 'proxied_only');
  });
  test('inactive child has no traffic evidence', () {
    expect(desktopChildSample(), isNull);
  });
}
