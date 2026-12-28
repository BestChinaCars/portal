import 'dart:io';
import 'dart:ui' as ui;

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/profiles/profiles.dart';
import 'package:fl_clash/views/profiles/subscription_share.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/pairing.dart';
import '../../helpers/scratch_temp.dart';
import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

void main() {
  late Directory root;
  setUpAll(() {
    root = scratchTempDir('pairing_render');
  });
  tearDownAll(() => trashDir(root));
  for (final tv in [false, true]) {
    testWidgets(
      '${tv ? 'TV' : 'phone'} receive QR decodes from the rendered screen',
      (tester) async {
        system.setTVForTesting(tv);
        addTearDown(() => system.setTVForTesting(false));
        // A real bundled font instead of the widget-test Ahem placeholders.
        final font = FontLoader('PairingRenderText')
          ..addFont(rootBundle.load('assets/fonts/JetBrainsMono-Regular.ttf'));
        await font.load();
        tester.view.physicalSize = tv
            ? const Size(1280, 720)
            : const Size(360, 780);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final transport = FakeTransport();
        final container = ProviderContainer(
          overrides: [
            pairingTransportProvider.overrideWithValue(transport),
            profilesProvider.overrideWith(TestProfiles.new),
          ],
        );
        globalState.container = container;
        final key = GlobalKey();
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: TestApp(
              theme: ThemeData(
                useMaterial3: true,
                fontFamily: 'PairingRenderText',
              ),
              child: RepaintBoundary(key: key, child: const ProfilesView()),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        final qr = find.byKey(const ValueKey('receive-subscription-qr'));
        final scan = find.byKey(const ValueKey('scan-subscription-qr'));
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
        expect(
          tester.getRect(qr).top,
          greaterThan(
            tester
                .getRect(find.byKey(const ValueKey('subscriptions-brand-mark')))
                .bottom,
          ),
        );
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage();
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File('${root.path}/${tv ? 'tv' : 'phone'}.png');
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
