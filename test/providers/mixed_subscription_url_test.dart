import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/core/subscription_availability.dart';
import 'package:fl_clash/core/subscription_health.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/app_paths.dart';
import '../helpers/scratch_temp.dart';

class _Core extends Mock implements CoreHandlerInterface {}

class _Action extends ProfilesAction {
  Future<Profile> fetchProfile(Profile profile) => download(profile);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory home;
  setUpAll(() async {
    home = scratchTempDir('mixed_subscription_url');
    await useAppPaths(home);
  });
  tearDownAll(() => trashDir(home));

  test(
    'an opted-in Xray subscription refreshes its converted Network body',
    () async {
      const body =
          '{"outbounds":[{"tag":"Node","protocol":"vless",'
          '"settings":{"vnext":[{"address":"node.example","port":443,'
          '"users":[{"id":"00000000-0000-4000-8000-000000000001"}]}]}}]}';
      final core = _Core();
      when(
        () => core.fetchSubscription(
          any(),
          userAgent: any(named: 'userAgent'),
          headers: any(named: 'headers'),
          onHeaders: any(named: 'onHeaders'),
        ),
      ).thenAnswer((_) async => null);
      when(() => core.decodeShareLinks([body])).thenAnswer(
        (_) async => [
          [
            {
              'name': 'Node',
              'type': 'vless',
              'server': 'node.example',
              'port': 443,
              'uuid': '00000000-0000-4000-8000-000000000001',
            },
          ],
        ],
      );
      when(() => core.validateConfig(any())).thenAnswer((_) async => '');
      final container = ProviderContainer(
        overrides: [
          coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
          profilesActionProvider.overrideWith(_Action.new),
        ],
      );
      addTearDown(container.dispose);
      ProfileExtension.panelProbeForTesting = (_, _) async => null;
      addTearDown(() => ProfileExtension.panelProbeForTesting = null);
      (container.read(profilesActionProvider.notifier) as _Action).fetch =
          (
            url, {
            timeout = const Duration(seconds: 10),
            headers = const {},
          }) async => Response<Uint8List>(
            requestOptions: RequestOptions(path: url),
            statusCode: 200,
            data: Uint8List.fromList(utf8.encode(body)),
          );
      final profile =
          await (container.read(profilesActionProvider.notifier) as _Action)
              .fetchProfile(
                Profile.normal(
                  url: 'https://example.invalid/xray',
                  sendDeviceHeaders: false,
                ).copyWith(convertXrayToNetwork: true),
              );
      expect(
        mihomoHealth(await (await profile.file).readAsString()).usable,
        isTrue,
      );
      expect(await profile.readXrayFormat(), body);
    },
  );

  test(
    'one mixed URL yields usable independent Mihomo and Xray formats',
    () async {
      const body =
          'vless://00000000-0000-4000-8000-000000000001@vl.example:443#VLESS\n'
          'trojan://secret@tr.example:443#TROJAN';
      final core = _Core();
      when(
        () => core.fetchSubscription(
          any(),
          userAgent: any(named: 'userAgent'),
          headers: any(named: 'headers'),
          onHeaders: any(named: 'onHeaders'),
        ),
      ).thenAnswer((_) async => null);
      when(
        () => core.decodeShareLinks([body]),
      ).thenAnswer((_) async => [parseShareLinks(body)]);
      when(() => core.validateConfig(any())).thenAnswer((_) async => '');
      final container = ProviderContainer(
        overrides: [
          coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
          profilesActionProvider.overrideWith(_Action.new),
        ],
      );
      addTearDown(container.dispose);
      ProfileExtension.panelProbeForTesting = (_, _) async => null;
      addTearDown(() => ProfileExtension.panelProbeForTesting = null);
      (container.read(profilesActionProvider.notifier) as _Action).fetch =
          (
            url, {
            timeout = const Duration(seconds: 10),
            headers = const {},
          }) async => Response<Uint8List>(
            requestOptions: RequestOptions(path: url),
            statusCode: 200,
            data: Uint8List.fromList(utf8.encode(body)),
          );
      final profile =
          await (container.read(profilesActionProvider.notifier) as _Action)
              .fetchProfile(
                Profile.normal(
                  url: 'https://example.invalid/mixed',
                  sendDeviceHeaders: false,
                ),
              );
      final network = await (await profile.file).readAsString();
      final simple = await profile.readXrayFormat();
      expect(mihomoHealth(network).usable, isTrue);
      expect(xrayHealth(simple).serverCount, 2);
      expect(profile.bestSimpleVariant()?.format, SimplePortalFormat.xray);
    },
  );
}
