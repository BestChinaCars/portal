import 'package:flutter_test/flutter_test.dart';

import 'package:fl_clash/views/dashboard/portal_route_country.dart';

void main() {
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
