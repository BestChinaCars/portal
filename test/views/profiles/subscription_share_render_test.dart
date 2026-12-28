import 'dart:io';
import 'dart:ui' as ui;

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/subscription_health.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/surface.dart';
import 'package:fl_clash/views/profiles/profiles.dart';
import 'package:fl_clash/views/profiles/subscription_share.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/app_paths.dart';
import '../../helpers/pairing.dart';
import '../../helpers/scratch_temp.dart';
import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

void main() {
  setUp(
    () => TestWidgetsFlutterBinding.ensureInitialized()
        .handleAppLifecycleStateChanged(AppLifecycleState.resumed),
  );
  late Directory root;
  setUpAll(() async {
    root = scratchTempDir('pairing_render');
    await useAppPaths(root);
  });
  tearDownAll(() => trashDir(root));
  for (final (device, size) in const [
    ('phone', Size(360, 780)),
    ('compact', Size(320, 640)),
    ('TV', Size(1280, 720)),
  ]) {
    final tv = device == 'TV';
    testWidgets(
      '$device receive QR decodes from the rendered screen above themed tickets',
      (tester) async {
        system.setTVForTesting(tv);
        addTearDown(() => system.setTVForTesting(false));
        // A real bundled font instead of the widget-test Ahem placeholders.
        final font = FontLoader('PairingRenderText')
          ..addFont(rootBundle.load('assets/fonts/JetBrainsMono-Regular.ttf'));
        await font.load();
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final transport = FakeTransport();
        final container = ProviderContainer(
          overrides: [
            pairingTransportProvider.overrideWithValue(transport),
            profilesProvider.overrideWith(
              () => TestProfiles([
                Profile.normal(
                  label: 'portal-connect',
                  url: 'https://example.invalid/subscription',
                ).copyWith(lastUpdateDate: DateTime.now()),
              ]),
            ),
          ],
        );
        globalState.container = container;
        final key = GlobalKey();
        final scheme = ColorScheme.fromSeed(
          seedColor: Colors.teal,
          brightness: tv ? Brightness.dark : Brightness.light,
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: TestApp(
              theme: ThemeData(
                useMaterial3: true,
                colorScheme: scheme,
                scaffoldBackgroundColor: Colors.black,
                fontFamily: 'PairingRenderText',
              ),
              child: RepaintBoundary(
                key: key,
                child: ProfilesView(
                  readHealth: (_) async => (
                    mihomo: const FormatHealth(2, null),
                    xray: const FormatHealth(3, null),
                    wireguard: const FormatHealth(0, FormatProblem.missing),
                    amnezia: false,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        final qr = find.byKey(const ValueKey('receive-subscription-qr'));
        final scan = find.byKey(const ValueKey('scan-subscription-qr'));
        expect(qr, findsNothing);
        expect(transport.session, isNull);
        await tester.tap(find.byKey(const Key('receive-qr-toggle')));
        await tester.pumpAndSettle();
        expect(qr.hitTestable(), findsOneWidget);
        if (tv) {
          expect(scan, findsNothing);
        } else {
          expect(scan.hitTestable(), findsOneWidget);
          expect(tester.getRect(scan).width, lessThanOrEqualTo(320));
          expect(
            tester.getRect(scan).top,
            greaterThan(tester.getRect(qr).bottom),
          );
        }
        expect(find.text(appName), findsNothing);
        final panel = tester.getRect(find.byType(ReceiveSubscriptionPanel));
        if (!tv) {
          expect(tester.getSize(qr).width, lessThanOrEqualTo(144));
          expect(panel.height, lessThanOrEqualTo(320));
        }
        expect(
          panel.top,
          greaterThanOrEqualTo(tester.getRect(find.byType(AppBar)).bottom),
        );
        final ticket = tester.getRect(find.byType(ProfileItem));
        expect(panel.bottom, lessThan(ticket.top));
        if (device != 'compact') {
          expect(ticket.bottom, closeTo(size.height - 16, 1));
        }
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage();
          // Sample the exposed page gutter, not the QR card or app bar.
          final pixels = await image.toByteData();
          final offset = (panel.center.dy.floor() * image.width + 2) * 4;
          final page = SurfaceLevel.page.colorOf(scheme);
          expect(pixels!.getUint32(offset) >> 8, page.toARGB32() & 0xffffff);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File('${root.path}/$device.png');
          await file.writeAsBytes(data!.buffer.asUint8List());
          image.dispose();
          expect(await qrCodesInImageFile(file.path), [
            transport.session!.invitation.payload,
          ]);
        });
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
      },
    );
  }
}
