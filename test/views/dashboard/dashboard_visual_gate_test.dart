import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/portal_window_visual.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/dashboard/dashboard.dart';
import 'package:fl_clash/views/dashboard/edit.dart';
import 'package:fl_clash/views/dashboard/portal_visual_focus.dart';
import 'package:fl_clash/views/dashboard/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

/// The classic dashboard and its editor share the same visual gate as the
/// hero: an inactive/hidden/minimized/back-grounded working screen keeps its
/// decorative animations (the edit sway, AUTO shimmer) completely still.
void main() {
  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer(
      overrides: [profilesProvider.overrideWith(TestProfiles.new)],
    );
    globalState.container = container;
  });

  tearDown(() => container.dispose());

  void seed(List<DashboardWidget> widgets) {
    container
        .read(appSettingProvider.notifier)
        .update((state) => state.copyWith(dashboardWidgets: widgets));
  }

  Future<void> pumpDashboard(
    WidgetTester tester, {
    SupportPlatform platform = SupportPlatform.Android,
  }) async {
    const size = Size(412, 1000);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    container.read(viewSizeProvider.notifier).value = size;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          child: PortalVisualFocusScope(
            child: DashboardView(platform: platform),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> settle(WidgetTester tester) async {
    for (var frame = 0; frame < 10; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> teardown(WidgetTester tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('classic dashboard mounts the shared gate and pauses edit sway', (
    tester,
  ) async {
    seed(const [
      DashboardWidget.currentOutbound,
      DashboardWidget.profiles,
    ]);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    try {
      await pumpDashboard(tester);
      final scope = find.byType(PortalVisualFocusScope);
      expect(scope, findsOneWidget);
      expect(TickerMode.valuesOf(tester.element(find.byType(CurrentOutboundCard))).enabled, isTrue);
      expect(
        PortalVisualFocusScope.visualStateOf(
          tester.element(find.byType(CurrentOutboundCard)),
        ),
        PortalVisualState.active,
      );

      await tester.tap(find.byTooltip('Edit dashboard'));
      await settle(tester);
      expect(find.byType(DashboardEditor), findsOneWidget);
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      expect(
        TickerMode.valuesOf(tester.element(find.byType(DashboardEditor))).enabled,
        isTrue,
      );

      // Android inactive: the sway stops and no ticker survives.
      tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.inactive,
      );
      await tester.pump();
      expect(
        TickerMode.valuesOf(tester.element(find.byType(DashboardEditor))).enabled,
        isFalse,
      );
      expect(
        PortalVisualFocusScope.visualStateOf(
          tester.element(find.byType(DashboardEditor)),
        ),
        PortalVisualState.held,
      );
      expect(tester.binding.transientCallbackCount, 0);

      // Resume: the same editor keeps its state and starts swaying again.
      tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      );
      await tester.pump();
      expect(
        TickerMode.valuesOf(tester.element(find.byType(DashboardEditor))).enabled,
        isTrue,
      );
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      // Desktop blur: visible unfocused, still animating.
      container.read(portalWindowVisualProvider.notifier).setFocused(false);
      await tester.pump();
      expect(
        TickerMode.valuesOf(tester.element(find.byType(DashboardEditor))).enabled,
        isTrue,
      );
      expect(
        PortalVisualFocusScope.visualStateOf(
          tester.element(find.byType(DashboardEditor)),
        ),
        PortalVisualState.active,
      );
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      container.read(portalWindowVisualProvider.notifier).setFocused(true);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      // Minimize: no visual paint; state is preserved and restored.
      container.read(portalWindowVisualProvider.notifier).setVisible(false);
      await tester.pump();
      expect(
        PortalVisualFocusScope.visualStateOf(
          tester.element(find.byType(DashboardEditor)),
        ),
        PortalVisualState.hidden,
      );
      expect(tester.binding.transientCallbackCount, 0);
      expect(find.byType(DashboardEditor, skipOffstage: false), findsOneWidget);

      container.read(portalWindowVisualProvider.notifier).setVisible(true);
      await tester.pump();
      expect(find.byType(DashboardEditor), findsOneWidget);
      expect(tester.binding.transientCallbackCount, greaterThan(0));
    } finally {
      await teardown(tester);
    }
  });
}
