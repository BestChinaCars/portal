// R-066: the filter editor rows carry exactly one leading drag handle — never a second,
// trailing handle the desktop default would add. The platform is forced to macOS so the
// default `ReorderableListView` would otherwise paint a right-hand handle per row.
//
//   flutter test test/views/dashboard/filter_editor_handle_test.dart

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/proxies/proxies.dart';
import 'package:fl_clash/views/proxies/tab.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

Group _group(String name) => Group(
  type: GroupType.Selector,
  name: name,
  hidden: false,
  now: 'Server $name',
  all: [Proxy(name: 'Server $name', type: 'ss')],
);

void main() {
  testWidgets(
    'the filter editor rows have one leading handle and no right handle',
    (tester) async {
      // Must be reset inside the body: the binding asserts every foundation debug
      // variable is unset before the package-level tearDowns run.
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        final profile = Profile.normal(
          url: 'https://example.invalid/editor-handle',
        );
        final container = ProviderContainer(
          overrides: [
            profilesProvider.overrideWith(() => TestProfiles([profile])),
            currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
            groupsProvider.overrideWithValue([_group('Alpha'), _group('Beta')]),
          ],
        );
        addTearDown(container.dispose);
        globalState.container = container;
        container
            .read(proxiesStyleSettingProvider.notifier)
            .update((state) => state.copyWith(type: ProxiesType.tab));
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const TestApp(locale: Locale('en'), child: ProxiesView()),
          ),
        );
        await tester.pumpAndSettle();
        final portals = tester.state(find.byType(ProxiesView));
        final route = ModalRoute.of(portals.context);
        await tester.tap(find.byTooltip('Filters'));
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(ProxiesView)), same(portals));
        expect(
          ModalRoute.of(tester.element(find.byType(ReorderableListView))),
          same(route),
        );

        // Two rows, one leading drag handle each, and no trailing default handle.
        expect(
          find.byType(ReorderableDragStartListener),
          findsNWidgets(2),
          reason: 'one leading handle per row, no second handle on the right',
        );
        // The trailing slot holds the visibility switch, not a drag handle.
        expect(find.byType(Switch), findsNWidgets(2));
        await tester.tap(find.byTooltip('Portals'));
        await tester.pumpAndSettle();
        expect(find.byType(ProxiesTabView), findsOneWidget);
        expect(find.byType(ReorderableListView), findsNothing);
        expect(route!.willHandlePopInternally, isFalse);

        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
        await tester.pump(const Duration(milliseconds: 1));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );
}
