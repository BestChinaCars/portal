import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';

void main() {
  late ProviderContainer container;

  setUp(
    () => container = ProviderContainer(
      overrides: [currentProfileProvider.overrideWithValue(null)],
    ),
  );
  tearDown(() => container.dispose());

  group('PortalFilters provider', () {
    // The toggle floor keeps at least two tiles visible unless the whole
    // subscription is a single category. Without groups the provider refuses
    // to hide anything (owner rule: never lose the strip), so a realistic
    // group list is seeded. The provider's default mode is Mode.global
    // (Simple), so the Rules fields are exercised by switching to rule mode.
    setUp(() {
      container.read(groupsProvider.notifier).value = const [
        Group(type: GroupType.Selector, name: 'G1'),
        Group(type: GroupType.Selector, name: 'G2'),
        Group(type: GroupType.Selector, name: 'G3'),
      ];
    });

    void toRule() => container
        .read(patchClashConfigProvider.notifier)
        .update((config) => config.copyWith(mode: Mode.rule));

    test('hiding a chip is written to the settings', () {
      toRule();
      container.read(portalFiltersProvider.notifier).toggle('AI');
      expect(container.read(appSettingProvider).portalHiddenFiltersRules, [
        'AI',
      ]);
      expect(container.read(portalFiltersProvider).hidden, {'AI'});
    });

    test('a hidden chip stays hidden after a restart', () {
      toRule();
      container.read(portalFiltersProvider.notifier).toggle('AI');
      // A restart is a new container that reads the settings the previous run left on
      // disk; the value below is exactly what was written, after a trip through JSON.
      final stored = AppSettingProps.fromJson(
        Map<String, dynamic>.from(container.read(appSettingProvider).toJson())
          // The filters list is stored as objects that `toJson` keeps as models; this test
          // is about the hidden names, so that unrelated field is dropped rather than made
          // to round-trip here.
          ..remove('filters'),
      );
      expect(stored.portalHiddenFiltersRules, ['AI']);
      final restarted = ProviderContainer();
      addTearDown(restarted.dispose);
      restarted.read(appSettingProvider.notifier).value = stored;
      restarted
          .read(patchClashConfigProvider.notifier)
          .update((config) => config.copyWith(mode: Mode.rule));
      expect(restarted.read(portalFiltersProvider).hidden, {'AI'});
    });

    test(
      'disabled groups and nested references leave search and tabs, not routing',
      () {
        toRule();
        const shared = Proxy(name: 'shared', type: 'ss');
        final groups = [
          const Group(
            name: 'Main',
            type: GroupType.Selector,
            hidden: false,
            all: [
              Proxy(name: 'Auto', type: 'URLTest'),
              shared,
            ],
          ),
          const Group(
            name: 'Auto',
            type: GroupType.URLTest,
            hidden: false,
            all: [
              Proxy(name: 'unique', type: 'ss'),
              shared,
            ],
          ),
          const Group(
            name: 'Other',
            type: GroupType.Selector,
            hidden: false,
            all: [shared],
          ),
        ];
        container.read(groupsProvider.notifier).value = groups;
        container.read(portalFiltersProvider.notifier).reorder([
          'Other',
          'Main',
          'Auto',
        ]);
        container.read(portalFiltersProvider.notifier).toggle('Auto');
        expect(
          container.read(proxiesTabStateProvider).groups.map((g) => g.name),
          ['Other', 'Main'],
        );
        expect(container.read(proxiesListStateProvider).groups.last.all, [
          shared,
        ]);
        expect(
          container.read(filterGroupsStateProvider('unique')).value,
          isEmpty,
        );
        expect(
          container.read(filterGroupsStateProvider('Auto')).value,
          isEmpty,
        );
        expect(container.read(groupsProvider), groups);
        container.read(portalFiltersProvider.notifier).toggle('Auto');
        expect(
          container.read(filterGroupsStateProvider('unique')).value.single.name,
          'Auto',
        );
      },
    );

    test('a retired name does not consume a visible slot in a new feed', () {
      toRule();
      container
          .read(appSettingProvider.notifier)
          .update((s) => s.copyWith(portalHiddenFiltersRules: ['Retired']));
      final filters = container.read(portalFiltersProvider.notifier);
      filters.toggle('G2');
      filters.toggle('G1');
      expect(container.read(portalFiltersProvider).hidden, {'Retired', 'G2'});
    });

    test('the order is written too', () {
      toRule();
      container.read(portalFiltersProvider.notifier).reorder(['b', 'a']);
      expect(container.read(appSettingProvider).portalFilterOrderRules, [
        'b',
        'a',
      ]);
    });

    test('the two modes keep their own hidden chips', () {
      toRule();
      container.read(portalFiltersProvider.notifier).toggle('AI');
      container
          .read(patchClashConfigProvider.notifier)
          .update((config) => config.copyWith(mode: Mode.global));
      expect(container.read(portalFiltersProvider).hidden, isEmpty);
      container.read(portalFiltersProvider.notifier).toggle('Всё остальное');
      final stored = container.read(appSettingProvider);
      expect(stored.portalHiddenFiltersRules, ['AI']);
      expect(stored.portalHiddenFiltersXray, ['Всё остальное']);
    });
  });
}
