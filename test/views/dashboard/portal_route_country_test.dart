import 'package:flutter_test/flutter_test.dart';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/views/dashboard/portal_route_country.dart';

void main() {
  test('selected route walks groups to the terminal node, never an intermediate flag', () {
    const groups = [
      Group(type: GroupType.Selector, name: 'Work', now: '🇺🇸 selector'),
      Group(type: GroupType.Selector, name: '🇺🇸 selector', now: '🇰🇷 Seoul'),
    ];
    expect(selectedRouteCountryCode('Work', groups), 'KR');
  });

  test('DIRECT, missing selections and cycles remain neutral', () {
    const groups = [
      Group(type: GroupType.Selector, name: 'Direct', now: 'DIRECT 🇷🇺'),
      Group(type: GroupType.Selector, name: 'Unknown', now: 'node'),
      Group(type: GroupType.Selector, name: 'Unselected'),
      Group(type: GroupType.Selector, name: 'Cycle A', now: 'Cycle B'),
      Group(type: GroupType.Selector, name: 'Cycle B', now: 'Cycle A'),
    ];
    for (final name in ['Direct', 'Unknown', 'Unselected', 'Cycle A', 'Missing', '🇰🇷 missing']) {
      expect(selectedRouteCountryCode(name, groups), isNull, reason: name);
    }
  });

  test('only a terminal DIRECT exit gets the DIRECT route label', () {
    const groups = [
      Group(type: GroupType.Selector, name: 'Work', now: 'Auto'),
      Group(type: GroupType.Selector, name: 'Auto', now: 'DIRECT 🇷🇺'),
      Group(type: GroupType.Selector, name: 'Rejected', now: 'REJECT'),
      Group(type: GroupType.Selector, name: 'Proxy', now: 'DIRECTORY 🇫🇮'),
      Group(type: GroupType.Selector, name: 'Cycle', now: 'Cycle'),
    ];
    expect(selectedRouteIsDirect('Work', groups), isTrue);
    for (final name in ['Rejected', 'Proxy', 'Cycle', 'Missing']) {
      expect(selectedRouteIsDirect(name, groups), isFalse, reason: name);
    }
  });

  test('a known code gets its real name in English and Russian', () {
    expect(routeCountryLabel('HK', russian: false), 'Hong Kong');
    expect(routeCountryLabel('hk', russian: false), 'Hong Kong');
    expect(routeCountryLabel('HK', russian: true), 'Гонконг');
    expect(routeCountryLabel('DE', russian: true), 'Германия');
    expect(routeCountryLabel('US', russian: false), 'United States');
  });

  test('an unknown code shows the honest code, never an invented country', () {
    expect(routeCountryLabel('CU', russian: false), 'CU');
    expect(routeCountryLabel('CU', russian: true), 'CU');
  });

  test('a neutral route has no country label at all', () {
    expect(routeCountryLabel(null, russian: false), '');
    expect(routeCountryLabel('', russian: true), '');
    expect(routeCountryLabel('x', russian: false), '');
  });
}
